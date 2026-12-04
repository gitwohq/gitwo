package cmd

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"

	"github.com/gitwohq/gitwo/internal/localci"
	"github.com/spf13/cobra"
)

type localCIExitError struct {
	code int
}

func (e *localCIExitError) Error() string {
	return fmt.Sprintf("ACT exited with status %d", e.code)
}

func commandExitCode(err error) int {
	if err == nil {
		return 0
	}
	var status *localCIExitError
	if errors.As(err, &status) {
		return status.code
	}
	return 1
}

type ciRunner func(context.Context, localci.ACTRequest, io.Writer, io.Writer) (localci.Result, error)

func currentWorktree(ctx context.Context) (string, error) {
	out, err := exec.CommandContext(ctx, "git", "rev-parse", "--show-toplevel").Output()
	if err != nil {
		return "", fmt.Errorf("resolve current worktree: %w", err)
	}
	return filepath.Clean(strings.TrimRight(string(out), "\r\n")), nil
}

func newTestCommand(resolve func(context.Context) (string, error), run ciRunner) *cobra.Command {
	var ci, trusted bool
	var maxJobs int
	var workflow, event, job, arch, image string
	command := &cobra.Command{
		Use:           "test --ci --workflow <file> --trust",
		Short:         "Run a trusted GitHub Actions workflow locally with ACT (experimental)",
		Args:          cobra.NoArgs,
		SilenceUsage:  true,
		SilenceErrors: true,
		RunE: func(cmd *cobra.Command, args []string) error {
			if !ci {
				return errors.New("only --ci mode is supported")
			}
			if strings.TrimSpace(workflow) == "" {
				return errors.New("--workflow is required; no workflow is selected automatically")
			}
			if !trusted {
				return errors.New("--trust is required: ACT runs repository workflow code and is not a sandbox")
			}
			if cmd.Flags().Changed("max-jobs") && maxJobs <= 0 {
				return errors.New("--max-jobs must be a positive integer")
			}
			ctx, stop := signal.NotifyContext(cmd.Context(), os.Interrupt)
			defer stop()
			workspace, err := resolve(ctx)
			if err != nil {
				return err
			}
			path := filepath.FromSlash(workflow)
			if filepath.Base(path) == path {
				path = filepath.Join(".github", "workflows", path)
			}
			request := localci.ACTRequest{
				Workspace:    workspace,
				Workflow:     path,
				Event:        event,
				Job:          job,
				Architecture: arch,
				RunnerImage:  image,
				Trusted:      trusted,
				MaxJobs:      maxJobs,
			}
			result, err := run(ctx, request, cmd.OutOrStdout(), cmd.ErrOrStderr())
			if errors.Is(ctx.Err(), context.Canceled) {
				return &localCIExitError{code: 130}
			}
			if err != nil {
				return err
			}
			if result.ExitCode < 0 {
				return errors.New("ACT did not return a normal process exit status")
			}
			if result.ExitCode != 0 {
				return &localCIExitError{code: result.ExitCode}
			}
			return nil
		},
	}
	flags := command.Flags()
	flags.IntVar(&maxJobs, "max-jobs", 0, "Maximum simultaneous ACT jobs (omitted: ACT default; does not change matrix size)")
	flags.BoolVar(&ci, "ci", false, "Execute a GitHub Actions workflow using ACT")
	flags.BoolVar(&trusted, "trust", false, "Acknowledge local execution of trusted repository code")
	flags.StringVar(&workflow, "workflow", "", "Workflow filename or path under .github/workflows (required)")
	flags.StringVar(&event, "event", "workflow_dispatch", "ACT event: workflow_dispatch, push, or pull_request")
	flags.StringVar(&job, "job", "", "Optional workflow job ID")
	flags.StringVar(&arch, "architecture", "linux/amd64", "Container architecture")
	flags.StringVar(&image, "runner-image", "catthehacker/ubuntu:act-latest", "Image for ubuntu-latest")
	return command
}

func init() {
	rootCmd.AddCommand(newTestCommand(currentWorktree, func(ctx context.Context, req localci.ACTRequest, stdout, stderr io.Writer) (localci.Result, error) {
		return (localci.ACT{Stdout: stdout, Stderr: stderr}).Run(ctx, req)
	}))
}
