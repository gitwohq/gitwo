# ACT global concurrency research

Related to #4 and blocked #15. This is a research-only prototype, not a production GitWO feature or an upstream pull request.

## Observed defect

[PR #15 run 13](https://github.com/gitwohq/gitwo/actions/runs/47243339801/job/144739420732) measured four overlapping matrix test steps with --concurrent-jobs 1. ACT v0.2.89 uses a nested parallel executor for each matrix and another for outer job groups. The flag does not bound the number of individual executing jobs.

Pinned upstream: [4f411281](https://github.com/nektos/act/commit/4f411281417e88660bea1c1a1749aa71ae0bd60f). Relevant files: pkg/runner/runner.go, reusable_workflow.go, run_context.go, pkg/common/executor.go.

## Prototype

patch.py applies a small source transformation to a disposable upstream checkout. Share a cancellation-aware channel semaphore across concrete job executors in a plan stage, inheriting the channel via context in child plans. Keep existing matrix limits and dependency stages. Do not acquire a leaf slot for a reusable workflow wrapper: otherwise a wrapper can hold the last slot while waiting for its own children, deadlocking at limit 1. Remote/local wrappers are not themselves bounded by the leaf budget; planning, remote fetches and other orchestration work remain separate.

The prototype changes upstream flag behavior for this isolated experiment only. It does not modify workflow YAML, GitWO production code, existing #15 acceptance, or publish a custom ACT build. It is not ready for upstream submission.

## Evidence gate

CI builds both unmodified and patched binaries from the same pinned commit, pulls the same AMD64 runner image once, then checks:
- Two independent three-member matrices (per-group caps 3 and 2): stock ACT at cap 2 must demonstrate oversubscription; patched ACT at caps 1 and 2 must obey the global leaf cap and both per-group caps.
- A reusable workflow with a three-member child matrix plus an ordinary job: patched caps 1 and 2 must complete all four jobs and aggregate successfully, without timeout.
- Every expected start/end marker occurs once. Timestamp overlap is measured inside instrumented steps, not the full container lifetime. An intentional exact-peak check also catches accidental serialization for these fixtures. A 180-second timeout guards each run.

No new result is claimed before CI finishes. Follow-up before upstream proposal: direct failure/cleanup and cancellation tests, multiple concurrent/nested reusable calls, remote reusable calls, repeated plans, race tests and existing upstream regressions. Existing upstream job result propagation and fairness are not independently established by this prototype. Consider preserving the old outer-group option and adding a distinct explicit global leaf limit to avoid breaking users' expectations. No production merge of #15 until the actual backend contract is satisfied.
