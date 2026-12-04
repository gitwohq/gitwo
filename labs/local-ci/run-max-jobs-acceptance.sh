#!/usr/bin/env bash
set -euo pipefail
bin="${1:?Usage: run-max-jobs-acceptance.sh /absolute/path/to/gitwo}"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
git init -b main "$fixture/repo"
cd "$fixture/repo"
git config user.name "GitWO CI"
git config user.email "ci@example.invalid"
git remote add origin https://github.com/gitwohq/gitwo.git
mkdir -p .github/workflows
printf 'pass\n' > verdict.txt
cat > .github/workflows/matrix.yml <<'YAML'
name: Max jobs acceptance
on: workflow_dispatch
jobs:
  matrix:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        worker: [1, 2, 3, 4, 5, 6]
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      - shell: bash
        env:
          WORKER: ${{ matrix.worker }}
        run: |
          set -euo pipefail
          echo "MAX_JOBS_START $WORKER $(date +%s%N)"
          sleep 10
          echo "MAX_JOBS_END $WORKER $(date +%s%N)"
          if [[ "$WORKER" == 2 ]]; then test "$(cat verdict.txt)" = pass; fi
  aggregate:
    runs-on: ubuntu-latest
    needs: matrix
    if: always()
    steps:
      - run: |
          echo "MAX_JOBS_AGGREGATE ${{ needs.matrix.result }}"
          test "${{ needs.matrix.result }}" = success
YAML
git add .
git -c commit.gpgsign=false commit -m fixture
git worktree add -b acceptance "$fixture/worktree"
cd "$fixture/worktree"
head="$(git rev-parse HEAD)"

run_control() {
  local limit="$1" mode="$2" status=0 log="$fixture/$1-$2.log"
  printf '%s\n' "$mode" > verdict.txt
  local before
  before="$(git status --porcelain)"
  "$bin" test --ci --workflow matrix.yml --max-jobs "$limit" --trust > "$log" 2>&1 || status=$?
  cat "$log"
  if [[ "$mode" == pass ]]; then test "$status" -eq 0; else test "$status" -eq 1; fi
  python3 - "$log" "$limit" "$mode" <<'PY'
import re
import sys

log, limit, mode = sys.argv[1], int(sys.argv[2]), sys.argv[3]
starts, ends = {}, {}
aggregate = []
with open(log, encoding="utf-8") as stream:
    for line in stream:
        match = re.search(r"\| MAX_JOBS_(START|END) ([1-6]) (\d+)\s*$", line)
        if match:
            phase, worker, timestamp = match.groups()
            target = starts if phase == "START" else ends
            assert worker not in target, ("duplicate event", phase, worker)
            target[worker] = int(timestamp)
        match = re.search(r"\| MAX_JOBS_AGGREGATE (success|failure)\s*$", line)
        if match:
            aggregate.append(match.group(1))
assert set(starts) == set(ends) == set("123456"), (starts, ends)
events = []
for worker in starts:
    assert starts[worker] < ends[worker], worker
    events.extend([(starts[worker], 1), (ends[worker], -1)])
active = peak = 0
for _, delta in sorted(events):
    active += delta
    assert active >= 0
    peak = max(peak, active)
assert active == 0 and 1 <= peak <= limit, (peak, limit)
if limit == 4:
    assert peak >= 2, ("no parallel execution observed", peak)
assert aggregate == ["success" if mode == "pass" else "failure"], aggregate
print(f"MAX_JOBS_VERIFIED limit={limit} peak={peak} matrix=6 mode={mode}")
PY
  test "$(git rev-parse HEAD)" = "$head"
  test "$(git status --porcelain)" = "$before"
  test -z "$(git -C "$fixture/repo" status --porcelain)"
}
run_control 1 pass
run_control 4 pass
run_control 4 fail
echo MAX_JOBS_ACCEPTANCE_VERIFIED
