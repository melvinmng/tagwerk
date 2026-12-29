#!/usr/bin/python3
"""Sends a UI test run to GitHub Actions (or, while the macOS runners are full and this Mac has room, runs it here), waits for it and
prints a compact result.

The workflow .github/workflows/tests.yml has a manual trigger (workflow_dispatch) with inputs for a selection of UI tests and for
repetitions of it. This script checks that the branch is pushed and dispatches the workflow once. It verifies the commit using the run
URL returned by GitHub or a unique token in the run title. It then waits and prints the result of every job, the report of a repetition
series and the failed tests.

Usage:
  scripts/ci-remote-test.py [options] Class[/testMethod] ...     run a selection of UI tests (several entries are fine)
  scripts/ci-remote-test.py [options] --full                     run the full UI test set across four shards
  scripts/ci-remote-test.py --attach RUN_ID                      wait for a run that was started before, then print the result

Options:
  --repeat N           repeat the selection N times, spread over up to 4 macOS jobs, no retry (default 1)
  --collect            audit collect mode for the repetitions: the audits do not fail, the report lists the findings
  --collect-all        like --collect and also the findings that the allowlist accepts (for allowlist maintenance)
  --screenshots        save demo screens of layout audits as layout-screens-* artifacts on GitHub (two days)
  --fast yes|no|auto   run the fast job (package and app unit tests) as well; auto: no for a selection, yes for --full
  --no-wait            dispatch, print the run id and the URL, do not wait (continue with --attach RUN_ID)
  --timeout MINUTES    longest wait for the run to finish (default 300 with --full, otherwise 150)
  --out DIR            folder for the downloaded report (default: a new folder below the temporary folder)
  --dry-run            check everything and print the dispatch command, start nothing
  --allow-dirty        do not warn about uncommitted changes (they are not part of a run in any case)
  --branch NAME        branch to run (default: the current branch)
  --where auto|github|local   where the run goes (default auto, or the value of the environment variable TAGWERK_CI_WHERE):
                       github  as before: dispatch the workflow and wait for it
                       local   run it on this Mac (the load gate applies; a closed gate is a refusal with the reasons, exit 3)
                       auto    GitHub, unless its five macOS jobs are taken (running + queued + the jobs of this run > 5) and this Mac
                               has room; then the run goes to this Mac, and back to GitHub if the Mac stops having room (see below)
  --explain            print where the run would go and every measured value next to its threshold; start nothing
  --ignore-load        with --where local (or auto): start although the gate before the start is closed; the monitor during the run stays on

Local fallback (scripts/ci_local_fallback.py, README "Lange Läufe auf GitHub"): a worktree at exactly the pushed commit is created below
~/Library/Developer/Tagwerk/local-ci/<token>, app/test-all.sh runs there (selection, repetitions, --fast yes and --collect as on GitHub,
at a lower priority, never waiting for another UI stage), and the worktree and its DerivedData are removed at the end in every case;
the logs stay in ~/Library/Developer/Tagwerk/local-ci-logs/<token>. The gate before the start: memory pressure normal, load average
below 1.5 x CPUs, AC power, 25 GB free, no other UI stage on the Mac, no other local fallback run. During the run, every 15 s: when the
memory pressure is warn or critical, or swap grew by more than 1.5 GB since the start, for 60 s in a row, the run is stopped (only the
processes of this run), cleaned up and the same selection is dispatched to GitHub. --full, --no-wait and runs whose estimate exceeds the
local budget (30 min) never run locally. All thresholds are environment variables (TAGWERK_CI_*, see Settings in ci_local_fallback.py).

What a run tests: the pushed head of the branch (not the working tree); before dispatching, the script refuses a branch that is not
pushed or is not at the same commit as its remote branch, because a run of another commit would answer another question. The same
check of the inputs runs here (scripts/ci-dispatch-plan.py) that the workflow runs: a selection that does not exist or repetitions
that do not fit the time budget of a job are refused in seconds.

Calls of `gh` that only read (the list of runs, the poll of the run, the logs) are tried again after a pause when GitHub answers with a
server error (5xx) or the connection breaks or times out: up to five more tries (2, 5, 12, 20, 30 s), and a wait that gets no answer at
all goes on polling for up to ten minutes. Errors of the client (not found, no access, rate limit) are reported at once. The dispatch is
never repeated, because a try whose answer was lost could start a second run.

Exit codes: 0 all jobs passed, 1 a job failed (tests failed), 2 usage error, 3 refused before dispatch (branch state or inputs),
4 the wait timed out (the run keeps going: --attach RUN_ID), 5 the dispatch worked but the run was not found, 6 the run was cancelled.
A local run uses the same codes (0 passed, 1 failed, 3 refused, 6 stopped by a signal); a run that moved to GitHub ends with the code of
the GitHub run.
"""
import argparse
import datetime
import importlib.util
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


def load_sibling(module_name, file_name):
    """Loads a script of this folder by its path (the folder is not a package, and the hyphen in ci-dispatch-plan.py forbids `import`)."""
    spec = importlib.util.spec_from_file_location(module_name, SCRIPT_DIR / file_name)
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    spec.loader.exec_module(module)
    return module


local = load_sibling("ci_local_fallback", "ci_local_fallback.py")
WORKFLOW_FILE = "tests.yml"
RUN_LOOKUP_MINUTES = 10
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


def check_run_commit(run, head_sha):
    """A branch can move between checking its remote commit and dispatching the workflow."""
    if run.get("headSha") != head_sha:
        raise Refused(f"The run {run.get('databaseId')} was started for commit {run.get('headSha')}, not for {head_sha}: "
                      "the branch moved after the check. Start it again.")
    return run


def find_run(runs, token, head_sha):
    """The run among `gh run list --json databaseId,displayTitle,headSha,...` that carries the token in its title and was started for
    the commit that was checked. The token alone is unique; the commit is a second check that a branch that moved is noticed."""
    marker = f"[{token}]"
    matches = [run for run in runs if marker in (run.get("displayTitle") or "")]
    if not matches:
        return None
    run = next((candidate for candidate in matches if candidate.get("headSha") == head_sha), matches[0])
    return check_run_commit(run, head_sha)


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


# A failure of `gh` that is worth another try: an error of the server (5xx), a connection that broke or did not come up, a timeout.
# Everything with an HTTP status of the client (401, 403, 404, 422, 429 ...) is a hard error that another try does not change.
HARD_HTTP_ERROR = re.compile(r"\bHTTP 4\d\d\b|\(4\d\d\)")
TRANSIENT_ERROR = re.compile(
    r"\bHTTP 5\d\d\b|\(5\d\d\)|bad gateway|service unavailable|gateway time-?out|internal server error|"
    r"connection reset|connection refused|connection timed out|broken pipe|unexpected eof|\beof\b|i/o timeout|timed out|"
    r"tls handshake timeout|temporary failure in name resolution|no such host|server misbehaving|network is unreachable|"
    r"error connecting to|stream error", re.IGNORECASE)
# The pauses before the second, third ... attempt of a `gh` call that reads (about a minute in all); a call that fails five times in a
# row raises its error.
RETRY_DELAYS = (2.0, 5.0, 12.0, 20.0, 30.0)
# How long `wait_for_run` keeps polling when every call fails with a transient error (GitHub down for a while), before it gives up and
# says how to continue with --attach.
OUTAGE_LIMIT_SECONDS = 600.0


class TransientError(RuntimeError):
    """A `gh` call failed with an error that another try could have cured, and the tries are used up."""


def is_transient_failure(text):
    """Whether the error text of a failed `gh` call names a transient failure of GitHub or the connection (not an answer of GitHub that a
    second try repeats: not found, no access, a refused request)."""
    return not HARD_HTTP_ERROR.search(text) and bool(TRANSIENT_ERROR.search(text))


# --- side effects --------------------------------------------------------------------------------------------------------------------

def run_command(arguments, check=True, input_text=None):
    result = subprocess.run(arguments, capture_output=True, text=True, input=input_text)
    if check and result.returncode != 0:
        raise RuntimeError(f"{' '.join(arguments)} failed ({result.returncode}): {(result.stderr or result.stdout).strip()}")
    return result


def run_gh(arguments, check=True, input_text=None):
    """Runs `gh` for a call that only reads and can be repeated; a transient failure is tried again after the pauses of RETRY_DELAYS
    (raises TransientError when they are used up), a hard error (not found, no access) is reported at once. Never use it for a call that
    changes something (the dispatch): a try that arrived although its answer was lost would do it twice."""
    delays = RETRY_DELAYS
    for attempt in range(len(delays) + 1):
        result = run_command(["gh", *arguments], check=False, input_text=input_text)
        if result.returncode == 0:
            return result
        text = (result.stderr or result.stdout).strip()
        transient = is_transient_failure(text)
        if not transient or attempt == len(delays):
            if not check:
                return result
            message = f"gh {' '.join(arguments)} failed ({result.returncode}): {text}"
            raise TransientError(message) if transient else RuntimeError(message)
        print(f"Note: gh {arguments[0]} failed with a transient error ({text.splitlines()[0] if text else result.returncode}); "
              f"trying again in {delays[attempt]:g} s (attempt {attempt + 2} of {len(delays) + 1}).", file=sys.stderr, flush=True)
        time.sleep(delays[attempt])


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
    result = run_command(command)
    # Recent gh versions return the URL before GitHub fills in the run title or expands the jobs.
    match = re.fullmatch(r"https://[^/\s]+/[^/\s]+/[^/\s]+/actions/runs/([1-9][0-9]*)/?", result.stdout.strip())
    return int(match[1]) if match else None


def poll_seconds():
    return float(os.environ.get("CI_REMOTE_TEST_POLL_SECONDS", "30"))


def locate_run(branch, token, head_sha, deadline_seconds=RUN_LOOKUP_MINUTES * 60, *, dispatched_id=None):
    """Check the dispatch receipt first. The token can take several minutes to appear on a queued run."""
    if dispatched_id is not None:
        result = run_gh(["run", "view", str(dispatched_id), "--json", "databaseId,headSha,url"], check=False)
        if result.returncode == 0:
            run = json.loads(result.stdout)
            if run.get("databaseId") == dispatched_id and run.get("headSha"):
                return check_run_commit(run, head_sha)
        else:
            message = (result.stderr or result.stdout).strip()
            if not re.search(r"\bHTTP 404\b|\(404\)", message):
                raise RuntimeError(f"Could not verify run {dispatched_id}: {message}. "
                                   f"Continue with scripts/ci-remote-test.py --attach {dispatched_id}")
        print(f"Run {dispatched_id} is not visible yet. Waiting for the run token and commit.", flush=True)

    deadline = time.monotonic() + deadline_seconds
    poll = poll_seconds()
    interval = min(5.0, poll)
    while True:
        listing = run_gh(["run", "list", "--workflow", WORKFLOW_FILE, "--event", "workflow_dispatch", "--branch", branch,
                          "--limit", "50", "--json", "databaseId,displayTitle,headSha,status,conclusion,url,createdAt"]).stdout
        run = find_run(json.loads(listing or "[]"), token, head_sha)
        if run:
            return run
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        time.sleep(min(interval, remaining))
        interval = min(interval * 2, poll)


def view_run(run_id):
    return json.loads(run_gh(["run", "view", str(run_id), "--json", "status,conclusion,jobs,url,displayTitle,headSha"]).stdout)


def wait_for_run(run_id, timeout_minutes):
    """Polls until the run is completed; returns the final view, or None on timeout. Prints a line whenever the job states change.
    A poll that fails with a transient error (after the tries of `run_gh`) does not end the wait: it is repeated at the next poll, for up
    to OUTAGE_LIMIT_SECONDS of failures in a row."""
    deadline = time.monotonic() + timeout_minutes * 60
    last_line, last_print = "", 0.0
    failing_since = None
    while True:
        try:
            view = view_run(run_id)
            failing_since = None
        except TransientError as failure:
            failing_since = failing_since or time.monotonic()
            if time.monotonic() - failing_since > OUTAGE_LIMIT_SECONDS:
                raise
            print(f"[{datetime.datetime.now().strftime('%H:%M:%S')}] GitHub does not answer ({failure}); the wait goes on.",
                  file=sys.stderr, flush=True)
            if time.monotonic() > deadline:
                return None
            time.sleep(poll_seconds())
            continue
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
    result = run_gh(["run", "download", str(run_id), "-n", "ui-report", "-D", str(out_dir)], check=False)
    report = Path(out_dir) / "ui-report.txt"
    return report.read_text() if result.returncode == 0 and report.is_file() else None


ANSI_SEQUENCE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")


def job_log(job_id):
    """The log of a job as plain text ('' when it cannot be read). The log has terminal escape sequences, which `gh api` refuses to print
    unless it is told to (--allow-escape-sequences, gh 2.104); an older gh without the flag prints them as they are."""
    endpoint = f"repos/{{owner}}/{{repo}}/actions/jobs/{job_id}/logs"
    result = run_gh(["api", "--allow-escape-sequences", endpoint], check=False)
    if result.returncode != 0:
        result = run_gh(["api", endpoint], check=False)
    return ANSI_SEQUENCE.sub("", result.stdout) if result.returncode == 0 else ""


def artifact_names(run_id):
    result = run_gh(["api", f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/artifacts", "--jq", ".artifacts[].name"], check=False)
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


# --- local fallback (the logic is in scripts/ci_local_fallback.py) ---------------------------------------------------------------------

def tagwerk_home():
    return Path(os.environ.get("TAGWERK_CI_HOME") or os.path.expanduser("~/Library/Developer/Tagwerk"))


def lock_dir():
    return Path(os.environ.get("TAGWERK_LOCK_DIR") or tagwerk_home() / "locks")


def gh_text(arguments):
    return run_command(["gh", *arguments]).stdout


def read_gate_snapshot(override):
    """The measurement the start gate is judged on (the synthetic one while TAGWERK_CI_TEST_GATE is set)."""
    if override is not None:
        return override.snapshot()
    return local.read_snapshot(lock_dir=lock_dir())


def estimate_per_repetition(selection):
    """Seconds of one repetition of the selection by the same estimate that the workflow plan uses (scripts/ci-dispatch-plan.py)."""
    plan_module = load_sibling("ci_dispatch_plan", "ci-dispatch-plan.py")
    shards = plan_module.load_shards_module()
    classes = shards.read_classes(plan_module.ROOT / "app" / "TagwerkUITests")
    durations = shards.read_durations(plan_module.ROOT / "app" / "TagwerkUITests" / "ui-test-durations.txt")
    return plan_module.seconds_per_repetition(plan_module.parse_selection(selection, classes), classes, durations)


def needed_macos_jobs(plan):
    """The macOS jobs a run of this plan occupies: the UI jobs, the fast job and the script tests."""
    return int(plan.get("ui_shard_total", "1")) + (plan.get("run_fast") == "true") + (plan.get("run_scripts") == "true")


def make_local_runner(settings, override):
    return local.LocalRunner(settings, git=lambda *arguments: git(*arguments), home=tagwerk_home(), lock_dir=lock_dir(),
                             snapshot_reader=lambda: read_gate_snapshot(override), test_gate=override)


def failed_tests_of_logs(folder):
    """Failed tests named in the xcodebuild logs of a stage folder (the script log local-run.log has the progress, not these lines)."""
    names = []
    for log in sorted(Path(folder).glob("*.log")):
        if log.name == "local-run.log":
            continue
        for name in failed_tests_from_log(log.read_text(errors="replace")):
            if name not in names:
                names.append(name)
    return names


def print_local_result(result):
    print()
    print(f"Local run on this Mac: {result.status}   logs: {result.log_dir}")
    for name, code, folder in result.stages:
        print(f"  stage {name}: exit code {code}   ({folder})")
        report = Path(folder) / "ui-repetition-report.txt"
        if report.is_file():
            print("\nREPORT OF THE REPETITIONS (local, ui-repetition-report.txt):")
            print(report.read_text().rstrip())
        failed = failed_tests_of_logs(folder)
        if code != 0 and failed:
            print(f"\nFAILED TESTS in the local stage {name} (from the xcodebuild logs):")
            print("\n".join(f"  - {item}" for item in failed))
        retried = Path(folder) / "retried-ui-tests.md"
        if retried.is_file() and "  none" not in retried.read_text():
            print(f"\nRETRIED UI TESTS in the local stage {name} (failed once, passed the second time):")
            print(retried.read_text().rstrip())
    samples = Path(result.log_dir) / "gate-samples.txt"
    if samples.is_file():
        print(f"Gate samples of the run (every 15 s): {samples}")


def build_parser():
    parser = argparse.ArgumentParser(description="Runs UI tests on GitHub Actions or, while that is full and this Mac has room, here.", add_help=True)
    parser.add_argument("tests", nargs="*", help="Class or Class/testMethod entries")
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--collect", action="store_true")
    parser.add_argument("--collect-all", action="store_true")
    parser.add_argument("--screenshots", action="store_true")
    parser.add_argument("--fast", choices=["yes", "no", "auto"], default="auto")
    parser.add_argument("--no-wait", action="store_true")
    parser.add_argument("--timeout", type=int, help="Minutes to wait (default 300 with --full, otherwise 150)")
    parser.add_argument("--out")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--allow-dirty", action="store_true")
    parser.add_argument("--branch")
    parser.add_argument("--attach", metavar="RUN_ID")
    parser.add_argument("--where", choices=["auto", "github", "local"], default=os.environ.get("TAGWERK_CI_WHERE") or "auto")
    parser.add_argument("--explain", action="store_true")
    parser.add_argument("--ignore-load", action="store_true")
    return parser


def wait_and_print(run_id, timeout_minutes, out_dir):
    """Waits for the run and prints its result; returns the exit code. A GitHub that stays unreachable ends the wait like a timeout (the
    run keeps going), not like a failed test."""
    try:
        view = wait_for_run(run_id, timeout_minutes)
    except TransientError as failure:
        print(f"Error: {failure}\nThe run is not affected: scripts/ci-remote-test.py --attach {run_id}", file=sys.stderr)
        return EXIT_TIMEOUT
    except RuntimeError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_NOT_FOUND if "HTTP 404" in str(failure) else EXIT_USAGE
    if view is None:
        print(f"Timed out after {timeout_minutes} minutes; the run is still going: scripts/ci-remote-test.py --attach {run_id}")
        return EXIT_TIMEOUT
    print_result(run_id, view, out_dir)
    return exit_code_for(view, view.get("jobs", []))


def run_on_github(arguments, branch, head_sha, plan, selection, collect, out_dir):
    """The GitHub path: dispatch, find the run, wait, print the result. Returns the exit code."""
    token = new_token()
    fields = dispatch_arguments(selection, arguments.repeat, arguments.fast, collect, token)
    if arguments.screenshots:
        fields["screenshots"] = "true"
    print(f"Branch {branch} at {head_sha[:10]}: {plan.get('reason', '')}", flush=True)
    if arguments.dry_run:
        print("Dry run, dispatching: gh workflow run", WORKFLOW_FILE, "--ref", branch, *[f"-f {name}={value!r}" for name, value in fields.items()])
        return EXIT_PASSED
    try:
        dispatched_id = dispatch(branch, fields)
        run = locate_run(branch, token, head_sha, dispatched_id=dispatched_id)
    except Refused as refusal:
        print(f"Refused: {refusal}", file=sys.stderr)
        return EXIT_REFUSED
    except RuntimeError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_USAGE
    if run is None:
        print(f"The workflow was dispatched, but no run with the token {token} showed up within {RUN_LOOKUP_MINUTES} minutes "
              f"(gh run list --workflow {WORKFLOW_FILE} --event workflow_dispatch --branch {branch}).", file=sys.stderr)
        if dispatched_id is not None:
            print(f"Continue with scripts/ci-remote-test.py --attach {dispatched_id}", file=sys.stderr)
        return EXIT_NOT_FOUND
    run_id = run["databaseId"]
    print(f"Run {run_id} started: {run.get('url')}   (continue later with: scripts/ci-remote-test.py --attach {run_id})", flush=True)
    if arguments.no_wait:
        return EXIT_PASSED
    return wait_and_print(run_id, arguments.timeout, out_dir)


def decide_where(arguments, selection, plan, settings, override, branch_note=None):
    """Measures what the decision needs and returns (decision, explanation lines). `plan` is None for an --explain without tests."""
    full = arguments.full
    needed = needed_macos_jobs(plan) if plan else 1
    run_fast = bool(plan) and plan.get("run_fast") == "true"
    estimate = None
    if selection and not full:
        estimate = local.estimate_seconds(estimate_per_repetition(selection), arguments.repeat, run_fast, settings)
    blockers = local.local_blockers(full, arguments.no_wait, estimate, settings)
    snapshot = read_gate_snapshot(override)
    gate_reasons = local.evaluate_start_gate(snapshot, settings)
    github, github_error = None, None
    if arguments.where == "auto" or arguments.explain:
        try:
            github = local.fetch_github_load(gh_text)
        except local.GithubUnavailable as failure:
            github_error = str(failure)
    decision = local.decide(arguments.where, github, needed, blockers, gate_reasons, arguments.ignore_load, settings.job_limit)
    lines = local.explain_lines(github, needed, snapshot, gate_reasons, settings, estimate, blockers, decision, github_error)
    if arguments.where == "auto" and github is None and decision.target == "github" and github_error:
        decision.reasons.append(github_error)
    if branch_note:
        lines.insert(0, branch_note)
    return decision, lines


def main(argv):
    arguments = build_parser().parse_args(argv)
    if arguments.timeout is None:
        # A complete UI shard can use up to 250 minutes after waiting for a runner.
        arguments.timeout = 300 if arguments.full else 150
    out_dir = Path(arguments.out) if arguments.out else Path(tempfile.mkdtemp(prefix="tagwerk-ci-"))

    if arguments.attach:
        return wait_and_print(arguments.attach, arguments.timeout, out_dir)

    if arguments.where not in ("auto", "github", "local"):
        print(f"TAGWERK_CI_WHERE={arguments.where!r} is not valid (auto, github or local).", file=sys.stderr)
        return EXIT_USAGE
    if arguments.screenshots:
        if arguments.where == "local":
            print("--screenshots requires GitHub Actions.", file=sys.stderr)
            return EXIT_USAGE
        arguments.where = "github"
    selection = normalize_selection(arguments.tests)
    explain_only = arguments.explain and not selection and not arguments.full
    if bool(selection) == arguments.full and not explain_only:
        print("Give the UI tests to run (Class or Class/testMethod ...) or --full for the whole set, not both and not neither.", file=sys.stderr)
        return EXIT_USAGE
    if arguments.repeat < 1:
        print("--repeat needs a positive number.", file=sys.stderr)
        return EXIT_USAGE
    if arguments.where == "local" and arguments.no_wait:
        print("--where local runs here and waits for the result: it cannot be combined with --no-wait.", file=sys.stderr)
        return EXIT_USAGE
    collect = "collect-all" if arguments.collect_all else "collect" if arguments.collect else "none"
    try:
        settings = local.Settings.from_env(os.environ)
        override = local.GateOverride(os.environ["TAGWERK_CI_TEST_GATE"]) if os.environ.get("TAGWERK_CI_TEST_GATE") else None
    except local.SettingsError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_USAGE

    branch_note, head_sha, plan = None, None, None
    try:
        branch = arguments.branch or git("rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
        try:
            head_sha = check_branch(branch, arguments.allow_dirty)
        except Refused as refusal:
            if not arguments.explain:
                raise
            branch_note = f"Note (a real run would be refused): {refusal}"
        if not explain_only:
            plan = check_plan(selection, arguments.repeat, arguments.fast, collect)
    except Refused as refusal:
        print(f"Refused: {refusal}", file=sys.stderr)
        return EXIT_REFUSED
    except RuntimeError as failure:
        print(f"Error: {failure}", file=sys.stderr)
        return EXIT_USAGE

    if arguments.where == "github" and not arguments.explain:
        return run_on_github(arguments, branch, head_sha, plan, selection, collect, out_dir)

    if override is not None:
        print("NOTE: TAGWERK_CI_TEST_GATE is set: the measurements of this Mac are replaced by test values.", file=sys.stderr)
    try:
        decision, lines = decide_where(arguments, selection, plan, settings, override, branch_note)
    except Refused as refusal:
        print(f"Refused: {refusal}", file=sys.stderr)
        return EXIT_REFUSED
    if arguments.explain:
        print("\n".join(lines))
        return EXIT_PASSED
    if decision.target == "refused":
        print(f"Refused: {' '.join(decision.reasons)}", file=sys.stderr)
        return EXIT_REFUSED
    print(f"Where: {decision.target.upper()} ({'; '.join(decision.reasons)})")
    if decision.target == "github":
        return run_on_github(arguments, branch, head_sha, plan, selection, collect, out_dir)

    if arguments.dry_run:
        print(f"Dry run: would run locally at {head_sha[:10]}: selection {selection!r} x {arguments.repeat}, fast {plan.get('run_fast')}, "
              f"collect {collect}, then move to GitHub if the Mac stops having room.")
        return EXIT_PASSED
    runner = make_local_runner(settings, override)
    local.prune_old_logs(tagwerk_home())
    local_plan = local.LocalPlan(selection=selection, repeat=arguments.repeat, run_fast=plan.get("run_fast") == "true", collect=collect,
                                 token=new_token(), sha=head_sha)
    print(f"Branch {branch} at {head_sha[:10]}: running here, token {local_plan.token}", flush=True)
    try:
        result = runner.run(local_plan)
    except KeyboardInterrupt:
        print("Interrupted: the local run was stopped and cleaned up.", file=sys.stderr)
        return EXIT_CANCELLED
    except RuntimeError as failure:
        print(f"The local run could not start: {failure}", file=sys.stderr)
        result = local.LocalResult("moved", f"the local run could not start ({failure})")
    if result.status == "moved":
        print(f"\nMOVED TO GITHUB: {result.reason}. Logs of the local attempt: {result.log_dir or '-'}", flush=True)
        return run_on_github(arguments, branch, head_sha, plan, selection, collect, out_dir)
    print_local_result(result)
    return EXIT_PASSED if result.status == "passed" else EXIT_FAILED


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
