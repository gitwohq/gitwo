#!/usr/bin/env bash
set -euo pipefail
baseline="${1:?baseline ACT executable}"
patched="${2:?patched ACT executable}"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
git init -b main
git remote add origin https://github.com/gitwohq/gitwo.git
mkdir -p .github/workflows
cat > .github/workflows/groups.yml <<'YAML'
name: Independent matrix groups
on: workflow_dispatch
jobs:
  alpha:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      max-parallel: 3
      matrix:
        worker: [1, 2, 3]
    steps:
      - shell: bash
        env:
          WORKER: ${{ matrix.worker }}
        run: |
          echo "LEAF_START alpha-$WORKER $(date +%s%N)"
          sleep 8
          echo "LEAF_END alpha-$WORKER $(date +%s%N)"
  beta:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      max-parallel: 2
      matrix:
        worker: [1, 2, 3]
    steps:
      - shell: bash
        env:
          WORKER: ${{ matrix.worker }}
        run: |
          echo "LEAF_START beta-$WORKER $(date +%s%N)"
          sleep 8
          echo "LEAF_END beta-$WORKER $(date +%s%N)"
  aggregate:
    runs-on: ubuntu-latest
    needs: [alpha, beta]
    if: always()
    steps:
      - run: |
          echo "AGGREGATE ${{ needs.alpha.result }} ${{ needs.beta.result }}"
          test "${{ needs.alpha.result }} ${{ needs.beta.result }}" = "success success"
YAML
cat > .github/workflows/child.yml <<'YAML'
name: Child workflow
on: workflow_call
jobs:
  child:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      max-parallel: 3
      matrix:
        worker: [1, 2, 3]
    steps:
      - shell: bash
        env:
          WORKER: ${{ matrix.worker }}
        run: |
          echo "LEAF_START child-$WORKER $(date +%s%N)"
          sleep 8
          echo "LEAF_END child-$WORKER $(date +%s%N)"
YAML
cat > .github/workflows/nested.yml <<'YAML'
name: Reusable workflow budget
on: workflow_dispatch
jobs:
  wrapper:
    uses: ./.github/workflows/child.yml
  ordinary:
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo "LEAF_START ordinary-1 $(date +%s%N)"
          sleep 8
          echo "LEAF_END ordinary-1 $(date +%s%N)"
  aggregate:
    runs-on: ubuntu-latest
    needs: [wrapper, ordinary]
    if: always()
    steps:
      - run: |
          echo "AGGREGATE ${{ needs.wrapper.result }} ${{ needs.ordinary.result }}"
          test "${{ needs.wrapper.result }} ${{ needs.ordinary.result }}" = "success success"
YAML
git add .
git -c user.name="GitWO CI" -c user.email=ci@example.invalid -c commit.gpgsign=false commit -m fixture

run_case() {
  local implementation="$1" bin="$2" workflow="$3" cap="$4"
  local log="$fixture/$implementation-$workflow-$cap.log" status=0
  timeout 180 "$bin" workflow_dispatch -W ".github/workflows/$workflow.yml" \
    --concurrent-jobs "$cap" --container-architecture linux/amd64 \
    --container-daemon-socket - --pull=false -P ubuntu-latest=catthehacker/ubuntu:act-latest \
    --secret GITHUB_TOKEN= > "$log" 2>&1 || status=$?
  cat "$log"
  test "$status" -eq 0
  python3 - "$log" "$implementation" "$workflow" "$cap" <<'PY'
import re
import sys

path, implementation, workflow, cap = sys.argv[1:]
cap = int(cap)
starts, ends, aggregates = {}, {}, []
for line in open(path, encoding="utf-8"):
    m = re.search(r"\| LEAF_(START|END) ([a-z]+-[1-3]) (\d+)\s*$", line)
    if m:
        phase, name, stamp = m.groups()
        target = starts if phase == "START" else ends
        assert name not in target, (phase, name)
        target[name] = int(stamp)
    m = re.search(r"\| AGGREGATE (\w+) (\w+)\s*$", line)
    if m:
        aggregates.append(m.groups())
expected = ({f"{group}-{i}" for group in ("alpha", "beta") for i in range(1, 4)}
            if workflow == "groups" else {"ordinary-1", "child-1", "child-2", "child-3"})
assert set(starts) == set(ends) == expected, (starts, ends)
assert aggregates == [("success", "success")], aggregates

def peak(names):
    events = []
    for name in names:
        assert starts[name] < ends[name], name
        events.extend([(starts[name], 1), (ends[name], -1)])
    active = high = 0
    for _, delta in sorted(events):
        active += delta
        high = max(high, active)
        assert active >= 0
    assert active == 0
    return high

observed = peak(expected)
if workflow == "groups":
    assert peak([n for n in expected if n.startswith("alpha-")]) <= 3
    assert peak([n for n in expected if n.startswith("beta-")]) <= 2
if implementation == "baseline":
    assert observed > cap, (observed, cap)
else:
    assert observed == cap, (observed, cap)
print(f"LEAF_BUDGET_RESULT implementation={implementation} workflow={workflow} cap={cap} peak={observed} jobs={len(expected)}")
PY
}
run_case baseline "$baseline" groups 2
run_case patched "$patched" groups 2
run_case patched "$patched" groups 1
run_case patched "$patched" nested 1
run_case patched "$patched" nested 2
echo ACT_LEAF_BUDGET_SPIKE_VERIFIED
