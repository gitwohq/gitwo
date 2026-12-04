package cmd

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/gitwohq/gitwo/internal/localci"
)

func TestLocalCICommandSelection(t *testing.T) {
	for _, workflow := range []string{"ci.yml", ".github/workflows/ci.yml"} {
		t.Run(workflow, func(t *testing.T) {
			root := t.TempDir()
			calls := 0
			resolve := func(context.Context) (string, error) { return root, nil }
			run := func(_ context.Context, req localci.ACTRequest, stdout, stderr io.Writer) (localci.Result, error) {
				calls++
				if req.Workspace != root || req.Workflow != filepath.Join(".github", "workflows", "ci.yml") ||
					req.Event != "push" || req.Job != "rspec" || req.Architecture != "linux/arm64" ||
					req.RunnerImage != "example/image:tag" || !req.Trusted {
					t.Fatalf("unexpected request: %+v", req)
				}
				fmt.Fprint(stdout, "workflow output")
				fmt.Fprint(stderr, "workflow diagnostic")
				return localci.Result{ExitCode: 0}, nil
			}
			command := newTestCommand(resolve, run)
			var stdout, stderr bytes.Buffer
			command.SetOut(&stdout)
			command.SetErr(&stderr)
			command.SetArgs([]string{"--ci", "--workflow", workflow, "--trust", "--event", "push", "--job", "rspec", "--architecture", "linux/arm64", "--runner-image", "example/image:tag"})
			if err := command.Execute(); err != nil {
				t.Fatal(err)
			}
			if calls != 1 || stdout.String() != "workflow output" || stderr.String() != "workflow diagnostic" {
				t.Fatalf("calls=%d stdout=%q stderr=%q", calls, stdout.String(), stderr.String())
			}
		})
	}
}

func TestLocalCICommandRejectsImplicitExecution(t *testing.T) {
	for _, args := range [][]string{
		{},
		{"--workflow", "ci.yml", "--trust"},
		{"--ci", "--trust"},
		{"--ci", "--workflow", "ci.yml"},
		{"--ci", "--workflow", "ci.yml", "--trust", "--workers", "4"},
		{"--ci", "--workflow", "ci.yml", "--trust", "--max-jobs", "0"},
		{"--ci", "--workflow", "ci.yml", "--trust", "--max-jobs", "-1"},
		{"--ci", "--workflow", "ci.yml", "--trust", "--max-jobs", "many"},
	} {
		t.Run(strings.Join(args, " "), func(t *testing.T) {
			command := newTestCommand(
				func(context.Context) (string, error) {
					t.Fatal("invalid invocation attempted workspace resolution")
					return "", nil
				},
				func(context.Context, localci.ACTRequest, io.Writer, io.Writer) (localci.Result, error) {
					t.Fatal("invalid invocation attempted execution")
					return localci.Result{}, nil
				},
			)
			command.SetArgs(args)
			if err := command.Execute(); err == nil {
				t.Fatal("expected rejection")
			}
		})
	}
}

func TestLocalCICommandExitCode(t *testing.T) {
	for _, tc := range []struct {
		name string
		code int
		err  error
		want int
	}{
		{"success", 0, nil, 0},
		{"failure", 1, nil, 1},
		{"custom status", 7, nil, 7},
		{"infrastructure error", -1, errors.New("missing ACT"), 1},
		{"invalid status", -1, nil, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			command := newTestCommand(
				func(context.Context) (string, error) { return t.TempDir(), nil },
				func(context.Context, localci.ACTRequest, io.Writer, io.Writer) (localci.Result, error) {
					return localci.Result{ExitCode: tc.code}, tc.err
				},
			)
			command.SetArgs([]string{"--ci", "--workflow", "ci.yml", "--trust"})
			if got := commandExitCode(command.Execute()); got != tc.want {
				t.Fatalf("exit code %d, want %d", got, tc.want)
			}
		})
	}
}

func TestCurrentWorktreeFromSubdirectory(t *testing.T) {
	root := t.TempDir()
	git := exec.Command("git", "init", "-b", "main", root)
	if out, err := git.CombinedOutput(); err != nil {
		t.Fatalf("git init: %v: %s", err, out)
	}
	nested := filepath.Join(root, "nested")
	if err := os.Mkdir(nested, 0700); err != nil {
		t.Fatal(err)
	}
	t.Chdir(nested)
	got, err := currentWorktree(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	expectedInfo, err := os.Stat(root)
	if err != nil {
		t.Fatal(err)
	}
	actualInfo, err := os.Stat(got)
	if err != nil || !os.SameFile(expectedInfo, actualInfo) {
		t.Fatalf("resolved %q instead of %q: %v", got, root, err)
	}
}

func TestLocalCIMaxJobs(t *testing.T) {
	for _, tc := range []struct {
		name string
		args []string
		want int
	}{
		{"default", nil, 0},
		{"serial", []string{"--max-jobs", "1"}, 1},
		{"four", []string{"--max-jobs", "4"}, 4},
	} {
		t.Run(tc.name, func(t *testing.T) {
			calls := 0
			command := newTestCommand(
				func(context.Context) (string, error) { return t.TempDir(), nil },
				func(_ context.Context, req localci.ACTRequest, _, _ io.Writer) (localci.Result, error) {
					calls++
					if req.MaxJobs != tc.want {
						t.Fatalf("MaxJobs=%d, want %d", req.MaxJobs, tc.want)
					}
					return localci.Result{}, nil
				},
			)
			command.SetArgs(append([]string{"--ci", "--workflow", "ci.yml", "--trust"}, tc.args...))
			if err := command.Execute(); err != nil {
				t.Fatal(err)
			}
			if calls != 1 {
				t.Fatalf("runner invoked %d times", calls)
			}
		})
	}
}
