"""Tests of the local fallback of scripts/ci-remote-test.py (scripts/ci_local_fallback.py).

Everything runs with fakes: the commands (sysctl, pmset, ps, xcrun, gh), the clock, the test script and git are replaced, so the tests need
no network, no xcodebuild and no simulator and touch only temporary folders.

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import importlib.util
import json
import os
import signal
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
spec = importlib.util.spec_from_file_location("ci_local_fallback", ROOT / "scripts" / "ci_local_fallback.py")
fallback = importlib.util.module_from_spec(spec)
sys.modules["ci_local_fallback"] = fallback
spec.loader.exec_module(fallback)

SETTINGS = fallback.Settings()
SHA = "c" * 40

SWAP_M = "vm.swapusage: total = 8192.00M  used = 6989.62M  free = 1202.38M  (encrypted)"
SWAP_G = "vm.swapusage: total = 12.00G  used = 2.50G  free = 9.50G  (encrypted)"
PMSET_AC_LAPTOP = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=22741091)\t100%; charged; 0:00 remaining present: true\n"
PMSET_BATTERY = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=22741091)\t81%; discharging; (no estimate) present: true\n"
PMSET_DESKTOP = "Now drawing from 'AC Power'\n"
PMSET_UPS = "Now drawing from 'UPS Power'\n -CyberPower (id=1)\t90%; discharging; 40:00 remaining present: true\n"


def good_snapshot(**changes):
    values = dict(pressure=1, swap_used_gb=7.0, load1=4.0, ncpu=10, power_source="AC Power", disk_free_gb=60.0, ui_lock_pid=None,
                  local_lock_busy=False)
    values.update(changes)
    return fallback.Snapshot(**values)


class ParserTests(unittest.TestCase):
    def test_pressureLevel(self):
        self.assertEqual(fallback.parse_pressure("1\n"), 1)
        self.assertEqual(fallback.parse_pressure("4"), 4)
        self.assertIsNone(fallback.parse_pressure(""))
        self.assertIsNone(fallback.parse_pressure(None))
        self.assertIsNone(fallback.parse_pressure("sysctl: unknown oid"))

    def test_swapUsedInMegabytesAndGigabytes(self):
        self.assertAlmostEqual(fallback.parse_swap_used_gb(SWAP_M), 6989.62 / 1024, places=3)
        self.assertAlmostEqual(fallback.parse_swap_used_gb(SWAP_G), 2.5)
        self.assertAlmostEqual(fallback.parse_swap_used_gb("used = 512.00K"), 512 / 1024 / 1024, places=6)
        self.assertIsNone(fallback.parse_swap_used_gb("vm.swapusage: nothing"))
        self.assertIsNone(fallback.parse_swap_used_gb(None))

    def test_loadAverageOfOneMinute(self):
        self.assertEqual(fallback.parse_load1("{ 11.89 9.18 7.53 }\n"), 11.89)
        self.assertEqual(fallback.parse_load1("{ 0.50 0.40 0.30 }"), 0.5)
        self.assertIsNone(fallback.parse_load1("garbage"))

    def test_powerSourceAlsoWithoutABattery(self):
        self.assertEqual(fallback.parse_power_source(PMSET_AC_LAPTOP), "AC Power")
        self.assertEqual(fallback.parse_power_source(PMSET_BATTERY), "Battery Power")
        self.assertEqual(fallback.parse_power_source(PMSET_DESKTOP), "AC Power")
        self.assertIs(fallback.on_ac_power("AC Power"), True)
        self.assertIs(fallback.on_ac_power("Battery Power"), False)
        self.assertIs(fallback.on_ac_power(fallback.parse_power_source(PMSET_UPS)), True)
        self.assertIsNone(fallback.on_ac_power(fallback.parse_power_source("")))

    def test_readSnapshotFromInjectedCommands(self):
        answers = {"kern.memorystatus_vm_pressure_level": "1\n", "vm.swapusage": SWAP_M, "vm.loadavg": "{ 3.00 2.00 1.00 }\n",
                   "hw.ncpu": "10\n", "pmset": PMSET_BATTERY}

        def runner(arguments):
            for key, value in answers.items():
                if key in arguments or key == arguments[0]:
                    return value
            return None

        with tempfile.TemporaryDirectory() as folder:
            snapshot = fallback.read_snapshot(runner, lock_dir=folder, disk_free=lambda path: 40 * 1024 ** 3)
        self.assertEqual((snapshot.pressure, snapshot.ncpu, snapshot.load1), (1, 10, 3.0))
        self.assertEqual(snapshot.power_source, "Battery Power")
        self.assertAlmostEqual(snapshot.disk_free_gb, 40.0)
        self.assertIsNone(snapshot.ui_lock_pid)
        self.assertFalse(snapshot.local_lock_busy)

    def test_aFailingCommandGivesNoneNotAnException(self):
        with tempfile.TemporaryDirectory() as folder:
            snapshot = fallback.read_snapshot(lambda arguments: None, lock_dir=folder, disk_free=lambda path: 1 << 40)
        self.assertEqual((snapshot.pressure, snapshot.swap_used_gb, snapshot.load1, snapshot.ncpu, snapshot.power_source),
                         (None, None, None, None, None))


class SettingsTests(unittest.TestCase):
    def test_defaults(self):
        settings = fallback.Settings.from_env({})
        self.assertEqual((settings.load_factor, settings.swap_growth_gb, settings.disk_free_gb), (1.5, 1.5, 25.0))
        self.assertEqual((settings.grace_seconds, settings.interval_seconds, settings.budget_minutes, settings.job_limit), (60.0, 15.0, 30.0, 5))
        self.assertEqual((settings.require_ac, settings.priority), (True, "utility"))

    def test_environmentOverridesAndErrors(self):
        settings = fallback.Settings.from_env({"TAGWERK_CI_LOAD_FACTOR": "2", "TAGWERK_CI_MACOS_JOB_LIMIT": "3", "TAGWERK_CI_REQUIRE_AC": "0",
                                               "TAGWERK_CI_PRIORITY": "nice", "TAGWERK_CI_GATE_INTERVAL_SECONDS": "0.5"})
        self.assertEqual((settings.load_factor, settings.job_limit, settings.require_ac, settings.priority, settings.interval_seconds),
                         (2.0, 3, False, "nice", 0.5))
        for name, value in (("TAGWERK_CI_LOAD_FACTOR", "many"), ("TAGWERK_CI_MACOS_JOB_LIMIT", "0"), ("TAGWERK_CI_REQUIRE_AC", "yes"),
                            ("TAGWERK_CI_PRIORITY", "turbo")):
            with self.assertRaises(fallback.SettingsError, msg=name):
                fallback.Settings.from_env({name: value})

    def test_priorityPrefixes(self):
        self.assertEqual(fallback.priority_prefix(fallback.Settings()), ["taskpolicy", "-c", "utility"])
        self.assertEqual(fallback.priority_prefix(fallback.Settings(priority="background")), ["taskpolicy", "-b"])
        self.assertEqual(fallback.priority_prefix(fallback.Settings(priority="none")), [])


class StartGateTests(unittest.TestCase):
    def test_aMacWithRoomIsOpen_evenWithSwapFullAndTheLoadAboveTheCpuCount(self):
        # The measured state of the owner's Mac while working: swap 7 GB used, load 11.9 on 10 CPUs, pressure normal.
        self.assertEqual(fallback.evaluate_start_gate(good_snapshot(swap_used_gb=7.05, load1=11.9), SETTINGS), [])

    def test_loadLimitIsOnePointFiveTimesTheCpus(self):
        self.assertEqual(fallback.evaluate_start_gate(good_snapshot(load1=14.9), SETTINGS), [])
        reasons = fallback.evaluate_start_gate(good_snapshot(load1=15.0), SETTINGS)
        self.assertEqual(len(reasons), 1)
        self.assertIn("load average", reasons[0])

    def test_everyOtherConditionClosesTheGateWithItsOwnReason(self):
        cases = [
            (dict(pressure=2), "memory pressure is warn"),
            (dict(pressure=4), "critical"),
            (dict(power_source="Battery Power"), "AC power"),
            (dict(disk_free_gb=10.0), "10 GB of disk space"),
            (dict(ui_lock_pid=4711), "another UI test stage runs on this Mac (process 4711)"),
            (dict(local_lock_busy=True), "another local fallback run"),
        ]
        for changes, text in cases:
            reasons = fallback.evaluate_start_gate(good_snapshot(**changes), SETTINGS)
            self.assertEqual(len(reasons), 1, changes)
            self.assertIn(text, reasons[0])

    def test_batteryIsAllowedWhenAcIsNotRequired(self):
        settings = fallback.Settings(require_ac=False)
        self.assertEqual(fallback.evaluate_start_gate(good_snapshot(power_source="Battery Power"), settings), [])

    def test_aValueThatCannotBeReadClosesTheGate(self):
        reasons = fallback.evaluate_start_gate(fallback.Snapshot(), SETTINGS)
        self.assertGreaterEqual(len(reasons), 4)
        self.assertTrue(all("could not be read" in reason for reason in reasons[:4]))


class RunGateTests(unittest.TestCase):
    def test_loadPowerAndDiskAreNotCheckedDuringARun(self):
        snapshot = good_snapshot(load1=40.0, power_source="Battery Power", disk_free_gb=1.0, ui_lock_pid=99, local_lock_busy=True)
        self.assertEqual(fallback.evaluate_run_gate(snapshot, 7.0, SETTINGS), [])

    def test_memoryPressureWarnOrCriticalCloses(self):
        self.assertEqual(fallback.evaluate_run_gate(good_snapshot(pressure=1), 7.0, SETTINGS), [])
        self.assertIn("warn", fallback.evaluate_run_gate(good_snapshot(pressure=2), 7.0, SETTINGS)[0])
        self.assertIn("critical", fallback.evaluate_run_gate(good_snapshot(pressure=4), 7.0, SETTINGS)[0])

    def test_swapGrowthOverTheBaselineCloses_notTheAbsoluteSize(self):
        self.assertEqual(fallback.evaluate_run_gate(good_snapshot(swap_used_gb=8.4), 7.0, SETTINGS), [])
        reasons = fallback.evaluate_run_gate(good_snapshot(swap_used_gb=8.6), 7.0, SETTINGS)
        self.assertEqual(len(reasons), 1)
        self.assertIn("grew by 1.6 GB", reasons[0])
        # Swap that shrinks is no reason.
        self.assertEqual(fallback.evaluate_run_gate(good_snapshot(swap_used_gb=3.0), 7.0, SETTINGS), [])

    def test_unreadableValuesAreNoReason(self):
        self.assertEqual(fallback.evaluate_run_gate(fallback.Snapshot(), 7.0, SETTINGS), [])
        self.assertEqual(fallback.evaluate_run_gate(good_snapshot(), None, SETTINGS), [])


class GateMonitorTests(unittest.TestCase):
    def test_abortsAfterTheGraceTimeOfContinuouslyClosedMeasurements(self):
        monitor = fallback.GateMonitor(60)
        verdicts = [monitor.observe(second, ["pressure"]) for second in (0, 15, 30, 45, 60)]
        self.assertEqual(verdicts, ["closed", "closed", "closed", "closed", "abort"])

    def test_anOpenMeasurementStartsTheWindowAgain(self):
        monitor = fallback.GateMonitor(60)
        self.assertEqual([monitor.observe(second, ["x"]) for second in (0, 15, 30, 45)], ["closed"] * 4)
        self.assertEqual(monitor.observe(60, []), "open")
        self.assertEqual(monitor.observe(75, ["x"]), "closed")
        self.assertEqual(monitor.observe(120, ["x"]), "closed")
        self.assertEqual(monitor.observe(135, ["x"]), "abort")

    def test_aGateThatIsNeverClosedNeverAborts(self):
        monitor = fallback.GateMonitor(60)
        self.assertEqual({monitor.observe(second, []) for second in range(0, 600, 15)}, {"open"})


class GateOverrideTests(unittest.TestCase):
    def test_openThenCloseOnAMarkerLine(self):
        override = fallback.GateOverride("open;close-on=ready after")
        self.assertEqual(override.snapshot().pressure, 1)
        self.assertEqual(fallback.evaluate_start_gate(override.snapshot(), SETTINGS), [])
        override.notice_output("    preparing the simulator\n")
        self.assertEqual(override.snapshot().pressure, 1)
        override.notice_output("    simulator ABC: ready after 31 s\n")
        self.assertEqual(override.snapshot().pressure, 4)
        self.assertEqual(override.snapshot().source, "test override")

    def test_invalidSpecificationsAreRefused(self):
        for text in ("", "closed", "open;nonsense"):
            with self.assertRaises(fallback.SettingsError):
                fallback.GateOverride(text)


class LockTests(unittest.TestCase):
    def test_aLockWithoutAnOwnerFileIsLiveOnlyBriefly(self):
        with tempfile.TemporaryDirectory() as folder:
            lock = Path(folder) / "ui-stage.lock"
            self.assertIsNone(fallback.lock_is_live(lock))
            lock.mkdir()
            self.assertEqual(fallback.lock_is_live(lock), 0)
            old = time.time() - 60
            os.utime(lock, (old, old))
            self.assertIsNone(fallback.lock_is_live(lock))

    def test_aLockOfARunningProcessIsLive_aDeadOneIsNot(self):
        with tempfile.TemporaryDirectory() as folder:
            lock = Path(folder) / "ui-stage.lock"
            lock.mkdir()
            (lock / "pid").write_text(str(os.getpid()))
            self.assertEqual(fallback.lock_is_live(lock), os.getpid())
            (lock / "lstart").write_text("Mon Jan  1 00:00:00 2001")
            self.assertEqual(fallback.lock_is_live(lock, lambda pid: "Mon Jan  1 00:00:00 2001"), os.getpid())
            # The pid exists but was reused by another process: the start time differs.
            self.assertIsNone(fallback.lock_is_live(lock, lambda pid: "Tue Feb  2 00:00:00 2002"))
            (lock / "pid").write_text("999999999")
            self.assertIsNone(fallback.lock_is_live(lock))

    def test_onlyOneLocalFallbackRunAtATime(self):
        with tempfile.TemporaryDirectory() as folder:
            first = fallback.try_local_lock(folder)
            self.assertIsNotNone(first)
            self.assertIsNone(fallback.try_local_lock(folder))
            self.assertTrue(fallback.local_lock_is_busy(folder))
            first.close()
            self.assertFalse(fallback.local_lock_is_busy(folder))


MAC = {"labels": ["xcode-27"]}
UBUNTU = {"labels": ["ubuntu-latest"]}


def job(name, status, labels):
    return {"name": name, "status": status, "labels": labels}


class GithubLoadTests(unittest.TestCase):
    def test_runningAndQueuedMacJobsAreCountedAndOtherRunnersAreNot(self):
        runs = [
            [job("Changes", "completed", UBUNTU["labels"]), job("UI shard (1/2)", "in_progress", MAC["labels"]),
             job("UI shard (2/2)", "queued", MAC["labels"]), job("UI report", "queued", UBUNTU["labels"])],
            [job("Changes", "completed", UBUNTU["labels"]), job("Fast tests", "queued", MAC["labels"]), job("Script tests", "completed", MAC["labels"])],
        ]
        load = fallback.summarize_runs(runs)
        self.assertEqual((load.running, load.queued, load.unexpanded_runs, load.runs, load.demand), (1, 2, 0, 2, 3))

    def test_aRunWhoseMatrixDoesNotExistYetCountsAsPendingDemand(self):
        runs = [[], [job("Changes", "queued", UBUNTU["labels"])], [job("Changes", "in_progress", UBUNTU["labels"])],
                [job("Changes", "completed", UBUNTU["labels"]), job("Tests (fast)", "in_progress", UBUNTU["labels"])]]
        load = fallback.summarize_runs(runs)
        # The last run finished deciding and needs no macOS job (documentation only): it adds nothing.
        self.assertEqual((load.unexpanded_runs, load.demand), (3, 3))

    def test_fetchWithAFakeGh(self):
        calls = []

        def gh(arguments):
            calls.append(arguments)
            url = arguments[1]
            if "status=queued" in url:
                return "11 12\n"
            if "status=in_progress" in url:
                return "13\n"
            if "/actions/runs?" in url:
                return ""
            run_id = url.split("/runs/")[1].split("/")[0]
            return json.dumps({"11": [job("UI shard (1/1)", "queued", MAC["labels"])], "12": [],
                               "13": [job("UI shard (1/1)", "in_progress", MAC["labels"]), job("Fast tests", "in_progress", MAC["labels"])]}[run_id])

        load = fallback.fetch_github_load(gh)
        self.assertEqual((load.running, load.queued, load.unexpanded_runs, load.runs), (2, 1, 1, 3))
        self.assertEqual(sorted({call[1].split("status=")[1].split("&")[0] for call in calls if "status=" in call[1]}),
                         sorted(fallback.OPEN_RUN_STATES))

    def test_everyFailureIsGithubUnavailable(self):
        def broken(arguments):
            raise RuntimeError("gh failed (1): HTTP 502")

        with self.assertRaises(fallback.GithubUnavailable):
            fallback.fetch_github_load(broken)
        with self.assertRaises(fallback.GithubUnavailable):
            fallback.fetch_github_load(lambda arguments: "1\n" if "/runs?" in arguments[1] and "queued" in arguments[1] else "not json" if "/jobs" in arguments[1] else "")


class DecisionTests(unittest.TestCase):
    def decide(self, where="auto", github=fallback.GithubLoad(running=5, queued=11, runs=16), needed=1, blockers=(), gate=(), ignore=False):
        return fallback.decide(where, github, needed, list(blockers), list(gate), ignore, 5)

    def test_githubIsUsedWhileItStartsTheRunAtOnce(self):
        decision = self.decide(github=fallback.GithubLoad(running=2, queued=0), needed=3)
        self.assertEqual(decision.target, "github")
        self.assertIn("starts it at once", decision.reasons[0])

    def test_theLimitIsInclusive(self):
        self.assertEqual(self.decide(github=fallback.GithubLoad(running=4), needed=1).target, "github")
        decision = self.decide(github=fallback.GithubLoad(running=4, queued=1), needed=1)
        self.assertEqual(decision.target, "local")
        self.assertIn("GitHub is full", decision.reasons[0])

    def test_pendingRunsCountAsDemand(self):
        self.assertEqual(self.decide(github=fallback.GithubLoad(running=3, unexpanded_runs=2), needed=1).target, "local")

    def test_fullGithubAndAMacWithRoomRunsLocally(self):
        decision = self.decide()
        self.assertEqual(decision.target, "local")
        self.assertIn("5 running + 11 queued + 1 needed > 5", decision.reasons[0])

    def test_fullGithubAndAClosedGateQueuesOnGithubWithTheReasons(self):
        decision = self.decide(gate=["memory pressure is warn (level 2)"])
        self.assertEqual(decision.target, "github")
        self.assertIn("memory pressure is warn", " ".join(decision.reasons))

    def test_aRunThatCannotRunLocallyGoesToGithub(self):
        decision = self.decide(blockers=["--full never runs locally"])
        self.assertEqual(decision.target, "github")
        self.assertIn("--full never runs locally", " ".join(decision.reasons))

    def test_aQueueThatCannotBeReadMeansGithub(self):
        decision = self.decide(github=None)
        self.assertEqual(decision.target, "github")
        self.assertIn("could not be read", decision.reasons[0])

    def test_whereGithubIsAlwaysGithub(self):
        self.assertEqual(self.decide(where="github").target, "github")
        self.assertEqual(self.decide(where="github", gate=[]).target, "github")

    def test_whereLocalIsRefusedWithTheReasonsWhenTheGateIsClosed(self):
        decision = self.decide(where="local", github=None, gate=["load average 20 is not below 15"])
        self.assertEqual(decision.target, "refused")
        self.assertIn("load average 20", decision.reasons[0])
        self.assertIn("--ignore-load", decision.reasons[0])

    def test_ignoreLoadStartsAnyway(self):
        decision = self.decide(where="local", github=None, gate=["load average 20 is not below 15"], ignore=True)
        self.assertEqual(decision.target, "local")
        self.assertIn("--ignore-load", decision.reasons[0])

    def test_whereLocalIsRefusedForAFullRunEvenWithIgnoreLoad(self):
        decision = self.decide(where="local", github=None, blockers=["--full never runs locally (about an hour per shard)"], ignore=True)
        self.assertEqual(decision.target, "refused")

    def test_whereLocalWithAnOpenGateRunsLocallyWithoutLookingAtGithub(self):
        self.assertEqual(self.decide(where="local", github=None).target, "local")


class EstimateTests(unittest.TestCase):
    def test_estimateAddsOverheadRepetitionsAndTheFastStage(self):
        self.assertAlmostEqual(fallback.estimate_seconds(60, 1, False, SETTINGS), 900 + 60 * 1.3)
        self.assertAlmostEqual(fallback.estimate_seconds(60, 10, True, SETTINGS), 900 + 600 * 1.3 + 1200)

    def test_blockers(self):
        self.assertEqual(fallback.local_blockers(False, False, 600, SETTINGS), [])
        self.assertIn("--full", fallback.local_blockers(True, False, None, SETTINGS)[0])
        self.assertIn("--no-wait", fallback.local_blockers(False, True, 600, SETTINGS)[0])
        blockers = fallback.local_blockers(False, False, 31 * 60, SETTINGS)
        self.assertEqual(len(blockers), 1)
        self.assertIn("does not fit the local budget of 30 min", blockers[0])
        self.assertEqual(fallback.local_blockers(False, False, 30 * 60, SETTINGS), [])


class ExplainTests(unittest.TestCase):
    def test_everyValueAppearsNextToItsThreshold(self):
        snapshot = good_snapshot(load1=23.9, swap_used_gb=6.89)
        reasons = fallback.evaluate_start_gate(snapshot, SETTINGS)
        decision = fallback.decide("auto", fallback.GithubLoad(running=5, queued=21, runs=10), 1, [], reasons, False, 5)
        text = "\n".join(fallback.explain_lines(fallback.GithubLoad(running=5, queued=21, runs=10), 1, snapshot, reasons, SETTINGS, 960.0, [], decision))
        for expected in ("5 running, 21 queued", "CLOSED load average 1 min 23.90 on 10 CPUs; start below 15.0", "swap used         6.89 GB",
                         "memory pressure   1 (normal)", "AC Power", "62 GB" if False else "60 GB", "Decision: GITHUB"):
            self.assertIn(expected, text)

    def test_anUnreadableQueueIsSaid(self):
        decision = fallback.Decision("github", ["x"])
        text = "\n".join(fallback.explain_lines(None, 1, good_snapshot(), [], SETTINGS, None, [], decision, "HTTP 502"))
        self.assertIn("queue not read (HTTP 502)", text)


# --- the local run with fakes ---------------------------------------------------------------------------------------------------------------

class FakeClock:
    def __init__(self):
        self.now = 1000.0

    def __call__(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


class FakeProcess:
    def __init__(self, stage):
        self.stage = stage
        self.pid = 4242

    def poll(self):
        return self.stage.exit_code if self.stage.finished else None


class FakeStage:
    """Stands in for ci_local_fallback.Stage: runs for `duration` fake seconds, then ends with `code`; a signal ends it at once."""
    instances = []

    def __init__(self, duration, code=0, lines=()):
        self.duration, self.exit_code, self.lines = duration, code, list(lines)
        self.finished = False
        self.elapsed = 0.0
        self.signals = []
        self.simulator_id = "11111111-2222-3333-4444-555555555555"
        self.simulator_ready = False
        self.process = FakeProcess(self)
        self.clock = None

    def __call__(self, name, argv, env, cwd, log_file, echo, on_line):
        self.name, self.argv, self.env, self.cwd, self.on_line = name, argv, env, cwd, on_line
        FakeStage.instances.append(self)
        return self

    def start(self):
        for line in self.lines:
            self.on_line(line)
            self.simulator_ready = self.simulator_ready or "ready after" in line

    def wait_for(self, seconds):
        if self.finished:
            return self.exit_code
        self.clock.sleep(seconds)
        self.elapsed += seconds
        if self.elapsed >= self.duration:
            self.finished = True
            return self.exit_code
        return None

    def signal_group(self, signum):
        self.signals.append(signum)
        if signum == signal.SIGTERM:
            self.finished = True
            self.exit_code = 143


class LocalRunnerTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.home = Path(self.directory.name) / "Tagwerk"
        self.clock = FakeClock()
        self.git_calls = []
        self.said = []
        self.commands = []
        self.pressure = 1
        self.swap = 7.0
        FakeStage.instances = []

    def git(self, *arguments):
        self.git_calls.append(arguments)
        if arguments[:2] == ("worktree", "add"):
            Path(arguments[3]).mkdir(parents=True, exist_ok=True)
            (Path(arguments[3]) / "marker").write_text("x")
        return ""

    def runner_command(self, arguments):
        self.commands.append(arguments)
        if arguments[:3] == ["xcrun", "simctl", "list"]:
            return json.dumps({"devices": {"iOS": [{"udid": "11111111-2222-3333-4444-555555555555", "name": "Tagwerk Tests Slot 2",
                                                    "state": "Booted"},
                                                   {"udid": "99999999-2222-3333-4444-555555555555", "name": "iPhone of the owner",
                                                    "state": "Booted"}]}})
        return ""

    def snapshot(self):
        return good_snapshot(pressure=self.pressure, swap_used_gb=self.swap)

    def runner(self, settings=None, test_gate=None):
        runner = fallback.LocalRunner(settings or fallback.Settings(), self.git, self.home, self.home / "locks", self.snapshot,
                                      environment={"PATH": "/usr/bin", "TAGWERK_UI_ONLY": "Other", "TAGWERK_TEST_SIMULATOR": "x",
                                                   "TAGWERK_LOCK_DIR": str(self.home / "locks")},
                                      say=self.said.append, clock=self.clock, sleep=self.clock.sleep, runner=self.runner_command,
                                      test_gate=test_gate)
        return runner

    def plan(self, **changes):
        values = dict(selection="NowMarkerUITests/testA", repeat=1, run_fast=False, collect="none", token="rt-20261207010101-abcdef", sha=SHA)
        values.update(changes)
        return fallback.LocalPlan(**values)

    def use(self, *stages):
        stages = list(stages)

        def spawn(*arguments):
            stage = stages.pop(0)
            stage.clock = self.clock
            return stage(*arguments)

        return spawn

    def test_aPassingRunUsesTheWorkflowInputsAndCleansUp(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=40))
        result = runner.run(self.plan())
        self.assertEqual(result.status, "passed")
        self.assertEqual([stage[0] for stage in result.stages], ["ui"])
        stage = FakeStage.instances[0]
        self.assertEqual(stage.argv[:3], ["taskpolicy", "-c", "utility"])
        self.assertTrue(stage.argv[3].endswith("/local-ci/rt-20261207010101-abcdef/src/app/test-all.sh"))
        env = stage.env
        # A selection run is a repetition run on GitHub as well, also with one repetition: it never retries.
        self.assertEqual((env["TAGWERK_UI_ONLY"], env["TAGWERK_UI_REPEAT"], env["TAGWERK_UI_REPEAT_OFFSET"]), ("NowMarkerUITests/testA", "1", "0"))
        self.assertNotIn("TAGWERK_UI_COLLECT", env)
        self.assertEqual((env["TAGWERK_UI_LOCK_WAIT_SECONDS"], env["TAGWERK_SLOT_WAIT_SECONDS"]), ("0", "0"))
        self.assertTrue(env["TAGWERK_TEST_DERIVED_DATA"].endswith("/local-ci/rt-20261207010101-abcdef/DerivedData"))
        self.assertTrue(env["TAGWERK_TEST_LOG_DIR"].endswith("/local-ci-logs/rt-20261207010101-abcdef/ui"))
        self.assertNotIn("TAGWERK_TEST_SIMULATOR", env)
        self.assertEqual(env["TAGWERK_RUN_BUDGET_SECONDS"], "3600")
        self.assertIn(("worktree", "add", "--detach", str(self.home / "local-ci" / "rt-20261207010101-abcdef" / "src"), SHA), self.git_calls)
        self.assertEqual(self.git_calls[-2][:2], ("worktree", "remove"))
        self.assertEqual(self.git_calls[-1], ("worktree", "prune"))
        self.assertFalse((self.home / "local-ci" / "rt-20261207010101-abcdef").exists(), "worktree and DerivedData are removed")
        self.assertTrue((self.home / "local-ci-logs" / "rt-20261207010101-abcdef" / "gate-samples.txt").is_file(), "logs stay")
        self.assertFalse(fallback.local_lock_is_busy(self.home / "locks"), "the local lock is released")

    def test_repetitionsCollectAndTheFastStage(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=10), FakeStage(duration=10))
        result = runner.run(self.plan(repeat=8, collect="collect-all", run_fast=True))
        self.assertEqual(result.status, "passed")
        fast, ui = FakeStage.instances
        self.assertEqual(fast.env["TAGWERK_SKIP_UI_TESTS"], "1")
        self.assertNotIn("TAGWERK_UI_ONLY", fast.env)
        self.assertEqual((ui.env["TAGWERK_UI_REPEAT"], ui.env["TAGWERK_UI_COLLECT"]), ("8", "collect-all"))
        self.assertNotEqual(fast.env["TAGWERK_TEST_LOG_DIR"], ui.env["TAGWERK_TEST_LOG_DIR"])
        self.assertEqual(fast.env["TAGWERK_TEST_DERIVED_DATA"], ui.env["TAGWERK_TEST_DERIVED_DATA"])

    def test_aFailedFastStageStopsBeforeTheUiStage(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=10, code=1), FakeStage(duration=10))
        result = runner.run(self.plan(run_fast=True))
        self.assertEqual(result.status, "failed")
        self.assertEqual([(name, code) for name, code, _ in result.stages], [("fast", 1)])
        self.assertEqual(len(FakeStage.instances), 1)

    def test_aFailingUiRunIsFailedNotMoved(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=10, code=1))
        self.assertEqual(runner.run(self.plan()).status, "failed")

    def test_exitCodeTwoMeansTheMacIsBusyAndTheRunMovesToGithub(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=1, code=2))
        result = runner.run(self.plan())
        self.assertEqual(result.status, "moved")
        self.assertIn("busy", result.reason)
        self.assertFalse((self.home / "local-ci" / "rt-20261207010101-abcdef").exists())

    def test_aGateThatStaysClosedForAMinuteStopsTheRunAndMovesIt(self):
        runner = self.runner()
        slow = FakeStage(duration=3600)
        runner.spawn = self.use(slow)
        self.pressure = 2
        result = runner.run(self.plan())
        self.assertEqual(result.status, "moved")
        self.assertIn("memory pressure is warn", result.reason)
        self.assertIn("60 s", result.reason)
        self.assertEqual(slow.signals, [signal.SIGTERM], "TERM to the process group only, nothing was killed")
        self.assertTrue(any("LOCAL RUN STOPPED" in line for line in self.said))
        self.assertFalse((self.home / "local-ci" / "rt-20261207010101-abcdef").exists())
        # 15 s interval, 60 s window: the run is stopped at the fifth measurement (0, 15, 30, 45, 60).
        samples = (self.home / "local-ci-logs" / "rt-20261207010101-abcdef" / "gate-samples.txt").read_text().splitlines()
        self.assertEqual([line.split("\t")[5].split(" ")[0] for line in samples[1:]], ["closed", "closed", "closed", "closed", "abort"])
        # The simulator of the run was shut down, the one of the owner was not touched.
        self.assertIn(["xcrun", "simctl", "shutdown", "11111111-2222-3333-4444-555555555555"], self.commands)
        self.assertNotIn(["xcrun", "simctl", "shutdown", "99999999-2222-3333-4444-555555555555"], self.commands)

    def test_aShortDipOfThePressureDoesNotMoveTheRun(self):
        runner = self.runner()
        stage = FakeStage(duration=300)
        runner.spawn = self.use(stage)
        original = stage.wait_for
        ticks = {"count": 0}

        def wait_for(seconds):
            ticks["count"] += 1
            self.pressure = 2 if 3 <= ticks["count"] <= 5 else 1
            return original(seconds)

        stage.wait_for = wait_for
        self.assertEqual(runner.run(self.plan()).status, "passed")
        self.assertEqual(stage.signals, [])

    def test_swapGrowthOverTheBaselineMovesTheRunButNotTheAbsoluteSize(self):
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=100))
        self.swap = 7.0
        self.assertEqual(runner.run(self.plan()).status, "passed", "7 GB used from the start is fine")
        FakeStage.instances = []
        runner = self.runner()
        slow = FakeStage(duration=3600)
        runner.spawn = self.use(slow)
        readings = iter([7.0] + [9.0] * 100)
        runner.read = lambda: good_snapshot(swap_used_gb=next(readings))
        result = runner.run(self.plan(token="rt-20261207010102-abcdef"))
        self.assertEqual(result.status, "moved")
        self.assertIn("swap grew by 2.0 GB", result.reason)

    def test_aRunThatTakesMoreThanTwiceTheBudgetMovesToGithub(self):
        runner = self.runner(fallback.Settings(budget_minutes=1))
        runner.spawn = self.use(FakeStage(duration=3600))
        result = runner.run(self.plan())
        self.assertEqual(result.status, "moved")
        self.assertIn("twice its budget", result.reason)

    def test_theTestOverrideClosesTheGateAfterTheMarkerLine(self):
        override = fallback.GateOverride("open;close-on=ready after")
        runner = self.runner(test_gate=override)
        stage = FakeStage(duration=3600, lines=["    simulator ABC: ready after 31 s\n"])
        runner.spawn = self.use(stage)
        result = runner.run(self.plan())
        self.assertEqual(result.status, "moved")
        self.assertIn("critical", result.reason)

    def test_aSecondLocalRunIsNotStarted(self):
        held = fallback.try_local_lock(self.home / "locks")
        self.addCleanup(held.close)
        runner = self.runner()
        runner.spawn = self.use(FakeStage(duration=1))
        result = runner.run(self.plan())
        self.assertEqual(result.status, "moved")
        self.assertIn("another local fallback run", result.reason)
        self.assertEqual(self.git_calls, [])

    def test_aFailingWorktreeIsCleanedUpAndTheErrorPropagates(self):
        def broken(*arguments):
            if arguments[:2] == ("worktree", "add"):
                raise RuntimeError("git worktree add failed")
            return ""

        runner = self.runner()
        runner.git = broken
        with self.assertRaisesRegex(RuntimeError, "worktree add"):
            runner.run(self.plan())
        self.assertFalse(fallback.local_lock_is_busy(self.home / "locks"))


class ProcessTests(unittest.TestCase):
    PS = ("  100     1   0  31 /usr/bin/python3 -I /x/ui-watchdog.py -- xcodebuild -derivedDataPath /h/local-ci/rt-1/DerivedData\n"
          "  101   100  10  20 /usr/bin/clang -c /h/local-ci/rt-1/src/a.c\n"
          "  102     1   0  31 xcodebuild -derivedDataPath /h/local-ci/rt-2/DerivedData\n"
          "  103     1   0  31 /Applications/Xcode.app/xcodebuild -scheme Other\n"
          "garbage line\n")

    def test_tableIsParsed(self):
        table = fallback.process_table(lambda arguments: self.PS)
        self.assertEqual(len(table), 4)
        self.assertEqual(table[1][:4], (101, 100, 10, 20))

    def test_onlyProcessesWithTheUniqueFolderOfTheRunAreFound_notByName(self):
        table = fallback.process_table(lambda arguments: self.PS)
        found = fallback.processes_of_run(table, "/h/local-ci/rt-1", own_pid=100)
        self.assertEqual([row[0] for row in found], [101])
        found = fallback.processes_of_run(table, "/h/local-ci/rt-1", own_pid=0)
        self.assertEqual([row[0] for row in found], [100, 101])


class PruneTests(unittest.TestCase):
    def test_onlyOldLogFoldersAreRemoved(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "local-ci-logs"
            for name, age_days in (("old", 10), ("recent", 1)):
                (root / name).mkdir(parents=True)
                stamp = time.time() - age_days * 86400
                os.utime(root / name, (stamp, stamp))
            self.assertEqual(fallback.prune_old_logs(folder, days=7), ["old"])
            self.assertTrue((root / "recent").is_dir())
            self.assertEqual(fallback.prune_old_logs(Path(folder) / "nothing"), [])


if __name__ == "__main__":
    unittest.main()
