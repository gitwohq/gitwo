#!/usr/bin/env bash
set -euo pipefail

# Validate the default Linux/AMD64 ACT path on a real Apple Silicon Mac.
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "This acceptance runner requires macOS on Apple Silicon." >&2
  exit 2
fi
for tool in git go docker act; do
  command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 2; }
done

repo="$(git rev-parse --show-toplevel)"
cd "$repo"
log_dir="$(mktemp -d "${TMPDIR:-/tmp}/gitwo-macos-acceptance.XXXXXX")"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/gitwo-macos-build.XXXXXX")"
trap 'rm -rf "$build_dir"; printf "\nEvidence directory: %s\n" "$log_dir"' EXIT

# Respect the selected Docker endpoint. Do not switch global Docker context.
image=catthehacker/ubuntu:act-latest
{
  printf 'GitWO commit: %s\n' "$(git rev-parse HEAD)"
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "GitWO source tree: dirty"
  else
    echo "GitWO source tree: clean"
  fi
  sw_vers
  uname -m
  go version
  act --version
  docker --version
  docker context show
  docker info --format 'Server={{.ServerVersion}} OS={{.OperatingSystem}} Architecture={{.Architecture}}'
  docker system df
  df -h "$build_dir"
} 2>&1 | tee "$log_dir/preflight.log"

# Reuse the image when its architecture matches; never prune unrelated data.
platform="$(docker image inspect "$image" --format '{{.Os}}/{{.Architecture}}' 2>/dev/null || true)"
if [[ "$platform" != linux/amd64 ]]; then
  docker pull --platform linux/amd64 "$image" 2>&1 | tee "$log_dir/image-pull.log"
fi
docker image inspect "$image" --format '{{.Os}}/{{.Architecture}} {{.Id}}' | tee "$log_dir/image.log"
test "$(docker image inspect "$image" --format '{{.Os}}/{{.Architecture}}')" = linux/amd64

go build -o "$build_dir/gitwo" ./cmd/gitwo 2>&1 | tee "$log_dir/build.log"
go test -count=1 ./... 2>&1 | tee "$log_dir/go-tests.log"

# The adapter resolves Docker context itself. Do not export a synthetic socket.
bash labs/local-ci/run-cli-acceptance.sh "$build_dir/gitwo" 2>&1 | tee "$log_dir/cli.log"
grep -Fxq CLI_ACCEPTANCE_VERIFIED "$log_dir/cli.log"
echo MACOS_CLI_ACCEPTANCE_VERIFIED | tee "$log_dir/verdict.log"
