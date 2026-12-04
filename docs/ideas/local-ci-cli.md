# Experimental local CI command

Related to #4, research #5 and adapter #7.

Run from the selected Git worktree, including a nested directory:

```sh
gitwo test --ci --workflow ci.yml --trust
gitwo test --ci --workflow .github/workflows/ci.yml --event push --job test --trust
```

ACT and a reachable Docker engine must already be installed. The command resolves the current Git worktree root, requires explicit workflow selection and trust, then delegates to the ACT adapter. The default event is workflow_dispatch, architecture is linux/amd64 and runner mapping is ubuntu-latest=catthehacker/ubuntu:act-latest. Override with --event, --architecture and --runner-image.

The command streams output and returns normal ACT process status verbatim; adapter or validation errors exit 1, cancellation during execution exits 130. This is not GitHub Actions parity or a security sandbox. Trust the workflow, local ACT config and entire workspace; ignored/default dotenv flags are not a guarantee that files are inaccessible to code. No automatic credentials, dependency installation, runner scheduling or worker-count overrides are provided. --workers is intentionally not supported: matrix jobs and test-runner processes differ. No guaranteed container cleanup, concurrent-run isolation or macOS/OrbStack end-to-end support yet.

CI verifies command argument mapping, explicit opt-in, exit status mapping and current worktree resolution. Linux binary acceptance exercises positive/negative controls from a nested directory of a dirty linked worktree. Both pre-merge CLI runs passed: https://github.com/gitwohq/gitwo/actions/runs/47239721532 and https://github.com/gitwohq/gitwo/actions/runs/47239780028.


## Explicit ACT job concurrency

```sh
gitwo test --ci --workflow ci.yml --max-jobs 4 --trust
```

The optional positive integer maps to ACT v0.2.89's --concurrent-jobs. Omitting the flag preserves ACT's default; explicit zero and negative values are rejected. The limit caps simultaneous CI jobs, not matrix size or per-job RSpec processes. Existing workflow matrix and dependencies are unchanged. A separate --workers interface for project-specific test schedulers remains unimplemented.

The hosted acceptance defines six matrix jobs and checks all six start/end timestamps, observed overlapping test-step intervals, positive and intentional negative aggregate verdicts, and worktree invariants at limits 1 and 4. The overlap measurement covers instrumented steps, not container startup/teardown or all possible workflows. The tests have not yet been verified on this branch. No generic zero-job detection or cancellation-cleanup guarantee is introduced by this change.
