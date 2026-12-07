#!/usr/bin/python3
"""Second look of the required check "Tests (ui)" (job gate-ui of .github/workflows/tests.yml) at the UI shard jobs.

The result of a matrix job as a whole is not documented in detail, so the gate also lists the "UI shard (n/N)" jobs of its own
run through the jobs API and wants every one of them to be a success. The jobs API is eventually consistent: right after the
matrix has finished it can still report `conclusion: null` for a shard that has just finished (nightly run 47511504141 of
2026-12-05: every shard succeeded, `needs.ui.result` was `success`, yet the listing showed `UI shard (4/4)` with a null
conclusion and the gate failed). A null conclusion is therefore not a verdict: the gate waits and lists the jobs again.

  ci-shard-gate.py --repository OWNER/NAME --run-id ID --expected N [--attempts 6] [--delay 10] [--prefix "UI shard ("]

Rules (evaluate):
  conclusion `success`                       fine
  any other conclusion (failure, cancelled,  fails at once, without waiting: the verdict is final
  skipped, timed_out, ...)
  no conclusion yet or status not completed  pending: list again after --delay seconds, at most --attempts listings in total;
                                             still pending after the last listing: fails, naming the job
  number of shard jobs differs from N        fails at once (the shards of a matrix are all created when the run starts, so a
                                             missing or additional job is no consistency delay)

Exit code: 0 all shard jobs succeeded, or the jobs could not be listed (a warning; the gate then relies on the result of the
matrix job, as before); 1 at least one shard job did not succeed, or the number of shard jobs is wrong; 2 invalid usage.
The listing goes to stdout, annotations (`::error::`, `::warning::`) in the format of GitHub Actions workflow commands.

The listing and the pause are injectable (run, list_jobs, sleep), so scripts/tests/test_ci_shard_gate.py runs without network.
"""
import argparse
import json
import subprocess
import sys
import time

DEFAULT_ATTEMPTS = 6
DEFAULT_DELAY_SECONDS = 10
DEFAULT_PREFIX = "UI shard ("


class ListingError(Exception):
    """The jobs of the run could not be listed (network, token, API error)."""


def list_jobs(repository, run_id, prefix):
    """Returns the jobs of the run whose name starts with prefix as a list of dicts with name, status and conclusion."""
    # --jq prints one compact JSON object per job, also across pages (--paginate); null stays null. The prefix goes into the
    # filter text (a JSON string is a valid jq string literal), because `gh api -f` would turn the request into a POST.
    jq = (f".jobs[] | select(.name | startswith({json.dumps(prefix)})) "
          "| {name: .name, status: .status, conclusion: .conclusion}")
    command = ["gh", "api", "--paginate", f"repos/{repository}/actions/runs/{run_id}/jobs?per_page=100", "--jq", jq]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        raise ListingError((result.stderr or result.stdout).strip() or f"gh api exited with {result.returncode}")
    jobs = []
    for line in result.stdout.splitlines():
        if line.strip():
            try:
                jobs.append(json.loads(line))
            except json.JSONDecodeError as error:
                raise ListingError(f"unreadable line in the job listing: {line!r} ({error})") from error
    return jobs


def describe(job):
    return f"{job.get('name')}\t{job.get('status') or 'unknown'}\t{job.get('conclusion') or 'null'}"


def is_pending(job):
    return job.get("status") != "completed" or not job.get("conclusion")


def evaluate(jobs, expected):
    """Classifies a listing. Returns (failed, pending, count_error):
    failed       jobs with a final conclusion other than success
    pending      jobs without a conclusion yet (or not completed)
    count_error  a message when the number of jobs differs from expected, otherwise None"""
    failed = [job for job in jobs if not is_pending(job) and job["conclusion"] != "success"]
    pending = [job for job in jobs if is_pending(job)]
    count_error = None
    if len(jobs) != expected:
        count_error = f"Expected {expected} UI shard jobs in this run, found {len(jobs)}"
    return failed, pending, count_error


def check(repository, run_id, expected, attempts=DEFAULT_ATTEMPTS, delay=DEFAULT_DELAY_SECONDS, prefix=DEFAULT_PREFIX,
          list_jobs=list_jobs, sleep=time.sleep, out=None):
    """Lists the shard jobs until none is pending (at most attempts listings) and returns the exit code (0 or 1)."""
    out = out if out is not None else sys.stdout
    attempts = max(1, attempts)
    for attempt in range(1, attempts + 1):
        try:
            jobs = list_jobs(repository, run_id, prefix)
        except ListingError as error:
            print(f"::warning::The shard jobs could not be listed ({error}); the gate relies on the result of the matrix job.",
                  file=out)
            return 0
        for job in jobs:
            print(describe(job), file=out)
        failed, pending, count_error = evaluate(jobs, expected)

        # A final verdict (failure, cancellation, wrong number of jobs) fails at once: waiting cannot change it.
        if failed or count_error or not pending or attempt == attempts:
            if count_error:
                print(f"::error::{count_error}", file=out)
            for job in failed:
                print(f"::error::{job['name']} did not succeed, conclusion: {job['conclusion']}", file=out)
            for job in pending:
                print(f"::error::{job['name']} has no conclusion after {attempt} listing(s) over {(attempt - 1) * delay} s "
                      f"(status: {job.get('status') or 'unknown'}): the conclusion was still pending", file=out)
            if failed or pending:
                print(f"::error::{len(failed) + len(pending)} UI shard job(s) did not succeed", file=out)
            return 1 if (count_error or failed or pending) else 0

        names = ", ".join(job["name"] for job in pending)
        print(f"Listing {attempt} of {attempts}: no conclusion yet for {names}; listing again in {delay} s.", file=out)
        sleep(delay)
    return 1  # unreachable: the last attempt returns above


def main(argv):
    parser = argparse.ArgumentParser(description="Checks that every UI shard job of a workflow run succeeded.")
    parser.add_argument("--repository", required=True, help="OWNER/NAME of the repository")
    parser.add_argument("--run-id", required=True, help="id of the workflow run")
    parser.add_argument("--expected", required=True, type=int, help="number of UI shard jobs the run must have")
    parser.add_argument("--attempts", type=int, default=DEFAULT_ATTEMPTS, help="listings in total while a conclusion is pending")
    parser.add_argument("--delay", type=int, default=DEFAULT_DELAY_SECONDS, help="seconds between two listings")
    parser.add_argument("--prefix", default=DEFAULT_PREFIX, help="name prefix of the shard jobs")
    try:
        args = parser.parse_args(argv)
    except SystemExit as error:
        return 2 if error.code else 0
    return check(args.repository, args.run_id, args.expected, args.attempts, args.delay, args.prefix)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
