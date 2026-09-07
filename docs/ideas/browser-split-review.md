# Browser-native split review for GitWo

## Status

Product/revival idea. Not yet a committed implementation contract.

## Context

GitWo already owns the local Git worktree lifecycle. A natural revival direction is to make two worktrees directly reviewable in the browser, not only manageable from the shell.

Adjacent inspiration: Sidebranch runs multiple branches/worktrees on separate local dev-server ports and exposes side-by-side visual review. Chrome is also evolving native Split View support for two tabs in one browser window.

## Product idea

Add an optional GitWo review flow that can open two worktree-backed app instances side by side:

```text
worktree A / main
  -> dev server A

worktree B / candidate
  -> dev server B

GitWo review
  -> open both URLs
  -> use native Chrome Split View when browser capability is available
  -> otherwise fall back to adjacent tabs or a GitWo-owned side-by-side page
```

Possible CLI shape, illustrative only:

```text
gitwo review main feature/foo

gitwo review --base main --candidate feature/foo
```

GitWo should preserve strict Git semantics. The review feature should operate on existing/created worktrees rather than inventing a second branch model.

## Browser capability model

Do not hard-code the feature to one browser API. Model presentation as capabilities:

- `native_split_view`
- `side_by_side_web`
- `adjacent_tabs`
- optional `overlay` / `blend` later

For Chrome, use the native Split View API only when it is publicly supported and stable for extensions. Until then, open both tabs and provide a one-click/manual fallback.

A browser extension or local companion may be required because an ordinary web page cannot directly control browser chrome/UI split state.

## Why this belongs in GitWo

GitWo already knows exact branch/worktree identities and paths. It can therefore become the local substrate for:

```text
create/attach worktree
  -> start app per worktree
  -> open baseline + candidate
  -> human visual investigation
```

This complements Plywo rather than overlaps with it:

```text
Plywo
  -> automated behavioral evidence and regression detection

GitWo
  -> local worktree lifecycle and human investigation surface
```

A future integration could let Plywo emit an `Investigate locally` action that hands exact baseline/candidate refs to GitWo.

## Sidebranch findings worth reusing

Sidebranch is useful as an adjacent implementation reference, especially for:

- one dev server per review worktree
- dedicated ports per pane/worktree
- persistent local worktrees for fast switching
- dependency reinstall only when lockfile/content identity changes
- side-by-side, blend, and layer visual comparison modes
- browser extension as a bridge between local daemon state and browser UI

These are useful patterns, not a reason to vendor Sidebranch wholesale.

## Execution semantics

Keep the distinction learned from Plywo/Sidebranch research:

- warm local worktrees are fine
- app/dev-server state should be explicit per worktree
- shared singletons such as DB/emulators must be clearly modeled because they can make A/B comparisons non-independent
- dependency/bootstrap work should be reused by content hash where safe rather than rerun blindly
- exact branch/ref identity should remain visible in the review surface

A local GitWo review environment can tolerate looser isolation than hosted Plywo, but it should still make shared state explicit so users do not mistake a contaminated A/B comparison for independent behavior.

## Proposed review flow

```text
gitwo review --base main --candidate feature/foo
        |
        +-> resolve/create worktrees
        +-> discover project type
        +-> resolve per-worktree dev command
        +-> allocate ports
        +-> restore/reuse dependencies where safe
        +-> start both app instances
        +-> wait for readiness
        +-> open browser presentation
```

Potential browser presentation order:

```text
native Chrome Split View
  -> GitWo side-by-side web shell
  -> adjacent tabs
```

The user should not need to manually find two ports or two worktree paths.

## Potential configuration

Illustrative only:

```yaml
review:
  command: "bin/rails server -p {port}"
  ready_path: "/"
  base_port: 4410
  browser: "chrome"
  presentation: "auto"
  copy:
    - ".env"
```

Framework detection may provide sensible defaults for Rails, Next.js/Vite, Django and other common stacks, while explicit configuration remains available for complex apps.

## Plywo integration

A future handoff could look like:

```text
Plywo Behavioral Review
  -> finding requires human inspection
  -> Investigate locally
  -> gitwo review --base <sha> --candidate <sha>
  -> native/local A/B browser review
```

The contract should pass exact refs/SHAs rather than branch names only, so the local investigation corresponds to the same subjects Plywo reviewed.

## Non-goals for the first slice

- replacing Plywo automated behavioral comparison
- implementing hosted multi-tenant sandboxing
- building a universal process supervisor for every possible stack
- depending on an undocumented browser API as the only presentation path

## Potential follow-ups

- define `gitwo review` CLI contract
- discover/start per-worktree dev servers
- define per-worktree port allocation
- add readiness probes
- add browser-extension/local-companion capability detection
- support native Chrome Split View when stable
- provide browser-agnostic fallback
- optionally add Sidebranch-like side-by-side/blend/layer modes
- define content-addressed dependency/bootstrap reuse
- define integration contract for `Plywo -> Investigate locally -> GitWo`
