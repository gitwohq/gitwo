# Local CI ACT adapter (experimental)

Related: [RFC #4](https://github.com/gitwohq/gitwo/issues/4), [research PR #5](https://github.com/gitwohq/gitwo/pull/5).

The internal localci package accepts an explicitly selected workspace and workflow, builds a command without invoking a shell, resolves the active Docker endpoint and executes ACT with streamed output. ACT must already be installed. This package does not register a CLI command or install dependencies.

- Select one regular YAML file directly under the workspace's .github/workflows. Reject symlinked workflow files and directories. The caller supplies the workspace root; this is not a git worktree discovery API.
- Default event is workflow_dispatch; push and pull_request are supported without synthesized event payloads. An optional job is selected by ID.
- Default architecture is linux/amd64 and the default ubuntu-latest image is catthehacker/ubuntu:act-latest. Other runner labels are not explicitly mapped. The image is mutable; this is not a reproducible pinned environment.
- No automatic image refresh (ACT --pull=false); missing images may still be downloaded by ACT. Docker socket mounting is disabled by default.
- Explicit empty secret/env/var/input file flags and blank GITHUB_TOKEN avoid the corresponding default ACT dotenv loading and token discovery. ACT configuration, inherited environment and workflow code are still trusted, not sandboxed. Do not run untrusted repositories. The adapter requires explicit trust and does not supply secrets, inputs or arbitrary flags.
- Stream stdout/stderr and preserve normal ACT exit status verbatim. Infrastructure/start errors and cancellation return an error and ExitCode -1. A nonzero ACT status is not necessarily a test failure.
- Context cancellation interrupts ACT on Unix and allows up to five seconds before forced termination. Windows uses the standard process kill. No guarantee of container or descendant cleanup; do not globally prune Docker resources. Concurrent runs, unique artifact directories and resource ownership are future work.
- No Hopper, Redis, or Ruby dependencies in the core adapter. No automatic worker-count mapping.

Verification: unit tests use fake ACT and Docker executables. Hosted Linux/macOS unit CI is separate from the real ACT research workflows. Actual adapter-driven Docker execution, uncommitted worktree content behavior, macOS/OrbStack acceptance, and public CLI integration remain follow-up work.
