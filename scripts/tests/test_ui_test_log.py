"""Tests of the reader for UI test logs (scripts/ui-test-log.py).

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "ui-test-log.py"
spec = importlib.util.spec_from_file_location("ui_test_log", SCRIPT)
ui_test_log = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ui_test_log)

# The shape of the log of a run in which the test runner was lost (pull request run 47226769500, shard 1, 2026-12-04): the test
# AccessibilityAuditUITests.testAuditDefaultSizeListsAndSearch has a "started" line and no result line, xcodebuild restarts the run
# ("Restarting after unexpected exit, crash, or test timeout"), the summary of the restarted run reads "0 failures", and only the block
# "Failing tests:" at the end names the test (xcresult: "Lost connection to testmanagerd").
RUNNER_LOST_LOG = """\
Test Suite 'AccessibilityAuditUITests' started at 2026-12-04 00:41:07.456.
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeCoreTabs]' started.
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeCoreTabs]' passed (194.114 seconds).
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeListsAndSearch]' started.
Accessibility audit timed out (attempt 1 of 3), running it again
Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.

Test Suite 'Selected tests' started at 2026-12-04 00:49:30.954.
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditProjectProgress]' started.
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditProjectProgress]' passed (247.749 seconds).
Test Suite 'TagwerkUITests.xctest' passed at 2026-12-04 01:16:10.696.
\t Executed 33 tests, with 0 failures (0 unexpected) in 1599.667 (1599.729) seconds

Test session results, code coverage, and logs:
\t/Users/runner/work/_temp/tagwerk-test-results/app-UI-tests.xcresult

Failing tests:
\tAccessibilityAuditUITests.testAuditDefaultSizeListsAndSearch()

** TEST EXECUTE FAILED **
"""

RETRY_PASSED_LOG = """\
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeListsAndSearch]' started.
Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeListsAndSearch]' passed (120.0 seconds).
\t Executed 1 test, with 0 failures (0 unexpected) in 120.0 (120.1) seconds
"""


def run_reader(mode, *logs):
    with tempfile.TemporaryDirectory() as folder:
        paths = []
        for index, content in enumerate(logs):
            path = Path(folder) / f"log{index}.log"
            path.write_text(content)
            paths.append(str(path))
        result = subprocess.run([sys.executable, "-I", str(SCRIPT), mode, *paths], capture_output=True, text=True, check=True)
    return result.stdout.split()


class FailedTests(unittest.TestCase):
    def test_testLostWithTheRunner_isReadFromTheFailingTestsBlock(self):
        self.assertEqual(run_reader("failed", RUNNER_LOST_LOG), ["AccessibilityAuditUITests/testAuditDefaultSizeListsAndSearch"])

    def test_testLostWithTheRunner_isFoundWithoutTheBlockToo(self):
        log = RUNNER_LOST_LOG.split("Failing tests:")[0]
        self.assertEqual(run_reader("failed", log), ["AccessibilityAuditUITests/testAuditDefaultSizeListsAndSearch"])

    def test_testThatStartedAndEndsTheLog_isFailed(self):
        log = ("Test Case '-[TagwerkUITests.AUITests testA]' started.\nTest Case '-[TagwerkUITests.AUITests testA]' passed (1.0 seconds).\n"
               "Test Case '-[TagwerkUITests.BUITests testB]' started.\n")
        self.assertEqual(run_reader("failed", log), ["BUITests/testB"])

    def test_testThatStartedAndIsFollowedByAnotherStart_isFailed(self):
        log = ("Test Case '-[TagwerkUITests.AUITests testA]' started.\n"
               "Test Case '-[TagwerkUITests.BUITests testB]' started.\n"
               "Test Case '-[TagwerkUITests.BUITests testB]' passed (1.0 seconds).\n")
        self.assertEqual(run_reader("failed", log), ["AUITests/testA"])

    def test_failedAndPassedLines_stillWork(self):
        log = ("Test Case '-[TagwerkUITests.AUITests testA]' started.\nTest Case '-[TagwerkUITests.AUITests testA]' failed (1.0 seconds).\n"
               "Test Case '-[TagwerkUITests.AUITests testB]' started.\nTest Case '-[TagwerkUITests.AUITests testB]' passed (1.0 seconds).\n")
        self.assertEqual(run_reader("failed", log), ["AUITests/testA"])

    def test_newerLineFormat_isRead(self):
        log = ("Test case 'AUITests.testA()' started on 'iPhone'\nTest case 'AUITests.testA()' failed on 'iPhone' (1.0 seconds)\n"
               "\nFailing tests:\n\tAUITests.testC()\n\tBUITests.testD()\n\n** TEST EXECUTE FAILED **\n")
        self.assertEqual(run_reader("failed", log), ["AUITests/testA", "AUITests/testC", "BUITests/testD"])

    def test_skippedTest_isNotFailed(self):
        log = ("Test Case '-[TagwerkUITests.AUITests testA]' started.\nTest Case '-[TagwerkUITests.AUITests testA]' skipped (0.1 seconds).\n"
               "Test Case '-[TagwerkUITests.AUITests testB]' started.\nTest Case '-[TagwerkUITests.AUITests testB]' passed (1.0 seconds).\n")
        self.assertEqual(run_reader("failed", log), [])

    def test_cleanRun_reportsNothing(self):
        log = ("Test Case '-[TagwerkUITests.AUITests testA]' started.\nTest Case '-[TagwerkUITests.AUITests testA]' passed (1.0 seconds).\n"
               "\t Executed 1 test, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n")
        self.assertEqual(run_reader("failed", log), [])


class RetriedTests(unittest.TestCase):
    def test_lostTestThatPassesInTheRetry_isReportedAsRetried(self):
        self.assertEqual(run_reader("retried", RUNNER_LOST_LOG, RETRY_PASSED_LOG), ["AccessibilityAuditUITests/testAuditDefaultSizeListsAndSearch"])

    def test_lostTestThatFailsAgain_isNotReportedAsRetried(self):
        retry = "Test Case '-[TagwerkUITests.AccessibilityAuditUITests testAuditDefaultSizeListsAndSearch]' failed (1.0 seconds).\n"
        self.assertEqual(run_reader("retried", RUNNER_LOST_LOG, retry), [])

    def test_failureSummaryWithoutAnyName_isUnparsed(self):
        self.assertEqual(run_reader("retried", "\t Executed 3 tests, with 1 failure (1 unexpected) in 1.0 (1.0) seconds\n"), ["UNPARSED"])


if __name__ == "__main__":
    unittest.main()
