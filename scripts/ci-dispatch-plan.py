#!/usr/bin/python3
"""Plans a manual run (workflow_dispatch) of .github/workflows/tests.yml and checks that it fits the time budget of its jobs.

Used twice: by the "changes" job of the workflow (the plan decides which jobs run and how the UI test job is split) and by
scripts/ci-remote-test.sh before it dispatches the workflow, so a selection that cannot work fails in seconds on the developer
machine and not after a 30-minute build.

  ci-dispatch-plan.py plan [options]     validates the inputs of the run and prints the plan as `name=value` lines (the format of
                                         $GITHUB_OUTPUT); the message of an invalid input goes to stderr and the exit code is 1
  ci-dispatch-plan.py slice N JOBS K     prints `first=<number> count=<repetitions>`: the repetitions of job K (1-based) when N
                                         repetitions are spread over JOBS jobs; the numbers are global (job 2 continues after job 1)

Inputs of `plan` (all optional; the defaults are the run without inputs, which is the full UI test set in shards and unchanged):
  --selection TEXT    UI tests to run: `Class` or `Class/testMethod`, separated by spaces, commas or line breaks. Empty: the full set.
  --repeat N          repetitions of the selection (default 1); more than one needs a selection
  --fast auto|yes|no  run the fast job as well; auto (default): yes for a full run, no for a selection
  --collect none|collect|collect-all  audit collect mode of scripts/stress-audits.sh for the repetitions (needs a selection)
  --max-jobs N        number of UI jobs of a full run and upper limit of the jobs of a repetition series (default 4, UI_SHARD_COUNT)
  --tests-dir, --durations   the UI test sources and the weights file (defaults of scripts/ui-test-shards.py)

Outputs of `plan`:
  run_fast, run_ui, run_scripts   true or false; a selection run skips the script tests, a full run keeps today's decision (everything)
  ui_mode        `shards` (the full set, split by scripts/ui-test-shards.py as before) or `repeat` (the selection, N repetitions)
  ui_selection   the selection, separated by single spaces (what TAGWERK_UI_ONLY expects); empty for the full set
  ui_repeat      repetitions in total (1 for the full set)
  ui_collect     none, collect or collect-all
  ui_shards      JSON list of the numbers of the UI jobs, e.g. [1,2,3,4]
  ui_shard_total number of UI jobs
  reason         one sentence for the job summary (the estimate of a repetition series is part of it)

Time budget of a repetition job (measured values of .github/workflows/tests.yml, see its header): a job has 5400 s of run budget
(TAGWERK_RUN_BUDGET_SECONDS of manual runs). One repetition takes the summed weights of the selected classes in
app/TagwerkUITests/ui-test-durations.txt (a single method counts as its class weight divided by the number of tests of the class;
a class without a weight counts as the mean of the listed ones), times 1.3 for a loaded runner (the same class needed up to 2.5 times
the median in different runs, 1.3 is the factor the test timeouts of the workflow use). A job also needs about 900 s for the build
with a warm cache and the boot of the simulator. A cold build (up to 2700 s) can still make a job run out of budget; the repetition
loop of app/test-all.sh then stops before a repetition that no longer fits and the job fails with "INCOMPLETE REPETITION SERIES".
If the estimate does not fit, the plan fails with the largest repetition count that does.
"""
import argparse
import importlib.util
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Run budget of a manual run (TAGWERK_RUN_BUDGET_SECONDS of the UI job of .github/workflows/tests.yml), in seconds.
RUN_BUDGET_SECONDS = 5400
# Build with a warm cache, boot of the simulator and the permissions, in seconds.
JOB_OVERHEAD_SECONDS = 900
# Factor for a loaded runner.
LOAD_FACTOR = 1.3
# More repetitions than this are never planned, whatever the estimate says (a typing error such as 1000 instead of 10).
MAX_REPETITIONS = 400

IDENTIFIER = re.compile(r"^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$")


def load_shards_module():
    spec = importlib.util.spec_from_file_location("ui_test_shards", ROOT / "scripts" / "ui-test-shards.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class PlanError(Exception):
    """An input of the run that cannot work; the message tells how to fix it."""


def parse_selection(text, classes):
    """Returns the entries of the selection as a list without duplicates; raises PlanError for an unknown class or method.
    A method of a class that is selected as a whole is redundant and dropped."""
    entries = []
    for token in re.split(r"[\s,]+", text.strip()):
        if not token:
            continue
        if not IDENTIFIER.match(token):
            raise PlanError(f'Invalid selection entry "{token}" (expected Class or Class/testMethod)')
        class_name, _, method = token.partition("/")
        if class_name not in classes:
            raise PlanError(f'Unknown UI test class "{class_name}" (not found in app/TagwerkUITests)')
        if method and method not in classes[class_name]:
            raise PlanError(f'Unknown test method "{class_name}/{method}" (the class has: {", ".join(classes[class_name])})')
        if token not in entries:
            entries.append(token)
    whole_classes = {entry for entry in entries if "/" not in entry}
    return [entry for entry in entries if "/" not in entry or entry.partition("/")[0] not in whole_classes]


def seconds_per_repetition(entries, classes, durations):
    """Estimated seconds of one repetition of the selection (without the load factor)."""
    shards = load_shards_module()
    weights, _ = shards.weights_for(sorted(classes), durations)
    total = 0.0
    for entry in entries:
        class_name, _, method = entry.partition("/")
        weight = weights[class_name]
        total += weight / len(classes[class_name]) if method else weight
    return total


def job_seconds(repetitions, per_repetition):
    return JOB_OVERHEAD_SECONDS + repetitions * per_repetition * LOAD_FACTOR


def slice_of(total, jobs, job):
    """Repetitions of job `job` (1-based): the first `total % jobs` jobs get one more. Returns (first number, count)."""
    base, extra = divmod(total, jobs)
    count = base + (1 if job <= extra else 0)
    first = sum(base + (1 if previous <= extra else 0) for previous in range(1, job)) + 1
    return first, count


def plan(selection, repeat, fast, collect, max_jobs, tests_dir, durations_file):
    if fast not in ("auto", "yes", "no"):
        raise PlanError(f'Invalid fast "{fast}" (expected auto, yes or no)')
    if collect not in ("none", "collect", "collect-all"):
        raise PlanError(f'Invalid collect "{collect}" (expected none, collect or collect-all)')
    if not re.match(r"^[0-9]+$", repeat.strip() or "1"):
        raise PlanError(f'Invalid repeat "{repeat}" (expected a positive integer)')
    repetitions = int(repeat.strip() or "1")
    if repetitions < 1 or repetitions > MAX_REPETITIONS:
        raise PlanError(f"Invalid repeat {repetitions} (expected 1 to {MAX_REPETITIONS})")

    shards = load_shards_module()
    classes = shards.read_classes(tests_dir)
    entries = parse_selection(selection, classes)

    if not entries:
        if repetitions != 1:
            raise PlanError("Repetitions need a selection: the full set runs once, split over the UI jobs (give selection=Class[/testMethod] ...)")
        if collect != "none":
            raise PlanError("The collect mode needs a selection (it belongs to a repetition series)")
        shard_numbers = list(range(1, max_jobs + 1))
        run_fast = fast != "no"
        return {
            "run_fast": str(run_fast).lower(), "run_ui": "true", "run_scripts": "true",
            "ui_mode": "shards", "ui_selection": "", "ui_repeat": "1", "ui_collect": "none",
            "ui_shards": "[" + ",".join(map(str, shard_numbers)) + "]", "ui_shard_total": str(max_jobs),
            "reason": "Full run: every job runs." + ("" if run_fast else " The fast job was switched off (fast=no)."),
        }

    durations = shards.read_durations(Path(durations_file))
    per_repetition = seconds_per_repetition(entries, classes, durations)
    jobs = min(max_jobs, repetitions)
    per_job = math.ceil(repetitions / jobs)
    needed = job_seconds(per_job, per_repetition)
    if needed > RUN_BUDGET_SECONDS:
        fits_per_job = int((RUN_BUDGET_SECONDS - JOB_OVERHEAD_SECONDS) // (per_repetition * LOAD_FACTOR))
        if fits_per_job < 1:
            raise PlanError(
                f"The selection is too long for one job: one repetition is estimated at {per_repetition:.0f} s "
                f"(x {LOAD_FACTOR} on a loaded runner, plus {JOB_OVERHEAD_SECONDS} s for build and boot) against a budget of "
                f"{RUN_BUDGET_SECONDS} s per job. Select fewer or shorter tests.")
        raise PlanError(
            f"{repetitions} repetition(s) do not fit: {per_job} per job on {jobs} job(s) are estimated at {needed:.0f} s "
            f"(one repetition {per_repetition:.0f} s x {LOAD_FACTOR} + {JOB_OVERHEAD_SECONDS} s for build and boot) against a "
            f"budget of {RUN_BUDGET_SECONDS} s per job. At most {fits_per_job * max_jobs} repetition(s) fit on {max_jobs} job(s); "
            f"for more, start several runs.")
    run_fast = fast == "yes"
    reason = (f"Selection run: {' '.join(entries)} x {repetitions} on {jobs} UI job(s), no retry; estimated {per_repetition:.0f} s per repetition, "
              f"{per_job} per job at most (about {needed:.0f} s of {RUN_BUDGET_SECONDS} s).")
    if collect != "none":
        reason += f" Audit mode: {collect}."
    return {
        "run_fast": str(run_fast).lower(), "run_ui": "true", "run_scripts": "false",
        "ui_mode": "repeat", "ui_selection": " ".join(entries), "ui_repeat": str(repetitions), "ui_collect": collect,
        "ui_shards": "[" + ",".join(map(str, range(1, jobs + 1))) + "]", "ui_shard_total": str(jobs),
        "reason": reason,
    }


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    subcommands = parser.add_subparsers(dest="command", required=True)
    plan_parser = subcommands.add_parser("plan")
    plan_parser.add_argument("--selection", default="")
    plan_parser.add_argument("--repeat", default="1")
    plan_parser.add_argument("--fast", default="auto")
    plan_parser.add_argument("--collect", default="none")
    plan_parser.add_argument("--max-jobs", type=int, default=4)
    plan_parser.add_argument("--tests-dir", default=str(ROOT / "app" / "TagwerkUITests"))
    plan_parser.add_argument("--durations")
    slice_parser = subcommands.add_parser("slice")
    slice_parser.add_argument("total", type=int)
    slice_parser.add_argument("jobs", type=int)
    slice_parser.add_argument("job", type=int)
    arguments = parser.parse_args(argv)

    if arguments.command == "slice":
        if arguments.total < 1 or arguments.jobs < 1 or not 1 <= arguments.job <= arguments.jobs:
            print("Invalid arguments (expected N >= 1, JOBS >= 1 and 1 <= K <= JOBS)", file=sys.stderr)
            return 2
        first, count = slice_of(arguments.total, arguments.jobs, arguments.job)
        print(f"first={first} count={count}")
        return 0

    durations_file = arguments.durations or str(Path(arguments.tests_dir) / "ui-test-durations.txt")
    try:
        result = plan(arguments.selection, arguments.repeat, arguments.fast, arguments.collect, arguments.max_jobs,
                      arguments.tests_dir, durations_file)
    except PlanError as error:
        print(f"Invalid manual run: {error}", file=sys.stderr)
        return 1
    for name, value in result.items():
        print(f"{name}={value}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
