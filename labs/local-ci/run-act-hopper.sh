#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
if [[ -z "${DOCKER_HOST:-}" ]]; then
  export DOCKER_HOST="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
fi
ACT_IMAGE="${ACT_IMAGE:-catthehacker/ubuntu:act-latest}"
ACT_PLATFORM="${ACT_PLATFORM:-linux/amd64}"
LOG_DIR="${ACT_LOG_DIR:-$(mktemp -d)}"
mkdir -p "$LOG_DIR"
LAB_ID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
NETWORK="gitwo-hopper-$LAB_ID"
REDIS_CONTAINER="gitwo-hopper-redis-$LAB_ID"
cleanup() {
  docker rm -f "$REDIS_CONTAINER" >/dev/null 2>&1 || true
  docker network rm "$NETWORK" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker network create "$NETWORK"
docker run -d --name "$REDIS_CONTAINER" --network "$NETWORK" --network-alias hopper-redis redis:7-alpine
for ((i=0; i<30; i++)); do
  if [[ "$(docker exec "$REDIS_CONTAINER" redis-cli ping 2>/dev/null || true)" == PONG ]]; then break; fi
  sleep 1
done
test "$(docker exec "$REDIS_CONTAINER" redis-cli ping)" = PONG
docker pull --platform "$ACT_PLATFORM" "$ACT_IMAGE"
for mode in false true; do
  status=0
  log="$LOG_DIR/hopper-$mode.log"
  act workflow_dispatch -W .github/workflows/hopper-spike.yml \
    --network "$NETWORK" --container-architecture "$ACT_PLATFORM" \
    --container-daemon-socket - --pull=false \
    --env HOPPER_BUILD_ID="$(uuidgen)" \
    --env HOPPER_REDIS_URL=redis://hopper-redis:6379/0 \
    --input "inject_failure=$mode" --secret GITHUB_TOKEN= \
    -P "ubuntu-latest=$ACT_IMAGE" >"$log" 2>&1 || status=$?
  cat "$log"
  if [[ "$mode" == false ]]; then
    test "$status" -eq 0
    grep -Fq 'HOPPER_MATRIX_VERIFIED verdict=passed finalized=16 failures=0' "$log"
  else
    test "$status" -ne 0
    grep -Fq 'HOPPER_MATRIX_VERIFIED verdict=failed finalized=16 failures=1' "$log"
  fi
  # Confirm that actual examples ran under at least two distinct matrix worker IDs.
  count="$(grep -Eo 'unit=[0-9]+ worker=[1-4] pid=[0-9]+' "$log" | sed -E 's/.*worker=([1-4]).*/\1/' | sort -u | wc -l | tr -d ' ')"
  test "$count" -ge 2
  printf 'Hopper ACT control %s: exit=%s, executing workers=%s\n' "$mode" "$status" "$count"
done
