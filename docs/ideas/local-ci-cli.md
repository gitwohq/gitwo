# Experimental local CI command

Related to #4, research #5 and adapter #7.

Run from the selected Git worktree, including a nested directory:

```sh
gitwo test --ci --workflow ci.yml --trust
gitwo test --ci --workflow .github/workflows/ci.yml --event push --job test --trust
```

ACT and a reachable Docker engine must already be installed. The command resolves the current Git worktree root, requires explicit workflow selection and trust, then delegates to the ACT adapter. The default event is workflow_dispatch, architecture is linux/amd64 and runner mapping is ubuntu-latest=catthehacker/ubuntu:act-latest. Override with --event, --architecture and --runner-image.

The command streams output and returns normal ACT process status verbatim; adapter or validation errors exit 1, cancellation during execution exits 130. This is not GitHub Actions parity or a security sandbox. Trust the workflow, local ACT config and entire workspace; ignored/default dotenv flags are not a guarantee that files are inaccessible to code. No automatic credentials, dependency installation, runner scheduling or worker-count overrides are provided. --workers is intentionally not supported: matrix jobs and test-runner processes differ. No guaranteed container cleanup, concurrent-run isolation or macOS/OrbStack end-to-end support yet.

CI verifies command argument mapping, explicit opt-in, exit status mapping and current worktree resolution. Linux binary acceptance exercises positive/negative controls from a nested directory of a dirty linked worktree. Until the new run is green, these are test definitions, not verified results.
