# Experimental local CI command

Related to #4, research #5 and adapter #7.

Run from the selected Git worktree, including a nested directory:

```sh
gitwo test --ci --workflow ci.yml --trust
gitwo test --ci --workflow .github/workflows/ci.yml --event push --job test --trust
```

ACT and a reachable Docker engine must already be installed. The command resolves the current Git worktree root, requires explicit workflow selection and trust, then delegates to the ACT adapter. The default event is workflow_dispatch, architecture is linux/amd64 and runner mapping is ubuntu-latest=catthehacker/ubuntu:act-latest. Override with --event, --architecture and --runner-image.

The command streams output and returns normal ACT process status verbatim; adapter or validation errors exit 1, cancellation during execution exits 130. This is not GitHub Actions parity or a security sandbox. Trust the workflow, local ACT config and entire workspace; ignored/default dotenv flags are not a guarantee that files are inaccessible to code. No automatic credentials, dependency installation, runner scheduling or worker-count overrides are provided. --workers is intentionally not supported: matrix jobs and test-runner processes differ. No guaranteed container cleanup, concurrent-run isolation or macOS/OrbStack end-to-end support yet.

CI verifies command argument mapping, explicit opt-in, exit status mapping and current worktree resolution. Linux binary acceptance exercises positive/negative controls from a nested directory of a dirty linked worktree. Both pre-merge CLI runs passed: https://github.com/gitwohq/gitwo/actions/runs/47239721532 and https://github.com/gitwohq/gitwo/actions/runs/47239780028. Linux hosted acceptance is not evidence of a macOS container runtime.


## Apple Silicon / OrbStack acceptance

On a real Mac with Go (see go.mod), ACT and OrbStack installed and running, select the existing OrbStack context for this invocation only:

```sh
docker context ls
DOCKER_CONTEXT=orbstack bash labs/local-ci/run-macos-acceptance.sh
```

Use the actual context name if it differs. The runner builds a temporary GitWO binary, runs the Go suite, checks the Docker endpoint and image architecture, pulls the AMD64 runner image only if necessary, then runs the existing dirty linked-worktree positive/negative controls. It keeps evidence in a temporary directory printed on exit, including versions, image identity, build/test logs and CLI output. Review logs before sharing them. A final MACOS_CLI_ACCEPTANCE_VERIFIED marker is required for success. The script does not change the active Docker context, remove unrelated Docker resources, push code or publish releases. It tests the default AMD64 emulation path only; native ARM64, other runtimes, concurrent executions and cancellation cleanup are separate acceptance targets.

If storage is exhausted, inspect the preflight log and resolve it manually. Do not run broad Docker prune commands automatically. A failed preflight or acceptance is not a pass. No macOS/OrbStack runtime result has been recorded yet.
