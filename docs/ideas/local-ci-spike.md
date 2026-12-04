# Local CI execution spike

Related: #4 (local CI RFC), #1 (environment lifecycle), #3 (execution backends).

This is an opt-in feasibility fixture, not a new GitWO command. The default workflow and CLI remain unchanged. No Ruby, Redis, or application setup is required for this first experiment.

## Prerequisites

Install act and a working Docker-compatible engine. On macOS, use the active Docker context, including OrbStack, Docker Desktop or Colima. Confirm free disk space before pulling runner images.

```sh
docker info
docker system df
act --version
export DOCKER_HOST="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
```

Run from the GitWO worktree containing this fixture. The example uses an AMD64 compatibility image; on Apple Silicon, evaluate ARM64 separately with a compatible runner image. Do not compare emulated timings with native timings.

```sh
docker pull --platform linux/amd64 catthehacker/ubuntu:act-latest
docker image inspect catthehacker/ubuntu:act-latest --format '{{.Os}}/{{.Architecture}}'
```

The image tag is illustrative and mutable. Record the resolved image digest and act version for repeatable experiments.

## Positive control

```sh
act workflow_dispatch \
  -W .github/workflows/local-ci-spike.yml \
  --container-architecture linux/amd64 \
  --container-daemon-socket - \
  --pull=false \
  -P ubuntu-latest=catthehacker/ubuntu:act-latest
```

Expected: workers 1-4 report their identities, hostnames and architecture; the aggregate job reports success and the process exits zero. Record observed concurrency from the logs rather than assuming matrix expansion implies concurrency.

## Negative control

```sh
act workflow_dispatch \
  -W .github/workflows/local-ci-spike.yml \
  --container-architecture linux/amd64 \
  --container-daemon-socket - \
  --pull=false \
  --input inject_failure=true \
  -P ubuntu-latest=catthehacker/ubuntu:act-latest
```

Expected: worker 2 fails intentionally, the remaining workers are not canceled by fail-fast, the aggregate job does not report success, and act exits nonzero. Record the exit status immediately after each command with `echo $?`. A skipped aggregate or false green is a failed acceptance criterion, not a passing experiment.

## Record results

| Check | Expected | Observed |
| --- | --- | --- |
| Four distinct workers | 1-4 | Pending |
| Positive control | Exit 0 | Pending |
| Intentional failure | Nonzero exit | Pending |
| Aggregate failure detection | No false green | Pending |
| Worktree checkout | Correct fixture | Pending |
| Apple Silicon ARM64 | Compatible image/actions | Pending |
| Cleanup | No unrelated resource changes | Pending |

No production secrets are required. The runner socket is not mounted in job containers. Do not prune unrelated Docker volumes or containers.

## Next stages (after validation)

1. Add a synthetic distributed RSpec/Hopper lab with one shared Redis queue, a fresh build ID, isolated worker state, aggregate reports and positive/negative controls.
2. Evaluate reusable project-managed runner images, local service provisioning and cancellation.
3. Decide the minimal optional ACT adapter and the semantics of the proposed `gitwo test --ci --workers 4` CLI. Do not change the project's matrix implicitly.
4. Benchmark native execution versus container processes and matrix jobs, measuring setup separately from execution.

The smoke fixture has not yet been executed on a local Mac. Do not claim runner parity or Hopper support based on this fixture alone.
