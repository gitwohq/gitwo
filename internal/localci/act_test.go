package localci

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"
	"time"
)

func fixture(t *testing.T) ACTRequest {
	t.Helper()
	root := t.TempDir()
	workflow := filepath.Join(".github", "workflows", "test.yml")
	if err := os.MkdirAll(filepath.Join(root, filepath.Dir(workflow)), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, workflow), []byte("name: test\n"), 0600); err != nil {
		t.Fatal(err)
	}
	return ACTRequest{Workspace: root, Workflow: workflow, Trusted: true}
}

func TestBuildACTPlan(t *testing.T) {
	req := fixture(t)
	req.Job = "test"
	plan, err := BuildACTPlan(req)
	if err != nil {
		t.Fatal(err)
	}
	root, err := filepath.EvalSymlinks(req.Workspace)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"workflow_dispatch", "-W", req.Workflow, "--container-architecture", "linux/amd64",
		"--container-daemon-socket", "-", "--pull=false", "-P", "ubuntu-latest=catthehacker/ubuntu:act-latest",
		"--secret-file", "", "--env-file", "", "--var-file", "", "--input-file", "", "--secret", "GITHUB_TOKEN=", "-j", "test"}
	if plan.Directory != root || !reflect.DeepEqual(plan.Args, want) {
		t.Fatalf("unexpected plan: %+v", plan)
	}
}

func TestInvalidRequests(t *testing.T) {
	req := fixture(t)
	for _, tc := range []struct {
		name   string
		change func(*ACTRequest)
	}{
		{"missing workflow", func(r *ACTRequest) { r.Workflow = "" }},
		{"missing file", func(r *ACTRequest) { r.Workflow = ".github/workflows/missing.yml" }},
		{"absolute", func(r *ACTRequest) { r.Workflow = filepath.Join(r.Workspace, r.Workflow) }},
		{"outside", func(r *ACTRequest) { r.Workflow = "../test.yml" }},
		{"bad event", func(r *ACTRequest) { r.Event = "--help" }},
		{"bad job", func(r *ACTRequest) { r.Job = "--help" }},
		{"bad architecture", func(r *ACTRequest) { r.Architecture = "windows/amd64" }},
		{"negative max jobs", func(r *ACTRequest) { r.MaxJobs = -1 }},
		{"bad image", func(r *ACTRequest) { r.RunnerImage = "foo=bar" }},
	} {
		t.Run(tc.name, func(t *testing.T) {
			modified := req
			tc.change(&modified)
			if _, err := BuildACTPlan(modified); err == nil {
				t.Fatal("expected rejection")
			}
		})
	}
}

func TestRejectSymlink(t *testing.T) {
	req := fixture(t)
	outside := filepath.Join(t.TempDir(), "other.yml")
	if err := os.WriteFile(outside, []byte("name: other"), 0600); err != nil {
		t.Fatal(err)
	}
	req.Workflow = filepath.Join(".github", "workflows", "link.yml")
	if err := os.Symlink(outside, filepath.Join(req.Workspace, req.Workflow)); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	if _, err := BuildACTPlan(req); err == nil {
		t.Fatal("accepted symlink outside workspace")
	}
}

func fakeBinary(t *testing.T, body string) string {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("POSIX process fixture")
	}
	path := filepath.Join(t.TempDir(), "fake")
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0700); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestRunPreservesExitAndWorkspace(t *testing.T) {
	req := fixture(t)
	t.Setenv("DOCKER_HOST", "unix:///example.sock")
	t.Setenv("DOCKER_CONTEXT", "")
	fake := fakeBinary(t, "printf '%s\\n' \"$PWD\" \"$DOCKER_HOST\" \"$@\"; echo diagnostic >&2; exit 7")
	var stdout, stderr bytes.Buffer
	result, err := (ACT{Binary: fake, Stdout: &stdout, Stderr: &stderr}).Run(context.Background(), req)
	if err != nil || result.ExitCode != 7 {
		t.Fatalf("result=%+v err=%v", result, err)
	}
	root, _ := filepath.EvalSymlinks(req.Workspace)
	if !strings.Contains(stdout.String(), root+"\nunix:///example.sock\nworkflow_dispatch\n") ||
		!strings.Contains(stderr.String(), "diagnostic") {
		t.Fatalf("stdout=%q stderr=%q", stdout.String(), stderr.String())
	}
}

func TestRunResolvesDockerContext(t *testing.T) {
	req := fixture(t)
	t.Setenv("DOCKER_HOST", "")
	t.Setenv("DOCKER_CONTEXT", "")
	docker := fakeBinary(t, "test \"$1\" = context && test \"$2\" = inspect || exit 8; printf 'unix:///context.sock\\n'")
	act := fakeBinary(t, "test \"$DOCKER_HOST\" = unix:///context.sock")
	result, err := (ACT{Binary: act, DockerBinary: docker}).Run(context.Background(), req)
	if err != nil || result.ExitCode != 0 {
		t.Fatalf("result=%+v err=%v", result, err)
	}
}

func TestRunRequiresTrustAndExecutable(t *testing.T) {
	req := fixture(t)
	req.Trusted = false
	if result, err := (ACT{}).Run(context.Background(), req); err == nil || result.ExitCode != -1 {
		t.Fatalf("untrusted execution: %+v %v", result, err)
	}
	req.Trusted = true
	if result, err := (ACT{Binary: filepath.Join(t.TempDir(), "absent")}).Run(context.Background(), req); err == nil || result.ExitCode != -1 {
		t.Fatalf("missing executable: %+v %v", result, err)
	}
}

func TestRunCancellation(t *testing.T) {
	req := fixture(t)
	t.Setenv("DOCKER_HOST", "unix:///example.sock")
	t.Setenv("DOCKER_CONTEXT", "")
	fake := fakeBinary(t, "exec sleep 30")
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	start := time.Now()
	result, err := (ACT{Binary: fake}).Run(ctx, req)
	if !errors.Is(err, context.DeadlineExceeded) || result.ExitCode != -1 || time.Since(start) > 7*time.Second {
		t.Fatalf("cancellation: %+v %v", result, err)
	}
}

func TestBuildACTPlanMaxJobs(t *testing.T) {
	for _, tc := range []struct {
		name string
		max  int
		want []string
	}{
		{"default", 0, nil},
		{"serial", 1, []string{"--concurrent-jobs", "1"}},
		{"four", 4, []string{"--concurrent-jobs", "4"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			req := fixture(t)
			baseline, err := BuildACTPlan(req)
			if err != nil {
				t.Fatal(err)
			}
			req.MaxJobs = tc.max
			plan, err := BuildACTPlan(req)
			if err != nil {
				t.Fatal(err)
			}
			want := append(baseline.Args, tc.want...)
			if !reflect.DeepEqual(plan.Args, want) {
				t.Fatalf("args=%v, want %v", plan.Args, want)
			}
		})
	}
}
