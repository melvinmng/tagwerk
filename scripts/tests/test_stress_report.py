"""Tests of the report of a repetition run (scripts/stress-report.py).

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "stress-report.py"

PASSING = """\
Test Case '-[TagwerkUITests.StableUITests testStable]' started.
Test Case '-[TagwerkUITests.StableUITests testStable]' passed (10.0 seconds).
Test Case '-[TagwerkUITests.FlakyUITests testFlaky]' started.
Test Case '-[TagwerkUITests.FlakyUITests testFlaky]' passed (20.0 seconds).
"""
FAILING = """\
Test Case '-[TagwerkUITests.StableUITests testStable]' started.
Test Case '-[TagwerkUITests.StableUITests testStable]' passed (14.0 seconds).
Test Case '-[TagwerkUITests.FlakyUITests testFlaky]' started.
/Users/x/FlakyUITests.swift:12: error: -[TagwerkUITests.FlakyUITests testFlaky] : XCTAssertTrue failed - Accessibility audit timed out after 120 seconds
Test Case '-[TagwerkUITests.FlakyUITests testFlaky]' failed (30.0 seconds).
"""
LOST = """\
Test Case '-[TagwerkUITests.StableUITests testStable]' started.
Test Case '-[TagwerkUITests.StableUITests testStable]' passed (10.0 seconds).
Test Case '-[TagwerkUITests.FlakyUITests testFlaky]' started.
Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.
"""


class ReportTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.run_dir = Path(self.directory.name)

    def write(self, number, text, prefix="iteration"):
        suffix = "log" if prefix == "iteration" else "txt"
        (self.run_dir / f"{prefix}-{number}.{suffix}").write_text(text)

    def report(self, *options):
        return subprocess.run([sys.executable, "-I", str(SCRIPT), str(self.run_dir), *options], capture_output=True, text=True)

    def row(self, output, test):
        return next(line.split() for line in output.splitlines() if line.startswith(test))

    def test_countsRunsFailuresAndTheMeanPerTest(self):
        self.write(1, PASSING)
        self.write(2, FAILING)
        self.write(3, PASSING)
        result = self.report()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.row(result.stdout, "FlakyUITests/testFlaky")[1:4], ["3", "1", "0"])
        self.assertEqual(self.row(result.stdout, "StableUITests/testStable")[1:4], ["3", "0", "0"])
        self.assertIn("Iterations: 3\n", result.stdout)
        self.assertIn("Failed or aborted test runs in total: 1 of 6", result.stdout)
        self.assertIn('Audit timeout repetitions ("Accessibility audit timed out"): 1', result.stdout)

    def test_aTestWithoutResultCountsAsAborted(self):
        self.write(1, PASSING)
        self.write(2, LOST)
        result = self.report()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.row(result.stdout, "FlakyUITests/testFlaky")[1:4], ["2", "0", "1"])

    def test_everythingPassing_exitsWithZero(self):
        self.write(1, PASSING)
        self.write(2, PASSING)
        self.assertEqual(self.report().returncode, 0)

    def test_iterationsAreSortedNumerically(self):
        for number in (10, 2, 1):
            self.write(number, PASSING)
        self.assertIn("Iterations: 3", self.report().stdout)

    def test_expectedIterationsWithoutALog_areListedAndCountAsFailed(self):
        self.write(1, PASSING)
        self.write(4, PASSING)
        result = self.report("--expected", "4")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Iterations: 2 of 4 expected", result.stdout)
        self.assertIn("MISSING iterations", result.stdout)
        self.assertIn(": 2, 3", result.stdout)

    def test_expectedRangeStartsAtFirst(self):
        # The second job of a split series ran repetitions 3 and 4: iterations 1 and 2 belong to the other job.
        self.write(3, PASSING)
        self.write(4, PASSING)
        result = self.report("--first", "3", "--expected", "4")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("Iterations: 2 of 2 expected", result.stdout)

    def test_collectMode_listsFlakyAndStableFindingsAndStillFlagsMissingIterations(self):
        self.write(1, PASSING)
        self.write(2, PASSING)
        (self.run_dir / "collect-1.txt").write_text("Plan | Button | label=Foo frame=(1, 2)\nPlan | Other | label=Bar\n")
        (self.run_dir / "collect-2.txt").write_text("Plan | Button | label=Foo frame=(3, 4)\n")
        result = self.report("--collect")
        self.assertEqual(result.returncode, 0)
        self.assertIn("STABLE   2/2  Plan | Button | label=Foo", result.stdout)
        self.assertIn("FLAKY    1/2  Plan | Other | label=Bar", result.stdout)
        self.assertEqual(self.report("--collect", "--expected", "3").returncode, 1)


if __name__ == "__main__":
    unittest.main()
