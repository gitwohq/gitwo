// Package localci runs explicitly selected, trusted local CI workflows.
package localci

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// ACTRequest selects one workflow in a specific workspace.
// Workflow execution is arbitrary code execution; Trusted must be explicit.
type ACTRequest struct {
	Workspace    string
	Workflow     string
	Event        string
	Job          string
	Architecture string
	RunnerImage  string
	Trusted      bool
	// MaxJobs caps simultaneous ACT jobs. Zero preserves ACT defaults.
	MaxJobs int
}

type ACTPlan struct {
	Directory string
	Args      []string
}

type Result struct {
	// ExitCode is the exact ACT process status, not an interpreted test verdict.
	// -1 means the process could not start or was interrupted.
	ExitCode int
}

type ACT struct {
	Binary       string
	DockerBinary string
	Stdout       io.Writer
	Stderr       io.Writer
}

// BuildACTPlan performs filesystem validation without starting Docker or ACT.
func BuildACTPlan(req ACTRequest) (ACTPlan, error) {
	if strings.TrimSpace(req.Workspace) == "" || strings.TrimSpace(req.Workflow) == "" {
		return ACTPlan{}, errors.New("workspace and explicit workflow are required")
	}
	root, err := filepath.Abs(req.Workspace)
	if err != nil {
		return ACTPlan{}, err
	}
	root, err = filepath.EvalSymlinks(root)
	if err != nil {
		return ACTPlan{}, fmt.Errorf("workspace: %w", err)
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		return ACTPlan{}, errors.New("workspace must be a directory")
	}
	if filepath.IsAbs(req.Workflow) {
		return ACTPlan{}, errors.New("workflow must be relative to the selected workspace")
	}
	relative := filepath.Clean(req.Workflow)
	expectedDir := filepath.Join(".github", "workflows")
	if filepath.Dir(relative) != expectedDir {
		return ACTPlan{}, errors.New("workflow must be a file directly in .github/workflows")
	}
	ext := filepath.Ext(relative)
	if ext != ".yml" && ext != ".yaml" {
		return ACTPlan{}, errors.New("workflow must have .yml or .yaml extension")
	}
	actual, err := filepath.EvalSymlinks(filepath.Join(root, relative))
	if err != nil {
		return ACTPlan{}, fmt.Errorf("workflow: %w", err)
	}
	if actual != filepath.Join(root, relative) {
		return ACTPlan{}, errors.New("symlinked workflows or workflow directories are not supported")
	}
	info, err = os.Stat(actual)
	if err != nil || !info.Mode().IsRegular() {
		return ACTPlan{}, errors.New("workflow must be a regular file")
	}
	event := req.Event
	if event == "" {
		event = "workflow_dispatch"
	}
	switch event {
	case "workflow_dispatch", "push", "pull_request":
	default:
		return ACTPlan{}, fmt.Errorf("unsupported event %q", event)
	}
	arch := req.Architecture
	if arch == "" {
		arch = "linux/amd64"
	}
	if arch != "linux/amd64" && arch != "linux/arm64" {
		return ACTPlan{}, errors.New("architecture must be linux/amd64 or linux/arm64")
	}
	image := req.RunnerImage
	if image == "" {
		image = "catthehacker/ubuntu:act-latest"
	}
	if strings.ContainsAny(image, " \t\r\n=") {
		return ACTPlan{}, errors.New("invalid runner image")
	}
	args := []string{event, "-W", relative, "--container-architecture", arch,
		"--container-daemon-socket", "-", "--pull=false",
		"-P", "ubuntu-latest=" + image,
		"--secret-file", "", "--env-file", "",
		"--var-file", "", "--input-file", "",
		"--secret", "GITHUB_TOKEN="}
	if req.MaxJobs < 0 {
		return ACTPlan{}, errors.New("max jobs must be positive when specified")
	}
	if req.MaxJobs > 0 {
		args = append(args, "--concurrent-jobs", strconv.Itoa(req.MaxJobs))
	}
	if req.Job != "" {
		if strings.HasPrefix(req.Job, "-") || strings.ContainsAny(req.Job, " \t\r\n") {
			return ACTPlan{}, errors.New("invalid job ID")
		}
		args = append(args, "-j", req.Job)
	}
	return ACTPlan{Directory: root, Args: args}, nil
}

// Run requires a trusted workflow. ACT and its local configuration are not a sandbox.
func (a ACT) Run(ctx context.Context, req ACTRequest) (Result, error) {
	failure := Result{ExitCode: -1}
	if !req.Trusted {
		return failure, errors.New("explicit trust is required before running local CI")
	}
	plan, err := BuildACTPlan(req)
	if err != nil {
		return failure, err
	}
	binary := a.Binary
	if binary == "" {
		binary = "act"
	}
	binary, err = exec.LookPath(binary)
	if err != nil {
		return failure, fmt.Errorf("ACT executable: %w", err)
	}
	host := os.Getenv("DOCKER_HOST")
	if host == "" || os.Getenv("DOCKER_CONTEXT") != "" {
		docker := a.DockerBinary
		if docker == "" {
			docker = "docker"
		}
		cmd := exec.CommandContext(ctx, docker, "context", "inspect", "--format", "{{.Endpoints.docker.Host}}")
		cmd.Dir = plan.Directory
		output, err := cmd.Output()
		if err != nil {
			return failure, fmt.Errorf("resolve Docker context: %w", err)
		}
		host = strings.TrimSpace(string(output))
		if host == "" {
			return failure, errors.New("Docker context returned an empty endpoint")
		}
	}
	cmd := exec.CommandContext(ctx, binary, plan.Args...)
	cmd.Dir = plan.Directory
	cmd.Env = append(cmd.Environ(), "DOCKER_HOST="+host)
	cmd.Stdout = a.Stdout
	cmd.Stderr = a.Stderr
	// Give ACT an opportunity to clean up its own containers before forced termination.
	if runtime.GOOS != "windows" {
		cmd.Cancel = func() error { return cmd.Process.Signal(os.Interrupt) }
	}
	cmd.WaitDelay = 5 * time.Second
	err = cmd.Run()
	if ctx.Err() != nil {
		return failure, ctx.Err()
	}
	if err == nil {
		return Result{ExitCode: 0}, nil
	}
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) && exitErr.ExitCode() >= 0 {
		return Result{ExitCode: exitErr.ExitCode()}, nil
	}
	return failure, fmt.Errorf("ACT execution: %w", err)
}
