#!/usr/bin/env python3
"""Experimental ACT leaf-job limiter, only for the pinned research checkout."""
from pathlib import Path
import sys

path = Path(sys.argv[1]) / "pkg/runner/runner.go"
source = path.read_text()

def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit("Unexpected upstream source; refusing to patch")
    source = source.replace(old, new, 1)

replace_once(
    "func (runner *runnerImpl) NewPlanExecutor(plan *model.Plan) common.Executor {",
    """// A reusable workflow inherits the root execution's leaf-job budget.
type experimentalLeafBudgetKey struct{}

func (runner *runnerImpl) NewPlanExecutor(plan *model.Plan) common.Executor {""",
)
replace_once(
    "\t\t\tpipeline := make([]common.Executor, 0)",
    """			budget, ok := ctx.Value(experimentalLeafBudgetKey{}).(chan struct{})
			if !ok {
				budget = make(chan struct{}, runner.config.GetConcurrentJobs())
				ctx = context.WithValue(ctx, experimentalLeafBudgetKey{}, budget)
			}
			pipeline := make([]common.Executor, 0)""",
)
replace_once(
    "\t\t\t\t\t\tjobName := fmt.Sprintf",
    """						// Reusable workflow wrappers must not hold a leaf slot
						// while their child jobs wait for one.
						if rc.Run.Job().Uses == "" {
							select {
							case budget <- struct{}{}:
							case <-ctx.Done():
								return ctx.Err()
							}
							defer func() { <-budget }()
							if err := ctx.Err(); err != nil {
								return err
							}
						}
						jobName := fmt.Sprintf""",
)
path.write_text(source)
