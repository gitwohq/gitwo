package localci

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// TestACTWorktreeAcceptance invokes real ACT only when explicitly enabled.
func TestACTWorktreeAcceptance(t *testing.T) {
	if os.Getenv("GITWO_ACT_ACCEPTANCE") != "1" {
		t.Skip("set GITWO_ACT_ACCEPTANCE=1 with ACT and Docker installed")
	}
	if runtime.GOOS == "windows" {
		t.Fatal("real ACT acceptance currently targets Unix hosts")
	}
	root := t.TempDir()
	repo := filepath.Join(root, "repo")
	worktree := filepath.Join(root, "worktree")
	if err := os.Mkdir(repo, 0700); err != nil {
		t.Fatal(err)
	}
	git := func(dir string, args ...string) string {
		t.Helper()
		cmd := exec.Command("git", args...)
		cmd.Dir = dir
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("git %v: %v: %s", args, err, out)
		}
		return string(out)
	}
	write := func(dir, path, value string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, path), []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
	}
	git(repo, "init", "-b", "main")
	git(repo, "config", "user.name", "GitWO Acceptance")
	git(repo, "config", "user.email", "gitwo@example.invalid")
	git(repo, "remote", "add", "origin", "https://github.com/gitwohq/gitwo.git")
	if err := os.MkdirAll(filepath.Join(repo, ".github", "workflows"), 0700); err != nil {
		t.Fatal(err)
	}
	workflow := ".github/workflows/acceptance.yml"
	write(repo, workflow, `name: Worktree acceptance
on: workflow_dispatch
jobs:
  verify:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      - shell: bash
        run: |
          set -euo pipefail
          test "$(cat tracked.txt)" = dirty-worktree
          test "$(cat untracked.txt)" = new-worktree
          test ! -S /var/run/docker.sock
          test -z "${GITWO_ACCEPTANCE_SECRET:-}"
          echo WORKTREE_CONTENT_VERIFIED
          test "$(cat verdict.txt)" = pass
`)
	write(repo, "tracked.txt", "committed")
	write(repo, "verdict.txt", "pass")
	git(repo, "add", ".")
	git(repo, "commit", "-m", "fixture")
	git(repo, "worktree", "add", "-b", "acceptance", worktree)
	write(worktree, "tracked.txt", "dirty-worktree")
	write(worktree, "untracked.txt", "new-worktree")
	write(worktree, ".env", "GITWO_ACCEPTANCE_SECRET=never-import")
	head := git(worktree, "rev-parse", "HEAD")
	for _, tc := range []struct {
		value string
		code  int
	}{{"pass", 0}, {"fail", 1}} {
		write(worktree, "verdict.txt", tc.value)
		before := git(worktree, "status", "--porcelain")
		var logs bytes.Buffer
		adapter := ACT{Stdout: &logs, Stderr: &logs}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
		result, err := adapter.Run(ctx, ACTRequest{Workspace: worktree, Workflow: workflow, Trusted: true})
		cancel()
		t.Log(logs.String())
		if err != nil || result.ExitCode != tc.code || !strings.Contains(logs.String(), "WORKTREE_CONTENT_VERIFIED") {
			t.Fatalf("acceptance %s: result=%+v err=%v", tc.value, result, err)
		}
		if git(worktree, "rev-parse", "HEAD") != head || git(worktree, "status", "--porcelain") != before {
			t.Fatal("adapter changed worktree HEAD or status")
		}
		if git(repo, "status", "--porcelain") != "" {
			t.Fatal("adapter modified main checkout")
		}
	}
}
