#!/usr/bin/env bash
set -euo pipefail

# Execute only the trusted synthetic workflow from this checkout.
cd "$(git rev-parse --show-toplevel)"
if [[ -z "${DOCKER_HOST:-}" ]]; then
  export DOCKER_HOST="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
fi
ACT_IMAGE="${ACT_IMAGE:-catthehacker/ubuntu:act-latest}"
ACT_PLATFORM="${ACT_PLATFORM:-linux/amd64}"
LOG_DIR="${ACT_LOG_DIR:-$(mktemp -d)}"
mkdir -p "$LOG_DIR"
act --version
docker info --format '{{.ServerVersion}}'
docker system df
docker pull --platform "$ACT_PLATFORM" "$ACT_IMAGE"
docker image inspect "$ACT_IMAGE" --format '{{.Os}}/{{.Architecture}} {{.Id}}'

run_control() {
  local mode="$1" log="$LOG_DIR/act-$1.log" status=0
  act workflow_dispatch -W .github/workflows/local-ci-spike.yml \
    --container-architecture "$ACT_PLATFORM" \
    --container-daemon-socket - --pull=false \
    -P "ubuntu-latest=$ACT_IMAGE" --input "inject_failure=$mode" \
    --secret GITHUB_TOKEN= >"$log" 2>&1 || status=$?
  cat "$log"
  for worker in 1 2 3 4; do
    grep -Eq "worker=$worker host=" "$log"
  done
  if [[ "$mode" == "false" ]]; then
    test "$status" -eq 0
    grep -Fq "matrix result: success" "$log"
    for worker in 1 2 3 4; do grep -Fq "Worker $worker completed" "$log"; done
  else
    test "$status" -ne 0
    grep -Fq "Intentional failure in worker 2" "$log"
    grep -Fq "matrix result: failure" "$log"
    for worker in 1 3 4; do grep -Fq "Worker $worker completed" "$log"; done
  fi
  printf 'ACT control %s: exit=%s, expected observations confirmed\n' "$mode" "$status"
}
run_control false
run_control true
printf 'Logs: %s\n' "$LOG_DIR"
