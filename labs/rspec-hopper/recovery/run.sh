#!/usr/bin/env bash
set -euo pipefail

# Hosted Linux control. Use independent worker processes, not the Hopper fork parent.
scratch="$(mktemp -d)"
victim_pid=""
survivor_pid=""
cleanup() {
  for pid in "$victim_pid" "$survivor_pid"; do
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  done
  rm -rf "$scratch"
}
trap cleanup EXIT
export RECOVERY_MARKER="$scratch/reserved"
export RECOVERY_MODE=crash
export HOPPER_BUILD_ID="$(cat /proc/sys/kernel/random/uuid)"

HOPPER_WORKER_ID=victim bundle exec rspec-hopper work --unit example --timeout 5 --init-timeout 30 -- recovery >"$scratch/victim.log" 2>&1 &
victim_pid=$!
for ((i=0; i<200; i++)); do
  if [[ -f "$RECOVERY_MARKER" ]]; then break; fi
  if ! kill -0 "$victim_pid" 2>/dev/null; then cat "$scratch/victim.log"; exit 1; fi
  sleep 0.1
done
if [[ ! -f "$RECOVERY_MARKER" ]]; then cat "$scratch/victim.log"; exit 1; fi
kill -KILL "$victim_pid"
status=0
wait "$victim_pid" || status=$?
victim_pid=""
test "$status" -eq 137

# A known incomplete build must not become green before recovery.
status=0
bundle exec rspec-hopper report --timeout 2 --init-timeout 5 --inactive-timeout 2 --summary-out "$scratch/incomplete.json" || status=$?
test "$status" -eq 3
ruby -rjson -e 's=JSON.parse(File.read(ARGV[0])); abort "Expected incomplete" unless s.fetch("verdict") == "incomplete" && s.fetch("finalized_count") == 0' "$scratch/incomplete.json"

HOPPER_WORKER_ID=survivor timeout 45s bundle exec rspec-hopper work --unit example --timeout 5 --init-timeout 30 -- recovery
bundle exec rspec-hopper report --min-examples 1 --timeout 30 --summary-out "$scratch/recovered.json"
cat "$scratch/recovered.json"
ruby -rjson -e 's=JSON.parse(File.read(ARGV[0])); abort "Recovery not proven" unless s.fetch("verdict") == "passed" && s.fetch("finalized_count") == 1 && s.fetch("reclaim_counts").values.sum == 1 && s.fetch("retry_counts").values.sum == 0' "$scratch/recovered.json"

# Retry exactly once in a separate build; cross-worker retry is a later control.
export RECOVERY_MODE=flaky
export RECOVERY_MARKER="$scratch/flaky"
export HOPPER_BUILD_ID="$(cat /proc/sys/kernel/random/uuid)"
HOPPER_WORKER_ID=survivor timeout 45s bundle exec rspec-hopper work --unit example --max-requeues 1 --requeue-tolerance 1 -- recovery
bundle exec rspec-hopper report --min-examples 1 --timeout 30 --summary-out "$scratch/retry.json"
cat "$scratch/retry.json"
ruby -rjson -e 's=JSON.parse(File.read(ARGV[0])); abort "Retry not proven" unless s.fetch("verdict") == "passed" && s.fetch("finalized_count") == 1 && s.fetch("retry_counts").values.sum == 1 && s.fetch("reclaim_counts").values.sum == 0' "$scratch/retry.json"

# A missing build has no manifest and cannot be mistaken for an empty passing suite.
export HOPPER_BUILD_ID="$(cat /proc/sys/kernel/random/uuid)"
status=0
bundle exec rspec-hopper report --init-timeout 2 --timeout 5 --summary-out "$scratch/missing.json" || status=$?
test "$status" -eq 2
echo "Crash recovery, incomplete build, retry and missing build controls passed"
