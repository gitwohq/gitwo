#!/usr/bin/env bash
set -euo pipefail
bin="${1:?Usage: run-cli-acceptance.sh /absolute/path/to/gitwo}"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
git init -b main "$fixture/repo"
cd "$fixture/repo"
git config user.name "GitWO CI"
git config user.email "ci@example.invalid"
git remote add origin https://github.com/gitwohq/gitwo.git
mkdir -p .github/workflows nested
printf 'committed\n' > tracked.txt
printf 'pass\n' > verdict.txt
touch nested/.keep
cat > .github/workflows/ci.yml <<'YAML'
name: CLI acceptance
on: workflow_dispatch
jobs:
  verify:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      - shell: bash
        run: |
          set -euo pipefail
          test "$(cat tracked.txt)" = dirty
          test "$(cat untracked.txt)" = new
          echo CLI_CONTENT_VERIFIED
          test "$(cat verdict.txt)" = pass
YAML
git add .
git -c commit.gpgsign=false commit -m fixture
git worktree add -b acceptance "$fixture/worktree"
cd "$fixture/worktree"
printf 'dirty\n' > tracked.txt
printf 'new\n' > untracked.txt
head="$(git rev-parse HEAD)"
for mode in pass fail; do
  printf '%s\n' "$mode" > verdict.txt
  before="$(git status --porcelain)"
  status=0
  (cd nested && "$bin" test --ci --workflow ci.yml --trust) > "$fixture/$mode.log" 2>&1 || status=$?
  cat "$fixture/$mode.log"
  grep -Eq '\| CLI_CONTENT_VERIFIED$' "$fixture/$mode.log"
  if [[ "$mode" == pass ]]; then test "$status" -eq 0; else test "$status" -eq 1; fi
  test "$(git rev-parse HEAD)" = "$head"
  test "$(git status --porcelain)" = "$before"
  test -z "$(git -C "$fixture/repo" status --porcelain)"
done
if "$bin" test --ci --workflow ci.yml > "$fixture/untrusted.log" 2>&1; then exit 1; fi
grep -Fq -- '--trust is required' "$fixture/untrusted.log"
mkdir -p "$fixture/fake-bin"
printf '#!/bin/sh\nexit 7\n' > "$fixture/fake-bin/act"
chmod +x "$fixture/fake-bin/act"
status=0
PATH="$fixture/fake-bin:$PATH" DOCKER_HOST=unix:///unused.sock DOCKER_CONTEXT= "$bin" test --ci --workflow ci.yml --trust > "$fixture/status7.log" 2>&1 || status=$?
test "$status" -eq 7
grep -Fq 'ACT exited with status 7' "$fixture/status7.log"
echo CLI_ACCEPTANCE_VERIFIED
