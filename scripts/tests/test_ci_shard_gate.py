"""Tests of the second look of the gate "Tests (ui)" at the UI shard jobs (scripts/ci-shard-gate.py).

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import importlib.util
import io
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "ci-shard-gate.py"
spec = importlib.util.spec_from_file_location("ci_shard_gate", SCRIPT)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


def job(number, conclusion="success", status=None, total=4):
    """A shard job as the jobs API lists it; a job without a conclusion is in progress unless a status is given."""
    if status is None:
        status = "completed" if conclusion else "in_progress"
    return {"name": f"UI shard ({number}/{total})", "status": status, "conclusion": conclusion}


def all_green(total=4):
    return [job(number, total=total) for number in range(1, total + 1)]


class FakeListing:
    """Returns the prepared listings one after the other (the last one repeats) and counts the calls."""

    def __init__(self, *listings):
        self.listings = list(listings)
        self.calls = 0

    def __call__(self, repository, run_id, prefix):
        listing = self.listings[min(self.calls, len(self.listings) - 1)]
        self.calls += 1
        if isinstance(listing, Exception):
            raise listing
        return listing


class Runner:
    """Runs gate.check with a fake listing and a recorded pause."""

    def __init__(self, *listings, expected=4, attempts=6, delay=10, allow_listing_error=False):
        self.listing = FakeListing(*listings)
        self.pauses = []
        self.out = io.StringIO()
        self.code = gate.check("owner/repo", "1", expected, attempts=attempts, delay=delay, list_jobs=self.listing,
                               sleep=self.pauses.append, out=self.out, allow_listing_error=allow_listing_error)

    @property
    def text(self):
        return self.out.getvalue()


class EvaluateTests(unittest.TestCase):
    def test_allSuccess_hasNothingToReport(self):
        self.assertEqual(gate.evaluate(all_green(), 4), ([], [], None))

    def test_nullConclusion_isPendingNotFailed(self):
        failed, pending, count_error = gate.evaluate([job(1), job(2, None), job(3), job(4)], 4)
        self.assertEqual(failed, [])
        self.assertEqual([item["name"] for item in pending], ["UI shard (2/4)"])
        self.assertIsNone(count_error)

    def test_missingConclusionOfACompletedJobAndAnEmptyConclusion_arePending(self):
        _, pending, _ = gate.evaluate([job(1, None, status="completed"), job(2, "")], 2)
        self.assertEqual(len(pending), 2)

    def test_jobThatIsNotCompleted_isPendingEvenWithAConclusion(self):
        _, pending, _ = gate.evaluate([job(1, "success", status="in_progress")], 1)
        self.assertEqual(len(pending), 1)

    def test_everyConclusionOtherThanSuccess_isFinal(self):
        for conclusion in ["failure", "cancelled", "skipped", "timed_out", "neutral", "action_required"]:
            with self.subTest(conclusion=conclusion):
                failed, pending, _ = gate.evaluate([job(1, conclusion)], 1)
                self.assertEqual(len(failed), 1)
                self.assertEqual(pending, [])

    def test_wrongNumberOfJobs_isACountError(self):
        self.assertIn("Expected 4 UI shard jobs in this run, found 3", gate.evaluate(all_green()[:3], 4)[2])
        self.assertIn("found 5", gate.evaluate(all_green() + [job(5)], 4)[2])
        self.assertIsNotNone(gate.evaluate([], 0)[2])

    def test_fiveJobsMustMatchEveryIndexAndDenominatorOnce(self):
        complete = all_green(5)
        self.assertEqual(Runner(complete[::-1], expected=5).code, 0)
        for replacement in [job(4, total=5), job(6, total=5), job(5, total=4), job("05", total=5)]:
            with self.subTest(replacement=replacement):
                runner = Runner(complete[:4] + [replacement], expected=5)
                self.assertEqual(runner.code, 1)
                self.assertIn("Missing required UI shard jobs: UI shard (5/5)", runner.text)
                self.assertEqual(runner.pauses, [])

    def test_fifthJobMustFinishSuccessfully(self):
        for conclusion in ["failure", "skipped", "cancelled", "timed_out", None]:
            with self.subTest(conclusion=conclusion):
                runner = Runner(all_green(5)[:4] + [job(5, conclusion, total=5)], expected=5)
                self.assertEqual(runner.code, 1)
                self.assertIn("::error::UI shard (5/5)", runner.text)


class CheckTests(unittest.TestCase):
    def test_allSuccess_passesWithOneListingAndNoPause(self):
        runner = Runner(all_green())
        self.assertEqual(runner.code, 0)
        self.assertEqual(runner.listing.calls, 1)
        self.assertEqual(runner.pauses, [])
        self.assertNotIn("::error::", runner.text)
        self.assertIn("UI shard (4/4)\tcompleted\tsuccess", runner.text)

    def test_nullThatTurnsIntoSuccessOnRetry_passes(self):
        # The observed race: the last shard has no conclusion in the first listing and is a success in the second.
        runner = Runner([job(1), job(2), job(3), job(4, None)], all_green())
        self.assertEqual(runner.code, 0)
        self.assertEqual(runner.listing.calls, 2)
        self.assertEqual(runner.pauses, [10])
        self.assertNotIn("::error::", runner.text)
        self.assertIn("no conclusion yet for UI shard (4/4)", runner.text)

    def test_nullThatStaysNull_failsAfterTheAttemptsAndNamesTheJob(self):
        runner = Runner([job(1), job(2), job(3), job(4, None)], attempts=6, delay=10)
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.listing.calls, 6)
        self.assertEqual(runner.pauses, [10] * 5)
        self.assertIn("::error::UI shard (4/4) has no conclusion after 6 listing(s) over 50 s", runner.text)
        self.assertIn("still pending", runner.text)
        self.assertIn("::error::1 UI shard job(s) did not succeed", runner.text)

    def test_failure_failsAtOnceWithoutWaiting(self):
        runner = Runner([job(1), job(2, "failure"), job(3), job(4)])
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.listing.calls, 1)
        self.assertEqual(runner.pauses, [])
        self.assertIn("::error::UI shard (2/4) did not succeed, conclusion: failure", runner.text)

    def test_cancelled_failsAtOnceWithoutWaiting(self):
        runner = Runner([job(1), job(2), job(3, "cancelled"), job(4)])
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.pauses, [])
        self.assertIn("conclusion: cancelled", runner.text)

    def test_failureNextToAPendingJob_failsAtOnceAndReportsBoth(self):
        runner = Runner([job(1, "failure"), job(2), job(3, None), job(4)])
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.listing.calls, 1)
        self.assertEqual(runner.pauses, [])
        self.assertIn("UI shard (1/4) did not succeed, conclusion: failure", runner.text)
        self.assertIn("UI shard (3/4) has no conclusion", runner.text)
        self.assertIn("::error::2 UI shard job(s) did not succeed", runner.text)

    def test_wrongShardCount_failsAtOnceWithoutWaiting(self):
        runner = Runner(all_green()[:3])
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.listing.calls, 1)
        self.assertEqual(runner.pauses, [])
        self.assertIn("::error::Expected 4 UI shard jobs in this run, found 3", runner.text)

    def test_noShardJobsAtAll_isACountError(self):
        runner = Runner([])
        self.assertEqual(runner.code, 1)
        self.assertIn("found 0", runner.text)

    def test_listingErrorRetriesAndRequiresPositiveEvidence(self):
        error = gate.ListingError("HTTP 502")
        self.assertEqual(Runner(error, all_green(5), expected=5).code, 0)
        runner = Runner(error, expected=5)
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.pauses, [10] * 5)
        self.assertIn("::error::The shard jobs could not be listed", runner.text)

    def test_nonPrListingFallback_warnsAndReliesOnTheMatrixResult(self):
        runner = Runner(gate.ListingError("HTTP 502"), allow_listing_error=True)
        self.assertEqual(runner.code, 0)
        self.assertEqual(runner.listing.calls, 1)
        self.assertIn("::warning::The shard jobs could not be listed (HTTP 502)", runner.text)

    def test_oneAttempt_doesNotWait(self):
        runner = Runner([job(1, None)], expected=1, attempts=1)
        self.assertEqual(runner.code, 1)
        self.assertEqual(runner.pauses, [])

    def test_attemptsBelowOne_stillListOnce(self):
        runner = Runner(all_green(), attempts=0)
        self.assertEqual(runner.code, 0)
        self.assertEqual(runner.listing.calls, 1)

    def test_theWaitStaysInsideTheJobTimeout(self):
        # The job gate-ui has timeout-minutes: 5; the defaults must leave most of it for the listings themselves.
        self.assertLessEqual((gate.DEFAULT_ATTEMPTS - 1) * gate.DEFAULT_DELAY_SECONDS, 60)


class CommandLineTests(unittest.TestCase):
    def test_missingArguments_exitWithTwo(self):
        result = subprocess.run([sys.executable, "-I", str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
