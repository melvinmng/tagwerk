#!/usr/bin/python3
"""Sends a long UI test run to GitHub Actions instead of running it on this machine, waits for it and prints a compact result.

The workflow .github/workflows/tests.yml has a manual trigger (workflow_dispatch) with inputs for a selection of UI tests and for
repetitions of it. This script is the way for agents to use it: it checks that the branch is pushed, dispatches the workflow with a
unique token (part of the run name, so the script finds its own run even when other agents dispatch at the same time), waits, and
prints the result of every job, the report of a repetition series and the failed tests.

Usage:
  scripts/ci-remote-test.py [options] Class[/testMethod] ...     run a selection of UI tests (several entries are fine)
  scripts/ci-remote-test.py [options] --full                     run the full UI test set (about an hour per shard)
  scripts/ci-remote-test.py --attach RUN_ID                      wait for a run that was started before, then print the result

Options:
  --repeat N           repeat the selection N times, spread over up to 4 macOS jobs, no retry (default 1)
  --collect            audit collect mode for the repetitions: the audits do not fail, the report lists the findings
  --collect-all        like --collect and also the findings that the allowlist accepts (for allowlist maintenance)
  --fast yes|no|auto   run the fast job (package and app unit tests) as well; auto: no for a selection, yes for --full
  --no-wait            dispatch, print the run id and the URL, do not wait (continue with --attach RUN_ID)
  --timeout MINUTES    longest wait for the run to finish (default 150)
  --out DIR            folder for the downloaded report (default: a new folder below the temporary folder)
  --dry-run            check everything and print the dispatch command, start nothing
  --allow-dirty        do not warn about uncommitted changes (they are not part of a run in any case)
  --branch NAME        branch to run (default: the current branch)

What a run tests: the pushed head of the branch (not the working tree); before dispatching, the script refuses a branch that is not
pushed or is not at the same commit as its remote branch, because a run of another commit would answer another question. The same
check of the inputs runs here (scripts/ci-dispatch-plan.py) that the workflow runs: a selection that does not exist or repetitions
that do not fit the time budget of a job are refused in seconds.

Exit codes: 0 all jobs passed, 1 a job failed (tests failed), 2 usage error, 3 refused before dispatch (branch state or inputs),
4 the wait timed out (the run keeps going: --attach RUN_ID), 5 the dispatch worked but the run was not found, 6 the run was cancelled.
"""
import argparse
import datetime
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
WORKFLOW_FILE = "tests.yml"
EXIT_PASSED, EXIT_FAILED, EXIT_USAGE, EXIT_REFUSED, EXIT_TIMEOUT, EXIT_NOT_FOUND, EXIT_CANCELLED = 0, 1, 2, 3, 4, 5, 6


class Refused(Exception):
    """The run must not be started (branch state or inputs)."""


# --- pure logic (tested by scripts/tests/test_ci_remote_test.py) -------------------------------------------------------------------

def normalize_selection(entries):
    """Splits entries on spaces and commas and removes duplicates, keeping the order: ['A, B', 'A/testX'] -> 'A B A/testX'."""
    result = []
    for entry in entries:
        for token in re.split(r"[\s,]+", entry.strip()):
            if token and token not in result:
                result.append(token)
    return " ".join(result)


def new_token(now=None, random_hex=None):
    """A token that is unique for every run of this script: UTC time to the second plus 6 random hex digits."""
    now = now or datetime.datetime.now(datetime.timezone.utc)
    return f"rt-{now.strftime('%Y%m%d%H%M%S')}-{random_hex or secrets.token_hex(3)}"


def dispatch_arguments(selection, repeat, fast, collect, token):
    """The `-f name=value` fields of `gh workflow run`."""
    return {"selection": selection, "repeat": str(repeat), "fast": fast, "collect": collect, "token": token}


def find_run(runs, token, head_sha):
    """The run among `gh run list --json databaseId,displayTitle,headSha,...` that carries the token in its title and was started for
    the commit that was checked. The token alone is unique; the commit is a second check that a branch that moved is noticed."""
    marker = f"[{token}]"
    matches = [run for run in runs if marker in (run.get("displayTitle") or "")]
    if not matches:
        return None
    for run in matches:
        if run.get("headSha") == head_sha:
            return run
    # The token is unique, so a run with it exists, but for another commit: the branch moved between the check and the dispatch.
    raise Refused(f"The run {matches[0].get('databaseId')} was started for commit {matches[0].get('headSha')}, not for {head_sha}: "
                  "the branch moved after the check. Start it again.")


def remote_state_message(local_sha, remote_sha, remote_is_ancestor, local_is_ancestor):
    """Empty when the branch is at its remote branch; otherwise why a run would test the wrong commit."""
    if remote_sha is None:
        return "The branch is not pushed to the remote (git push -u origin <branch>)."
    if remote_sha == local_sha:
        return ""
    if remote_is_ancestor:
        return "The branch has commits that are not pushed: the run would test the older remote state (git push)."
    if local_is_ancestor:
        return "The remote branch has commits that this checkout lacks: the run would test a state that is not this one (git pull)."
    return "The local and the remote branch have diverged: merge or rebase, then push."


def exit_code_for(run, jobs):
    """Exit code of a finished run: a failed job counts even when the run reports something else (a cancelled sibling)."""
    conclusions = [job.get("conclusion") for job in jobs]
    if any(value in ("failure", "timed_out", "startup_failure") for value in conclusions) or run.get("conclusion") in ("failure", "timed_out", "startup_failure"):
        return EXIT_FAILED
    if run.get("conclusion") == "cancelled" or "cancelled" in conclusions:
        return EXIT_CANCELLED
    return EXIT_PASSED


def format_duration(started, completed):
    if not started or not completed:
        return "-"
    parse = lambda text: datetime.datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ")
    seconds = int((parse(completed) - parse(started)).total_seconds())
    return f"{seconds // 60} min {seconds % 60:02d} s"


def job_table(jobs):
    """One line per job: conclusion (or status while it runs), name, duration. Skipped jobs are collected in one last line: GitHub reports
    no usable times for them, and the name of a skipped job that has a name expression is the raw expression."""
    lines, skipped = [], []
    for job in jobs:
        name = job.get("name", "?")
        if "github.event_name" in name:
            name = "Fast tests"
        if job.get("conclusion") == "skipped":
            skipped.append(name)
            continue
        state = job.get("conclusion") or job.get("status") or "?"
        lines.append(f"  {state:<12} {name:<28} {format_duration(job.get('startedAt'), job.get('completedAt'))}")
    if skipped:
        lines.append(f"  skipped:     {', '.join(skipped)}")
    return "\n".join(lines)


def progress_summary(jobs):
    """A short line for the wait loop: the number of jobs per state."""
    counts = {}
    for job in jobs:
        state = job.get("conclusion") or job.get("status") or "?"
        counts[state] = counts.get(state, 0) + 1
    return ", ".join(f"{count} {state}" for state, count in sorted(counts.items())) or "no jobs yet"


FAILED_TEST_LINE = re.compile(r"Test [Cc]ase '(?:-\[)?(?:\S+\.)?(\w+)[ .](\w+)(?:\(\))?\]?' failed")


def failed_tests_from_log(text):
    """Names (Class/method) of the tests that a job log reports as failed, in order, without duplicates."""
    names = []
    for match in FAILED_TEST_LINE.finditer(text):
        name = f"{match.group(1)}/{match.group(2)}"
        if name not in names:
            names.append(name)
    return names


def retried_block_from_log(text):
    """The block under RETRIED UI TESTS of a job log (tests that failed once and passed the second time), without log prefixes."""
    lines = [re.sub(r"^\S+Z\s", "", line) for line in text.splitlines()]
    for index, line in enumerate(lines):
        if line.strip() == "RETRIED UI TESTS":
            block = []
            for follower in lines[index + 1:]:
                if follower.startswith("  "):
                    block.append(follower.rstrip())
                else:
                    break
            return block
    return []


# --- side effects --------------------------------------------------------------------------------------------------------------------

def run_command(arguments, check=True, input_text=None):
    result = subprocess.run(arguments, capture_output=True, text=True, input=input_text)
    if check and result.returncode != 0:
        raise RuntimeError(f"{' '.join(arguments)} failed ({result.returncode}): {(result.stderr or result.stdout).strip()}")
    return result


def git(*arguments, check=True):
    return run_command(["git", *arguments], check=check)


def check_branch(branch, allow_dirty):
    """Returns the commit to test. Refuses a detached HEAD, an unpushed branch and a branch that differs from its remote branch."""
    if branch == "HEAD":
        raise Refused("HEAD is detached: check out the branch that was pushed.")
    head_sha = git("rev-parse", "HEAD").stdout.strip()
    remote = git("config", f"branch.{branch}.remote", check=False).stdout.strip() or "origin"
    listing = run_command(["git", "ls-remote", "--heads", remote, f"refs/heads/{branch}"], check=False)
    if listing.returncode != 0:
        raise Refused(f"The remote {remote} could not be read: {listing.stderr.strip()}")
    remote_sha = listing.stdout.split()[0] if listing.stdout.strip() else None
    remote_is_ancestor = local_is_ancestor = False
    if remote_sha and remote_sha != head_sha:
        remote_is_ancestor = git("merge-base", "--is-ancestor", remote_sha, head_sha, check=False).returncode == 0
        local_is_ancestor = git("merge-base", "--is-ancestor", head_sha, remote_sha, check=False).returncode == 0
    message = remote_state_message(head_sha, remote_sha, remote_is_ancestor, local_is_ancestor)
    if message:
        raise Refused(message)
    if not allow_dirty and git("status", "--porcelain").stdout.strip():
        print("Note: the working tree has uncommitted changes; the run tests the pushed commit only.", file=sys.stderr)
    return head_sha


def check_plan(selection, repeat, fast, collect):
    """Runs the check of the workflow locally; returns its plan lines or raises Refused with its message."""
    command = [sys.executable, "-I", str(SCRIPT_DIR / "ci-dispatch-plan.py"), "plan", "--selection", selection, "--repeat", str(repeat),
               "--fast", fast, "--collect", collect]
    result = run_command(command, check=False)
    if result.returncode != 0:
        raise Refused(result.stderr.strip() or "The inputs are invalid.")
    return dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)


def dispatch(branch, fields):
    command = ["gh", "workflow", "run", WORKFLOW_FILE, "--ref", branch]
    for name, value in fields.items():
        command += ["-f", f"{name}={value}"]
    run_command(command)


def poll_seconds():
    return float(os.environ.get("CI_REMOTE_TEST_POLL_SECONDS", "30"))


def locate_run(branch, token, head_sha, deadline_seconds=180):
    """Waits until the run with the token shows up (a dispatch becomes visible after a few seconds)."""
    deadline = time.monotonic() + deadline_seconds
    interval = min(5.0, poll_seconds())
    while True:
        listing = run_command(["gh", "run", "list", "--workflow", WORKFLOW_FILE, "--event", "workflow_dispatch", "--branch", branch,
                               "--limit", "50", "--json", "databaseId,displayTitle,headSha,status,conclusion,url,createdAt"]).stdout
        run = find_run(json.loads(listing or "[]"), token, head_sha)
        if run:
            return run
        if time.monotonic() > deadline:
            return None
        time.sleep(interval)


def view_run(run_id):
    return json.loads(run_command(["gh", "run", "view", str(run_id), "--json", "status,conclusion,jobs,url,displayTitle,headSha"]).stdout)


def wait_for_run(run_id, timeout_minutes):
    """Polls until the run is completed; returns the final view, or None on timeout. Prints a line whenever the job states change."""
    deadline = time.monotonic() + timeout_minutes * 60
    last_line, last_print = "", 0.0
    while True:
        view = view_run(run_id)
        line = progress_summary(view.get("jobs", []))
        if line != last_line or time.monotonic() - last_print > 600:
            print(f"[{datetime.datetime.now().strftime('%H:%M:%S')}] {view.get('status')}: {line}", flush=True)
            last_line, last_print = line, time.monotonic()
        if view.get("status") == "completed":
            return view
        if time.monotonic() > deadline:
            return None
        time.sleep(poll_seconds())


def download_report(run_id, out_dir):
    """Downloads the artifact ui-report of a repetition series; returns its text or None."""
    result = run_command(["gh", "run", "download", str(run_id), "-n", "ui-report", "-D", str(out_dir)], check=False)
    report = Path(out_dir) / "ui-report.txt"
    return report.read_text() if result.returncode == 0 and report.is_file() else None


ANSI_SEQUENCE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")


def job_log(job_id):
    """The log of a job as plain text ('' when it cannot be read). The log has terminal escape sequences, which `gh api` refuses to print
    unless it is told to (--allow-escape-sequences, gh 2.104); an older gh without the flag prints them as they are."""
    endpoint = f"repos/{{owner}}/{{repo}}/actions/jobs/{job_id}/logs"
    result = run_command(["gh", "api", "--allow-escape-sequences", endpoint], check=False)
    if result.returncode != 0:
        result = run_command(["gh", "api", endpoint], check=False)
    return ANSI_SEQUENCE.sub("", result.stdout) if result.returncode == 0 else ""


def artifact_names(run_id):
    result = run_command(["gh", "api", f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/artifacts", "--jq", ".artifacts[].name"], check=False)
    return result.stdout.split() if result.returncode == 0 else []


def print_result(run_id, view, out_dir):
    jobs = view.get("jobs", [])
    print()
    print(f"Run {run_id}: {view.get('status')}, conclusion {view.get('conclusion')}  {view.get('url')}")
    print(job_table(jobs))
    report = download_report(run_id, out_dir)
    if report:
        print("\nREPORT OF THE REPETITIONS (artifact ui-report):")
        print(report.rstrip())
    for job in jobs:
        if job.get("conclusion") != "failure" and not job.get("name", "").startswith(("UI shard", "Fast tests")):
            continue
        text = job_log(job.get("databaseId"))
        if not text:
            continue
        failed = failed_tests_from_log(text)
        retried = retried_block_from_log(text)
        if job.get("conclusion") == "failure" and failed:
            print(f"\nFAILED TESTS in {job.get('name')} (from the job log):")
            print("\n".join(f"  - {name}" for name in failed))
        if retried:
            print(f"\nRETRIED UI TESTS in {job.get('name')} (failed once, passed the second time):")
            print("\n".join(retried))
    names = artifact_names(run_id)
    print(f"\nArtifacts: {', '.join(names) if names else 'none'}")
    print(f"All of them: gh run download {run_id} -D <folder>   (logs of a failed job: test-failure-*; per job log: gh run view {run_id} --log-failed)")


def build_parser():
    parser = argparse.ArgumentParser(description="Runs UI tests on GitHub Actions.", add_help=True)
    parser.add_argument("tests", nargs="*", help="Class or Class/testMethod entries")
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--collect", action="store_true")
    parser.add_argument("--collect-all", action="store_true")
    parser.add_argument("--fast", choices=["yes", "no", "auto"], default="auto")
    parser.add_argument("--no-wait", action="store_true")
    parser.add_argument("--timeout", type=int, default=150)
    parser.add_argument("--out")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--allow-dirty", action="store_true")
    parser.add_argument("--branch")
    parser.add_argument("--attach", metavar="RUN_ID")
    return parser


def main(argv):
    arguments = build_parser().parse_args(argv)
    out_dir = Path(arguments.out) if arguments.out else Path(tempfile.mkdtemp(prefix="tagwerk-ci-"))

    if arguments.attach:
        view = wait_for_run(arguments.attach, arguments.timeout)
        if view is None:
            print(f"Timed out after {arguments.timeout} minutes; the run is still going: scripts/ci-remote-test.py --attach {arguments.attach}")
            return EXIT_TIMEOUT
        print_result(arguments.attach, view, out_dir)
        return exit_code_for(view, view.get("jobs", []))

    selection = normalize_selection(arguments.tests)
    if bool(selection) == arguments.full:
        print("Give the UI tests to run (Class or Class/testMethod ...) or --full for the whole set, not both and not neither.", file=sys.stderr)
        return EXIT_USAGE
    if arguments.repeat < 1:
        print("--repeat needs a positive number.", file=sys.stderr)
        return EXIT_USAGE
    collect = "collect-all" if arguments.collect_all else "collect" if arguments.collect else "none"

    try:
        branch = arguments.branch or git("rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
        head_sha = check_branch(branch, arguments.allow_dirty)
        plan = check_plan(selection, arguments.repeat, arguments.fast, collect)
    except Refused as refusal:
        print(f"Refused: {refusal}", file=sys.stderr)
        return EXIT_REFUSED
    except RuntimeError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_USAGE

    token = new_token()
    fields = dispatch_arguments(selection, arguments.repeat, arguments.fast, collect, token)
    print(f"Branch {branch} at {head_sha[:10]}: {plan.get('reason', '')}")
    if arguments.dry_run:
        print("Dry run, dispatching: gh workflow run", WORKFLOW_FILE, "--ref", branch, *[f"-f {name}={value!r}" for name, value in fields.items()])
        return EXIT_PASSED
    try:
        dispatch(branch, fields)
        run = locate_run(branch, token, head_sha)
    except Refused as refusal:
        print(f"Refused: {refusal}", file=sys.stderr)
        return EXIT_REFUSED
    except RuntimeError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_USAGE
    if run is None:
        print(f"The workflow was dispatched, but no run with the token {token} showed up within 3 minutes "
              f"(gh run list --workflow {WORKFLOW_FILE} --event workflow_dispatch --branch {branch}).", file=sys.stderr)
        return EXIT_NOT_FOUND
    run_id = run["databaseId"]
    print(f"Run {run_id} started: {run.get('url')}   (continue later with: scripts/ci-remote-test.py --attach {run_id})", flush=True)
    if arguments.no_wait:
        return EXIT_PASSED
    view = wait_for_run(run_id, arguments.timeout)
    if view is None:
        print(f"Timed out after {arguments.timeout} minutes; the run is still going: scripts/ci-remote-test.py --attach {run_id}")
        return EXIT_TIMEOUT
    print_result(run_id, view, out_dir)
    return exit_code_for(view, view.get("jobs", []))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
