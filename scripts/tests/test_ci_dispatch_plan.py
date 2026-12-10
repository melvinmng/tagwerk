"""Tests of the plan of a manual CI run (scripts/ci-dispatch-plan.py).

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "ci-dispatch-plan.py"
spec = importlib.util.spec_from_file_location("ci_dispatch_plan", SCRIPT)
plan_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(plan_module)

# A small UI test target: one long class (3 tests), one short class (1 test), one class that inherits tests from a base class.
SOURCES = """\
final class LongUITests: XCTestCase {
    func testOne() {}
    func testTwo() {}
    func testThree() {}
}
final class ShortUITests: XCTestCase {
    func testOnly() {}
}
"""
DURATIONS = "LongUITests 900\nShortUITests 60\n"


class PlanTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        (Path(self.directory.name) / "SomeUITests.swift").write_text(SOURCES)
        (Path(self.directory.name) / "ui-test-durations.txt").write_text(DURATIONS)

    def plan(self, selection="", repeat="1", fast="auto", collect="none", max_jobs=4):
        return plan_module.plan(selection, repeat, fast, collect, max_jobs, self.directory.name,
                                str(Path(self.directory.name) / "ui-test-durations.txt"))

    def test_noInputs_isTheFullRunInShardsAsBefore(self):
        result = self.plan()
        self.assertEqual({key: result[key] for key in ("run_fast", "run_ui", "run_scripts", "ui_mode", "ui_selection", "ui_repeat",
                                                      "ui_collect", "ui_shards", "ui_shard_total")},
                         {"run_fast": "true", "run_ui": "true", "run_scripts": "true", "ui_mode": "shards", "ui_selection": "",
                          "ui_repeat": "1", "ui_collect": "none", "ui_shards": "[1,2,3,4]", "ui_shard_total": "4"})
        # The reason is the one scripts/ci-changes.py gives for a manual run, so the job summary of a run without inputs is unchanged.
        self.assertEqual(result["reason"], "Full run: every job runs.")

    def test_fastInputOfAFullRun(self):
        self.assertEqual(self.plan(fast="no")["run_fast"], "false")
        self.assertEqual(self.plan(fast="yes")["run_fast"], "true")

    def test_selection_runsOnlyTheUiJobs(self):
        result = self.plan(selection="ShortUITests")
        self.assertEqual((result["run_fast"], result["run_ui"], result["run_scripts"], result["ui_mode"]), ("false", "true", "false", "repeat"))
        self.assertEqual((result["ui_selection"], result["ui_repeat"], result["ui_shards"], result["ui_shard_total"]), ("ShortUITests", "1", "[1]", "1"))
        self.assertEqual(self.plan(selection="ShortUITests", fast="yes")["run_fast"], "true")

    def test_selectionIsNormalized(self):
        result = self.plan(selection=" LongUITests/testOne,\nShortUITests  LongUITests/testOne ")
        self.assertEqual(result["ui_selection"], "LongUITests/testOne ShortUITests")

    def test_aMethodOfAWholeSelectedClass_isRedundant(self):
        self.assertEqual(self.plan(selection="LongUITests/testOne LongUITests")["ui_selection"], "LongUITests")

    def test_repetitionsAreSpreadOverUpToFourJobs(self):
        self.assertEqual(self.plan(selection="ShortUITests", repeat="3")["ui_shards"], "[1,2,3]")
        self.assertEqual(self.plan(selection="ShortUITests", repeat="4")["ui_shards"], "[1,2,3,4]")
        self.assertEqual((self.plan(selection="ShortUITests", repeat="9")["ui_shards"], self.plan(selection="ShortUITests", repeat="9")["ui_repeat"]),
                         ("[1,2,3,4]", "9"))

    def test_unknownClassOrMethod_isRejectedWithTheKnownMethods(self):
        with self.assertRaisesRegex(plan_module.PlanError, "Unknown UI test class"):
            self.plan(selection="MissingUITests")
        with self.assertRaisesRegex(plan_module.PlanError, "Unknown test method .*testOne, testThree, testTwo"):
            self.plan(selection="LongUITests/testNope")
        with self.assertRaisesRegex(plan_module.PlanError, "Invalid selection entry"):
            self.plan(selection="LongUITests/../x")

    def test_repetitionsOrCollectWithoutSelection_areRejected(self):
        with self.assertRaisesRegex(plan_module.PlanError, "need a selection"):
            self.plan(repeat="3")
        with self.assertRaisesRegex(plan_module.PlanError, "collect mode needs a selection"):
            self.plan(collect="collect")

    def test_invalidValues_areRejected(self):
        for repeat in ("0", "-1", "x", "1.5", "401"):
            with self.subTest(repeat=repeat), self.assertRaisesRegex(plan_module.PlanError, "Invalid repeat"):
                self.plan(selection="ShortUITests", repeat=repeat)
        with self.assertRaisesRegex(plan_module.PlanError, "Invalid fast"):
            self.plan(selection="ShortUITests", fast="maybe")
        with self.assertRaisesRegex(plan_module.PlanError, "Invalid collect"):
            self.plan(selection="ShortUITests", collect="all")

    def test_repetitionsThatDoNotFitTheJobBudget_areRejectedWithTheMaximum(self):
        # One repetition of LongUITests is estimated at 900 s x 1.3 = 1170 s; (6600 - 900) // 1170 = 4 per job, 16 on 4 jobs.
        self.assertEqual(self.plan(selection="LongUITests", repeat="16")["ui_shard_total"], "4")
        with self.assertRaises(plan_module.PlanError) as error:
            self.plan(selection="LongUITests", repeat="17")
        self.assertIn("At most 16 repetition(s) fit on 4 job(s)", str(error.exception))

    def test_aSelectionThatNeverFitsOneJob_isRejected(self):
        path = Path(self.directory.name) / "huge-durations.txt"
        path.write_text("LongUITests 5000\nShortUITests 60\n")
        with self.assertRaisesRegex(plan_module.PlanError, "too long for one job"):
            plan_module.plan("LongUITests", "1", "auto", "none", 4, self.directory.name, str(path))

    def test_aMethodCountsAsItsShareOfTheClass(self):
        # 900 s over 3 tests: 300 s per method, so (6600 - 900) // (300 x 1.3) = 14 per job, 56 on 4 jobs.
        self.assertEqual(self.plan(selection="LongUITests/testOne", repeat="56")["ui_repeat"], "56")
        with self.assertRaises(plan_module.PlanError):
            self.plan(selection="LongUITests/testOne", repeat="57")

    def test_aClassWithoutWeight_countsAsTheMeanOfTheListedOnes(self):
        (Path(self.directory.name) / "ui-test-durations.txt").write_text("LongUITests 600\n")
        # ShortUITests has no entry: it weighs the mean (600 s), so 600 x 1.3 = 780 s per repetition, 7 per job, 28 on 4 jobs.
        self.assertEqual(self.plan(selection="ShortUITests", repeat="28")["ui_repeat"], "28")
        with self.assertRaises(plan_module.PlanError):
            self.plan(selection="ShortUITests", repeat="29")

    def test_collectMode_isPassedOn(self):
        result = self.plan(selection="ShortUITests", repeat="2", collect="collect-all")
        self.assertEqual(result["ui_collect"], "collect-all")
        self.assertIn("Audit mode: collect-all", result["reason"])


class SliceTests(unittest.TestCase):
    def test_everyRepetitionIsRunExactlyOnceAndNumberedGlobally(self):
        for total in range(1, 14):
            for jobs in range(1, 5):
                with self.subTest(total=total, jobs=jobs):
                    numbers = []
                    for job in range(1, jobs + 1):
                        first, count = plan_module.slice_of(total, jobs, job)
                        numbers.extend(range(first, first + count))
                    self.assertEqual(numbers, list(range(1, total + 1)))

    def test_theFirstJobsGetTheRemainder(self):
        self.assertEqual([plan_module.slice_of(10, 4, job) for job in range(1, 5)], [(1, 3), (4, 3), (7, 2), (9, 2)])


class CommandLineTests(unittest.TestCase):
    def run_script(self, *arguments):
        return subprocess.run([sys.executable, "-I", str(SCRIPT), *arguments], capture_output=True, text=True)

    def test_planOfTheRealSourcesWithoutInputs_printsOutputLines(self):
        result = self.run_script("plan")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = dict(line.split("=", 1) for line in result.stdout.splitlines())
        self.assertEqual((lines["ui_mode"], lines["ui_shards"], lines["run_scripts"]), ("shards", "[1,2,3,4]", "true"))

    def test_aRealClassFromTheRepository_isAccepted(self):
        result = self.run_script("plan", "--selection", "AssistantCardLargeTextUITests", "--repeat", "4")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ui_selection=AssistantCardLargeTextUITests", result.stdout)

    def test_invalidInput_exitsWithOneAndExplainsOnStderr(self):
        result = self.run_script("plan", "--selection", "NoSuchUITests")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Unknown UI test class", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_sliceCommand(self):
        self.assertEqual(self.run_script("slice", "10", "4", "2").stdout.strip(), "first=4 count=3")
        self.assertEqual(self.run_script("slice", "10", "4", "5").returncode, 2)


if __name__ == "__main__":
    unittest.main()
