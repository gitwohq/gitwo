# RSpec Hopper lab

Related: #4 and #5. This is a synthetic workload independent of the GitWO CLI. It pins Hopper's upstream commit `6c00c5c770c32c9a48eab2d3373bf04271532e98` (source version 0.3.0); the package registry release and full dependency lock have not been verified. See the [upstream README](https://github.com/prsimp/rspec-hopper/blob/6c00c5c770c32c9a48eab2d3373bf04271532e98/README.md).

## Native control

From the repository root, with Ruby 3.3 and a dedicated local Redis instance reachable at your chosen URL:

```sh
cd labs/rspec-hopper
bundle install
bundle exec rspec spec
export HOPPER_REDIS_URL=redis://127.0.0.1:16379/0
export HOPPER_BUILD_ID="$(uuidgen)"
export HOPPER_WORKER_ID=native
bundle exec rspec-hopper work --unit example --processes 4 --report-on-exit -- spec
```

The Redis URL is an example; start a dedicated Redis server at that address first (e.g. a local container with a loopback-only published port). Do not use an application Redis. The default per-process boot mode avoids shared-boot assumptions. Use a new build ID on every run. Expected: 16 passing examples and exit 0. Check the aggregate verdict, not individual workers' output.

## ACT matrix control

Run from the repository root after completing the basic [ACT smoke test](../../docs/ideas/local-ci-spike.md). Install ACT, start Docker, and pre-pull a compatible runner image as described there. The following creates a dedicated disposable network and Redis container; no published ports are necessary.

```sh
export DOCKER_HOST="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
LAB_ID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
NETWORK="gitwo-hopper-$LAB_ID"
REDIS_CONTAINER="gitwo-hopper-redis-$LAB_ID"

docker network create "$NETWORK"
docker run -d --name "$REDIS_CONTAINER" --network "$NETWORK" --network-alias hopper-redis redis:7-alpine
docker exec "$REDIS_CONTAINER" redis-cli ping
```

Proceed only when Redis returns PONG. Run positive and negative controls against the same isolated service using distinct build IDs:

```sh
run_hopper() {
  act workflow_dispatch \
    -W .github/workflows/hopper-spike.yml \
    --network "$NETWORK" \
    --container-architecture linux/amd64 \
    --container-daemon-socket - \
    --pull=false \
    --env HOPPER_BUILD_ID="$(uuidgen)" \
    --env HOPPER_REDIS_URL=redis://hopper-redis:6379/0 \
    --input "inject_failure=$1" \
    -P ubuntu-latest=catthehacker/ubuntu:act-latest
}
run_hopper false
echo "Positive exit: $?"
run_hopper true
echo "Negative exit: $?"
```

Expected positive result: matrix completes; JSON summary has 16 total examples, 16 finalized units, passed verdict, no failures, exit 0. Expected negative result: one permanent failing unit, 16 finalized units, failed verdict, report exit 1 and ACT nonzero. A setup error, missing report or timeout is not a successful negative control. Worker exit 0 alone is not evidence that tests passed. Also verify that more than one worker actually executed units; four started containers do not prove distribution.

The workflow requires explicit shared Redis and build ID environment variables; it is intended for ACT, not GitHub-hosted execution without additional infrastructure. Ruby setup action compatibility must be verified. The AMD64 runner is only an initial compatibility option; benchmark native ARM64 separately. Capture versions, image digests and the resolved Gemfile.lock for reproducible measurements.

After ACT has stopped, remove only the resources created above:

```sh
docker rm -f "$REDIS_CONTAINER"
docker network rm "$NETWORK"
```

## Acceptance

- Positive and negative controls: pending.
- Matrix distribution and authoritative report: pending.
- Worker crash, Redis interruption, flaky retry and timing benchmarks: future experiments.
- No GitWO production changes or integration claims.

## Verified hosted results

[Run 4](https://github.com/gitwohq/gitwo/actions/runs/47229566845) confirmed the baseline, four-process Hopper execution, and positive/negative report controls (16/16 finalized examples in both modes).

[Run 9](https://github.com/gitwohq/gitwo/actions/runs/47230229726) additionally confirmed worker SIGKILL, incomplete build exit 3, successful reclaim (one reclaim and zero retries), successful same-worker transient retry (one retry and zero reclaims), and missing build exit 2. These are Linux hosted runner results, not ACT/macOS results or performance benchmarks.

A final hosted step now stops the disposable Redis service and asks for a fresh report on a previously passing build. Expected: unreachable verdict and exit 2. This is a reporter outage control, not a mid-execution Redis recovery experiment. [Run 11](https://github.com/gitwohq/gitwo/actions/runs/47230447915) passed this control.

## Scaling benchmark

Run from this lab directory with installed dependencies and a dedicated reachable Redis service:

```sh
BENCHMARK_REPEATS=3 bundle exec ruby benchmark/run.rb
```

The benchmark compares serial RSpec with Hopper using 1, 2, 4 and 8 processes on the same machine. Each runs the same 64 examples with deterministic wait durations (6.4 seconds of nominal serial sleep), a fixed RSpec seed, and a fresh Hopper build ID. One warmup per configuration is excluded; three measured rounds rotate configuration order. Every sample must pass correctness checks. The script records execution and separate report wall times, median total time, min/max and speedup over plain RSpec, plus raw samples and basic runner metadata in `benchmark-results-wait.json` or `benchmark-results-cpu.json`. The hosted workflow uploads the JSON before the Redis outage control.

This is a synthetic wait-bound workload, not a CPU-bound, Rails, ACT or multi-machine benchmark. The comparison includes Ruby process startup, scheduling and report overhead, but excludes dependency installation and Redis startup. One-process Hopper versus plain RSpec gives an end-to-end overhead comparison, not an isolated Redis latency measurement. No CPU or memory metrics yet. Benchmark values are observational, not CI performance gates. Verified results are recorded below.


## Benchmark findings

Sources: [hosted run 15](https://github.com/gitwohq/gitwo/actions/runs/47230799984), [hosted run 18](https://github.com/gitwohq/gitwo/actions/runs/47230992840), [comparison run 1](https://github.com/gitwohq/gitwo/actions/runs/47231331481). Raw measured samples and source run metadata are retained in [results/](results/).

Run 18 (Ruby 3.3.14, Linux x86_64, 4 reported logical CPUs, 3 measured repetitions per case):

| Mode | Wait-bound median total (s) | CPU-bound median total (s) |
| --- | ---: | ---: |
| Plain RSpec | 6.650 | 2.745 |
| Hopper 1 | 7.098 | 3.247 |
| Hopper 2 | 4.820 | 3.276 |
| Hopper 4 | 3.564 | 2.728 |
| Hopper 8 | 2.680 | 2.715 |

The CPU workload performs 64 million simple Ruby loop iterations across 64 examples. The wait workload sleeps a nominal 6.4 seconds in series. Hopper speeds up the wait workload, but the CPU workload shows no meaningful end-to-end speedup in this environment. Do not infer the reason from logical CPU count alone; cgroup limits, CPU utilization and process startup costs need measurement.

Comparison run 1 uses a different synthetic fixture: 16 equal-sized files with skewed durations, 64 examples, no historical runtime data. Plain RSpec median: 6.668 s.

| Workers | parallel_tests filesize (s) | Hopper file (s) | Hopper example (s) |
| --- | ---: | ---: | ---: |
| 2 | 5.438 | 5.194 | 5.243 |
| 4 | 5.104 | 3.375 | 3.420 |
| 8 | 3.195 | 2.951 | 2.619 |

Hopper file mode saves 33.9% versus filesize grouping at four workers; example mode saves 18.0% at eight. These are observations for this particular deliberately skewed workload, not general claims against parallel_tests. Historical runtime grouping remains untested. File versus example granularity has different context-hook semantics and overhead. All comparisons exclude dependency and Redis startup, and use independent hosted runs rather than a controlled local Mac.

Next: profile aggregate process CPU time and memory, record effective CPU quotas, compare runtime-based static grouping, and validate the ACT matrix on macOS. Do not select a default worker count or runner for GitWO based on these results alone.


## Runtime-aware comparison and resource profiling

The comparison now includes parallel_tests runtime grouping (2/4/8 workers) as well as filesize grouping and both Hopper unit types. An independent serial calibration run uses the upstream RuntimeLogger, validates all 64 examples and all 16 file timings, and freezes the resulting runtime log before warmups or measurements. Missing historical timings are forbidden. Calibration cost is reported separately and excluded from the timed comparisons.

Linux resource profiling is a separate one-sample-per-configuration pass without warmups. It records cumulative user/system CPU time from wait4 (including waited descendants), sampled peak summed process-group RSS at nominal 50 ms intervals, sample count, and cgroup v2 CPU/memory limits where available. The Hopper report is profiled separately. Summed RSS can double count shared memory, may miss short-lived peaks and excludes Redis; it is not PSS, cgroup memory peak, or a complete system footprint. Profiling perturbs elapsed time, so do not combine these results with uninstrumented timing medians. Both outputs are uploaded as artifacts. Validation pending.
