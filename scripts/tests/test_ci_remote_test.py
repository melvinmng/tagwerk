"""Tests of the helper that sends UI test runs to GitHub Actions (scripts/ci-remote-test.py).

The pure logic is tested with fixtures of `gh` output; the branch check runs against a temporary repository with a bare remote; the whole
flow runs with a stub `gh` that answers from canned JSON. Nothing contacts GitHub.

Run: /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v
"""
import contextlib
import datetime
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "ci-remote-test.py"
spec = importlib.util.spec_from_file_location("ci_remote_test", SCRIPT)
remote = importlib.util.module_from_spec(spec)
spec.loader.exec_module(remote)

SHA = "a" * 40
OTHER_SHA = "b" * 40


class SelectionAndTokenTests(unittest.TestCase):
    def test_selectionIsSplitOnSpacesAndCommasWithoutDuplicates(self):
        self.assertEqual(remote.normalize_selection(["A, B", "A/testX", " B  "]), "A B A/testX")
        self.assertEqual(remote.normalize_selection([]), "")

    def test_tokenIsUniquePerCallAndSafeInARunName(self):
        now = datetime.datetime(2026, 12, 6, 9, 5, 7, tzinfo=datetime.timezone.utc)
        self.assertEqual(remote.new_token(now, "0a1b2c"), "rt-20261206090507-0a1b2c")
        self.assertNotEqual(remote.new_token(), remote.new_token())
        self.assertRegex(remote.new_token(), r"^rt-\d{14}-[0-9a-f]{6}$")

    def test_dispatchFieldsAreStrings(self):
        self.assertEqual(remote.dispatch_arguments("A B", 4, "no", "collect", "rt-1"),
                         {"selection": "A B", "repeat": "4", "fast": "no", "collect": "collect", "token": "rt-1"})


class FindRunTests(unittest.TestCase):
    RUNS = [
        {"databaseId": 3, "displayTitle": "Tests [rt-other] ShortUITests x4", "headSha": SHA},
        {"databaseId": 2, "displayTitle": "Tests [rt-mine] ShortUITests x4", "headSha": SHA},
        {"databaseId": 1, "displayTitle": "Nightly", "headSha": SHA},
    ]

    def test_theRunWithMyTokenIsFound_notTheLatestOne(self):
        self.assertEqual(remote.find_run(self.RUNS, "rt-mine", SHA)["databaseId"], 2)

    def test_noRunWithTheTokenYet_isNone(self):
        self.assertIsNone(remote.find_run(self.RUNS, "rt-new", SHA))
        self.assertIsNone(remote.find_run([], "rt-mine", SHA))

    def test_aTokenIsNotMatchedAsAPrefix(self):
        runs = [{"databaseId": 9, "displayTitle": "Tests [rt-mine-2] x", "headSha": SHA}]
        self.assertIsNone(remote.find_run(runs, "rt-mine", SHA))

    def test_aRunOfAnotherCommit_isRefused(self):
        with self.assertRaisesRegex(remote.Refused, "branch moved"):
            remote.find_run(self.RUNS, "rt-mine", OTHER_SHA)


class TransientFailureTests(unittest.TestCase):
    def test_serverErrorsAndBrokenConnectionsAreTransient(self):
        for text in ("HTTP 502: Bad Gateway (https://api.github.com/graphql)", "gh: Service Unavailable (HTTP 503)",
                     "HTTP 504: Gateway Timeout", "HTTP 500: Internal Server Error",
                     'Get "https://api.github.com/repos": read tcp 10.0.0.2:5555->140.82.121.6:443: read: connection reset by peer',
                     'Post "https://api.github.com/graphql": net/http: TLS handshake timeout', "error connecting to api.github.com",
                     'Get "https://api.github.com": dial tcp: lookup api.github.com: i/o timeout', "unexpected EOF"):
            self.assertTrue(remote.is_transient_failure(text), text)

    def test_answersOfTheClientAreHardErrors(self):
        for text in ("HTTP 404: Not Found (https://api.github.com/repos/o/r/actions/runs/1)", "gh: Not Found (HTTP 404)",
                     "HTTP 401: Bad credentials", "HTTP 403: API rate limit exceeded", "HTTP 422: Validation Failed",
                     "could not find any workflows named tests.yml", "unknown flag: --allow-escape-sequences", ""):
            self.assertFalse(remote.is_transient_failure(text), text)

    def test_aStatusOfTheClientWinsOverAWordOfAServerError(self):
        self.assertFalse(remote.is_transient_failure("HTTP 404: Not Found (Bad Gateway page)"))


def completed(returncode, stdout="", stderr=""):
    return subprocess.CompletedProcess(["gh"], returncode, stdout, stderr)


class RunGhTests(unittest.TestCase):
    def setUp(self):
        self.pauses = []
        for patcher in (mock.patch.object(remote.time, "sleep", side_effect=self.pauses.append),
                        mock.patch.object(remote, "RETRY_DELAYS", (1.0, 2.0, 4.0))):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.errors = io.StringIO()
        redirect = contextlib.redirect_stderr(self.errors)
        redirect.__enter__()
        self.addCleanup(redirect.__exit__, None, None, None)

    def test_aTransientFailureIsTriedAgainAfterGrowingPausesAndThenSucceeds(self):
        answers = [completed(1, stderr="HTTP 502: Bad Gateway"), completed(1, stderr="connection reset by peer"), completed(0, "{}")]
        with mock.patch.object(remote, "run_command", side_effect=answers) as run:
            self.assertEqual(remote.run_gh(["run", "view", "1"]).stdout, "{}")
        self.assertEqual(run.call_count, 3)
        self.assertEqual(self.pauses, [1.0, 2.0])
        self.assertIn("trying again in 1 s (attempt 2 of 4)", self.errors.getvalue())

    def test_aHardErrorIsReportedAtOnce(self):
        with mock.patch.object(remote, "run_command", return_value=completed(1, stderr="HTTP 404: Not Found")) as run:
            with self.assertRaisesRegex(RuntimeError, "HTTP 404") as raised:
                remote.run_gh(["run", "view", "1"])
        self.assertNotIsInstance(raised.exception, remote.TransientError)
        self.assertEqual(run.call_count, 1)
        self.assertEqual(self.pauses, [])

    def test_theTriesAreBounded_andTheLastErrorIsRaised(self):
        with mock.patch.object(remote, "run_command", return_value=completed(1, stderr="HTTP 503: Service Unavailable")) as run:
            with self.assertRaises(remote.TransientError):
                remote.run_gh(["run", "view", "1"])
        self.assertEqual(run.call_count, 4, "the first try and one for every pause")
        self.assertEqual(self.pauses, [1.0, 2.0, 4.0])

    def test_withoutCheckTheLastResultIsReturnedForTheCallerToJudge(self):
        with mock.patch.object(remote, "run_command", return_value=completed(1, stderr="HTTP 404: Not Found")):
            self.assertEqual(remote.run_gh(["run", "download", "1"], check=False).returncode, 1)
        with mock.patch.object(remote, "run_command", return_value=completed(1, stderr="HTTP 502: Bad Gateway")) as run:
            self.assertEqual(remote.run_gh(["run", "download", "1"], check=False).returncode, 1)
        self.assertEqual(run.call_count, 4)


class RemoteStateTests(unittest.TestCase):
    def test_messages(self):
        self.assertEqual(remote.remote_state_message(SHA, SHA, False, False), "")
        self.assertIn("not pushed to the remote", remote.remote_state_message(SHA, None, False, False))
        self.assertIn("commits that are not pushed", remote.remote_state_message(SHA, OTHER_SHA, True, False))
        self.assertIn("remote branch has commits that this checkout lacks", remote.remote_state_message(SHA, OTHER_SHA, False, True))
        self.assertIn("diverged", remote.remote_state_message(SHA, OTHER_SHA, False, False))


class ResultTests(unittest.TestCase):
    def jobs(self, *conclusions):
        return [{"name": f"job {index}", "conclusion": value, "status": "completed"} for index, value in enumerate(conclusions)]

    def test_exitCodes(self):
        self.assertEqual(remote.exit_code_for({"conclusion": "success"}, self.jobs("success", "skipped")), remote.EXIT_PASSED)
        self.assertEqual(remote.exit_code_for({"conclusion": "failure"}, self.jobs("success", "failure")), remote.EXIT_FAILED)
        self.assertEqual(remote.exit_code_for({"conclusion": "cancelled"}, self.jobs("success", "cancelled")), remote.EXIT_CANCELLED)
        # A failed job wins over a cancelled sibling.
        self.assertEqual(remote.exit_code_for({"conclusion": "failure"}, self.jobs("cancelled", "failure")), remote.EXIT_FAILED)
        self.assertEqual(remote.exit_code_for({"conclusion": "success"}, self.jobs("timed_out")), remote.EXIT_FAILED)

    def test_jobTableAndProgress(self):
        jobs = [{"name": "UI shard (1/2)", "conclusion": "success", "status": "completed", "startedAt": "2026-12-06T10:00:00Z",
                 "completedAt": "2026-12-06T10:42:05Z"},
                {"name": "UI shard (2/2)", "conclusion": None, "status": "in_progress"}]
        table = remote.job_table(jobs)
        self.assertIn("success      UI shard (1/2)", table)
        self.assertIn("42 min 05 s", table)
        self.assertIn("in_progress  UI shard (2/2)", table)
        self.assertEqual(remote.progress_summary(jobs), "1 in_progress, 1 success")
        skipped = remote.job_table([{"name": "Script tests", "conclusion": "skipped", "startedAt": "2026-12-06T10:00:00Z", "completedAt": "2026-12-06T09:58:01Z"},
                                    {"name": "github.event_name == 'push' && 'Build cache (fast)' || 'Fast tests'", "conclusion": "skipped"}])
        self.assertEqual(skipped, "  skipped:     Script tests, Fast tests")
        self.assertEqual(remote.progress_summary([]), "no jobs yet")

    def test_failedTestsAndRetriesAreReadFromAJobLog(self):
        log = "\n".join([
            "2026-12-06T10:00:01.1234567Z Test Case '-[TagwerkUITests.AuditUITests testAudit]' failed (30.0 seconds).",
            "2026-12-06T10:00:02.1234567Z Test Case 'AuditUITests.testAudit()' failed (1.0 seconds).",
            "2026-12-06T10:00:03.1234567Z Test Case '-[TagwerkUITests.NotesUITests testNote]' passed (3.0 seconds).",
            "2026-12-06T10:00:04.1234567Z Test Case '-[TagwerkUITests.NotesUITests testOther]' failed (3.0 seconds).",
            "2026-12-06T10:00:05.1234567Z RETRIED UI TESTS",
            "2026-12-06T10:00:05.1234567Z   - FlakyUITests/testFlaky",
            "2026-12-06T10:00:06.1234567Z ==> string catalogs",
        ])
        self.assertEqual(remote.failed_tests_from_log(log), ["AuditUITests/testAudit", "NotesUITests/testOther"])
        self.assertEqual(remote.retried_block_from_log(log), ["  - FlakyUITests/testFlaky"])
        self.assertEqual(remote.retried_block_from_log("nothing"), [])


class PlanCheckTests(unittest.TestCase):
    def test_theRealPlanAcceptsARealClassAndRefusesAnUnknownOne(self):
        plan = remote.check_plan("AssistantCardLargeTextUITests", 4, "auto", "none")
        self.assertEqual((plan["ui_mode"], plan["ui_repeat"]), ("repeat", "4"))
        with self.assertRaisesRegex(remote.Refused, "Unknown UI test class"):
            remote.check_plan("NoSuchUITests", 1, "auto", "none")
        with self.assertRaisesRegex(remote.Refused, "do not fit"):
            remote.check_plan("AccessibilityAuditUITests", 40, "auto", "none")


class GitFixture(unittest.TestCase):
    """A working repository with a bare remote called origin."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        base = Path(self.directory.name)
        self.remote_path, self.work = base / "remote.git", base / "work"
        self.git(base, "init", "--bare", "-b", "main", str(self.remote_path))
        self.git(base, "init", "-b", "feature", str(self.work))
        self.git(self.work, "config", "user.email", "test@example.com")
        self.git(self.work, "config", "user.name", "Test")
        self.git(self.work, "remote", "add", "origin", str(self.remote_path))
        self.commit("first")
        previous = os.getcwd()
        os.chdir(self.work)
        self.addCleanup(os.chdir, previous)

    def git(self, directory, *arguments):
        return subprocess.run(["git", *arguments], cwd=directory, capture_output=True, text=True, check=True).stdout.strip()

    def commit(self, name):
        (self.work / f"{name}.txt").write_text(name)
        self.git(self.work, "add", ".")
        self.git(self.work, "commit", "-m", name)


class BranchCheckTests(GitFixture):
    def test_aPushedBranchAtItsRemote_passesAndReturnsTheCommit(self):
        self.git(self.work, "push", "-u", "origin", "feature")
        self.assertEqual(remote.check_branch("feature", True), self.git(self.work, "rev-parse", "HEAD"))

    def test_aBranchThatIsNotPushed_isRefused(self):
        with self.assertRaisesRegex(remote.Refused, "not pushed"):
            remote.check_branch("feature", True)

    def test_unpushedCommits_areRefused(self):
        self.git(self.work, "push", "-u", "origin", "feature")
        self.commit("second")
        with self.assertRaisesRegex(remote.Refused, "not pushed"):
            remote.check_branch("feature", True)

    def test_aRemoteThatIsAhead_isRefused(self):
        self.git(self.work, "push", "-u", "origin", "feature")
        self.commit("second")
        self.git(self.work, "push", "origin", "feature")
        self.git(self.work, "reset", "--hard", "HEAD~1")
        with self.assertRaisesRegex(remote.Refused, "lacks"):
            remote.check_branch("feature", True)

    def test_divergedBranches_areRefused(self):
        self.git(self.work, "push", "-u", "origin", "feature")
        self.commit("second")
        self.git(self.work, "push", "origin", "feature")
        self.git(self.work, "reset", "--hard", "HEAD~1")
        self.commit("other")
        with self.assertRaisesRegex(remote.Refused, "diverged"):
            remote.check_branch("feature", True)

    def test_aDetachedHead_isRefused(self):
        with self.assertRaisesRegex(remote.Refused, "detached"):
            remote.check_branch("HEAD", True)

    def test_uncommittedChangesOnlyWarn(self):
        self.git(self.work, "push", "-u", "origin", "feature")
        (self.work / "dirty.txt").write_text("x")
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            remote.check_branch("feature", False)
        self.assertIn("uncommitted changes", errors.getvalue())


STUB_GH = r'''#!/usr/bin/python3
import json, os, sys
state_path = os.environ["STUB_GH_STATE"]
state = json.load(open(state_path))
state.setdefault("calls", []).append(sys.argv[1:])
arguments = sys.argv[1:]
output = ""
if arguments[:2] == ["workflow", "run"]:
    fields = dict(item.split("=", 1) for index, item in enumerate(arguments) if index and arguments[index - 1] == "-f")
    state["token"] = fields["token"]
    output = state.get("dispatch_output", "")
elif arguments[:2] == ["run", "list"]:
    runs = []
    if state.get("token") and state.get("polls", 0) >= state.get("visible_after", 0):
        runs.append({"databaseId": 77, "displayTitle": f"Tests [{state['token']}] x", "headSha": state["head"], "url": "https://example.test/runs/77"})
    runs.append({"databaseId": 99, "displayTitle": "Tests [rt-someone-else] y", "headSha": state["head"], "url": "u"})
    state["polls"] = state.get("polls", 0) + 1
    output = json.dumps(runs)
elif arguments[:2] == ["run", "view"]:
    failures = state.get("view_failures", [])
    if failures:
        message = failures.pop(0) if len(failures) > 1 or not state.get("view_failures_repeat") else failures[0]
        json.dump(state, open(state_path, "w"))
        sys.stderr.write(message + "\n")
        sys.exit(1)
    output = json.dumps(state["view"])
elif arguments[:2] == ["run", "download"]:
    out = arguments[arguments.index("-D") + 1]
    if state.get("report"):
        open(os.path.join(out, "ui-report.txt"), "w").write(state["report"])
elif arguments[0] == "api" and arguments[-1].endswith("/logs"):
    if "--allow-escape-sequences" not in arguments:
        sys.stderr.write("the response contains terminal escape sequences; pass --allow-escape-sequences to output it anyway\n")
        json.dump(state, open(state_path, "w"))
        sys.exit(1)
    output = state.get("log", "")
elif arguments[0] == "api" and arguments[1].endswith("/artifacts"):
    output = "ui-report\nui-repetition-logs-1\n"
json.dump(state, open(state_path, "w"))
sys.stdout.write(output)
'''


class FlowFixture(GitFixture):
    """A pushed branch, a stub gh that answers from canned JSON and a stubbed check of the inputs."""

    def setUp(self):
        super().setUp()
        self.git(self.work, "push", "-u", "origin", "feature")
        self.head = self.git(self.work, "rev-parse", "HEAD")
        # The helper runs scripts/ci-dispatch-plan.py of its own checkout; the temporary repository has no UI tests, so the plan check is
        # replaced by a fixed answer and the real plan is tested in test_ci_dispatch_plan.py.
        self.bin = Path(self.directory.name) / "bin"
        self.bin.mkdir()
        gh = self.bin / "gh"
        gh.write_text(STUB_GH)
        gh.chmod(0o755)
        self.state_path = Path(self.directory.name) / "state.json"
        self.write_state({"head": self.head, "view": self.view("completed", "success", ["success", "success"]), "report": ""})
        # The default of the script is auto, which reads this Mac and the queue of GitHub; the flow tests of the GitHub path pin the old
        # behaviour, the tests of the local fallback below choose their own.
        environment = mock.patch.dict(os.environ, {"PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}", "STUB_GH_STATE": str(self.state_path),
                                                   "CI_REMOTE_TEST_POLL_SECONDS": "0.01", "TAGWERK_CI_WHERE": "github"})
        environment.start()
        self.addCleanup(environment.stop)
        plan = mock.patch.object(remote, "check_plan", return_value={"reason": "stub plan"})
        plan.start()
        self.addCleanup(plan.stop)

    def view(self, status, conclusion, job_conclusions):
        jobs = [{"name": f"UI shard ({index + 1}/{len(job_conclusions)})", "databaseId": 100 + index, "status": "completed",
                 "conclusion": value, "startedAt": "2026-12-06T10:00:00Z", "completedAt": "2026-12-06T10:10:00Z"}
                for index, value in enumerate(job_conclusions)]
        return {"status": status, "conclusion": conclusion, "jobs": jobs, "url": "https://example.test/runs/77"}

    def write_state(self, state):
        self.state_path.write_text(json.dumps(state))

    def read_state(self):
        return json.loads(self.state_path.read_text())

    def run_main(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            code = remote.main(["--branch", "feature", "--out", str(Path(self.directory.name) / "out"), *arguments])
        return code, output.getvalue()



class FlowTests(FlowFixture):
    def test_waitBudgetCoversFullShardsAndHonorsExplicitTimeouts(self):
        for args, minutes in [(["--full"], 300), (["--full", "--timeout", "45"], 45),
                              (["ShortUITests"], 150), (["--attach", "77"], 150)]:
            with self.subTest(args=args), mock.patch.object(remote, "wait_and_print", return_value=remote.EXIT_PASSED) as wait:
                status, output = self.run_main(*args)
                self.assertEqual(status, remote.EXIT_PASSED, output)
                wait.assert_called_once()
                self.assertEqual(wait.call_args.args[1], minutes)

    def test_screenshotsRequestUsesTheManualWorkflow(self):
        code, output = self.run_main("--full", "--screenshots", "--no-wait")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        dispatch = next(call for call in self.read_state()["calls"] if call[:2] == ["workflow", "run"])
        self.assertIn("screenshots=true", dispatch)
        self.assertEqual(self.run_main("ShortUITests", "--screenshots", "--where", "local")[0], remote.EXIT_USAGE)

    def test_aPassingSelectionRun_dispatchesWithTheTokenAndPrintsTheResult(self):
        (Path(self.directory.name) / "out").mkdir()
        state = self.read_state()
        state["report"] = "Iterations: 4 of 4 expected\n"
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--repeat", "4")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        state = self.read_state()
        dispatch = next(call for call in state["calls"] if call[:2] == ["workflow", "run"])
        self.assertIn("selection=ShortUITests", dispatch)
        self.assertNotIn("screenshots=true", dispatch)
        self.assertIn("repeat=4", dispatch)
        self.assertIn("fast=auto", dispatch)
        self.assertIn(f"token={state['token']}", dispatch)
        self.assertIn("--ref", dispatch)
        self.assertIn("Run 77 started", output)
        self.assertIn("success      UI shard (1/2)", output)
        self.assertIn("Iterations: 4 of 4 expected", output)
        self.assertIn("Artifacts: ui-report, ui-repetition-logs-1", output)

    def test_theRunIsFoundAmongOthersAndAfterItBecomesVisible(self):
        state = self.read_state()
        state["visible_after"] = 2
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Run 77 started", output)
        self.assertGreaterEqual(self.read_state()["polls"], 3)

    def test_dispatchUrlIdentifiesAQueuedRunBeforeItsTitleAppears(self):
        state = self.read_state()
        url = "https://github.com/example/project/actions/runs/89123456701"
        state["dispatch_output"] = url + "\n"
        state["view"] = {"databaseId": 89123456701, "headSha": self.head, "url": url, "displayTitle": "Tests", "status": "queued"}
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn(f"Run 89123456701 started: {url}", output)
        calls = self.read_state()["calls"]
        self.assertEqual([call[:2] for call in calls], [["workflow", "run"], ["run", "view"]])
        self.assertEqual(calls[-1][2], "89123456701")

    def test_dispatchUrlStillChecksTheCommitEvenWithNoWait(self):
        state = self.read_state()
        state["dispatch_output"] = "https://github.com/example/project/actions/runs/77"
        state["view"].update(databaseId=77, headSha=OTHER_SHA)
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_REFUSED, output)
        self.assertIn("branch moved", output)

    def test_aNewRunThatIsNotReadableYetFallsBackToItsTokenWithoutDispatchingAgain(self):
        state = self.read_state()
        state["dispatch_output"] = "https://github.com/example/project/actions/runs/77"
        state["view_failures"] = ["HTTP 404: Not Found"]
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Run 77 started", output)
        self.assertEqual([call[:2] for call in self.read_state()["calls"]], [["workflow", "run"], ["run", "view"], ["run", "list"]])

    def test_legacyClientStillFindsATitleThatAppearsAfterThreeMinutes(self):
        state = self.read_state()
        state.update(dispatch_output="Created workflow_dispatch event for tests.yml", visible_after=1)
        self.write_state(state)
        with mock.patch.object(remote, "time") as clock:
            clock.monotonic.side_effect = [0, 241]
            code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Run 77 started", output)

    def test_anAuthorizationErrorAfterDispatchPreservesTheRunId(self):
        state = self.read_state()
        state["dispatch_output"] = "https://github.com/example/project/actions/runs/77"
        state["view_failures"] = ["HTTP 403: Forbidden"]
        self.write_state(state)
        code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_USAGE, output)
        self.assertIn("HTTP 403", output)
        self.assertIn("--attach 77", output)
        self.assertEqual([call[:2] for call in self.read_state()["calls"]], [["workflow", "run"], ["run", "view"]])

    def test_anUnindexedRunCanBeAttachedAfterTheLookupDeadline(self):
        state = self.read_state()
        state.update(dispatch_output="https://github.com/example/project/actions/runs/77", visible_after=100)
        state["view_failures"] = ["HTTP 404: Not Found"]
        self.write_state(state)
        with mock.patch.object(remote, "time") as clock:
            clock.monotonic.side_effect = [0, remote.RUN_LOOKUP_MINUTES * 60]
            code, output = self.run_main("ShortUITests", "--no-wait")
        self.assertEqual(code, remote.EXIT_NOT_FOUND, output)
        self.assertIn("--attach 77", output)
        clock.sleep.assert_not_called()
        self.assertEqual([call[:2] for call in self.read_state()["calls"]].count(["workflow", "run"]), 1)

    def test_aFailingRun_exitsWithOneAndNamesTheFailedTests(self):
        state = self.read_state()
        state["view"] = self.view("completed", "failure", ["success", "failure"])
        state["log"] = "2026-12-06T10:00:04.1Z \x1b[31mTest Case '-[TagwerkUITests.NotesUITests testOther]' failed\x1b[0m (3.0 seconds).\n"
        self.write_state(state)
        code, output = self.run_main("NotesUITests")
        self.assertEqual(code, remote.EXIT_FAILED, output)
        self.assertIn("FAILED TESTS in UI shard (2/2)", output)
        self.assertIn("- NotesUITests/testOther", output)

    def test_aRunThatDoesNotFinish_timesOutAndTellsHowToContinue(self):
        state = self.read_state()
        state["view"] = self.view("in_progress", None, ["success", None])
        self.write_state(state)
        with mock.patch.object(remote, "wait_for_run", wraps=remote.wait_for_run):
            code, output = self.run_main("ShortUITests", "--timeout", "0")
        self.assertEqual(code, remote.EXIT_TIMEOUT, output)
        self.assertIn("--attach 77", output)

    def test_attachWaitsForAnExistingRun(self):
        code, output = self.run_main("--attach", "77")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertEqual([call for call in self.read_state()["calls"] if call[:2] == ["workflow", "run"]], [])

    def test_aBadGatewayWhilePolling_doesNotEndTheWait(self):
        state = self.read_state()
        state["view_failures"] = ["HTTP 502: Bad Gateway (https://api.github.com/graphql)", "error connecting to api.github.com"]
        self.write_state(state)
        with mock.patch.object(remote, "RETRY_DELAYS", (0.0, 0.0, 0.0)):
            code, output = self.run_main("--attach", "77")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertEqual(sum(1 for call in self.read_state()["calls"] if call[:2] == ["run", "view"]), 3)
        self.assertIn("trying again", output)

    def test_aRunThatIsNotFound_isReportedAtOnceAsAnError(self):
        state = self.read_state()
        state["view_failures"] = ["HTTP 404: Not Found (https://api.github.com/repos/o/r/actions/runs/1)"]
        self.write_state(state)
        with mock.patch.object(remote, "RETRY_DELAYS", (0.0, 0.0, 0.0)):
            code, output = self.run_main("--attach", "77")
        self.assertEqual(code, remote.EXIT_NOT_FOUND, output)
        self.assertEqual(sum(1 for call in self.read_state()["calls"] if call[:2] == ["run", "view"]), 1)
        self.assertNotIn("Traceback", output)

    def test_aFailedLoginDuringTheWait_isAUsageErrorAndNotRetried(self):
        state = self.read_state()
        state["view_failures"] = ["HTTP 401: Bad credentials (https://api.github.com/graphql)"]
        self.write_state(state)
        with mock.patch.object(remote, "RETRY_DELAYS", (0.0, 0.0)):
            code, output = self.run_main("--attach", "77")
        self.assertEqual(code, remote.EXIT_USAGE, output)
        self.assertEqual(sum(1 for call in self.read_state()["calls"] if call[:2] == ["run", "view"]), 1)

    def test_aGithubThatStaysDown_endsTheWaitLikeATimeoutAndKeepsTheRun(self):
        state = self.read_state()
        state["view_failures"] = ["HTTP 502: Bad Gateway"]
        state["view_failures_repeat"] = True
        self.write_state(state)
        with mock.patch.object(remote, "RETRY_DELAYS", (0.0,)), mock.patch.object(remote, "OUTAGE_LIMIT_SECONDS", 0.0):
            code, output = self.run_main("--attach", "77")
        self.assertEqual(code, remote.EXIT_TIMEOUT, output)
        self.assertIn("--attach 77", output)
        self.assertNotIn("Traceback", output)

    def test_dryRunDispatchesNothing(self):
        code, output = self.run_main("ShortUITests", "--dry-run")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertEqual(self.read_state().get("calls", []), [])
        self.assertIn("Dry run", output)

    def test_anUnpushedBranchIsRefusedBeforeAnythingIsDispatched(self):
        self.commit("local only")
        code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_REFUSED, output)
        self.assertEqual(self.read_state().get("calls", []), [])

    def test_aMissingOrAmbiguousSelectionIsAUsageError(self):
        self.assertEqual(self.run_main()[0], remote.EXIT_USAGE)
        self.assertEqual(self.run_main("ShortUITests", "--full")[0], remote.EXIT_USAGE)

    def test_refusedInputsOfThePlanAreRefused(self):
        with mock.patch.object(remote, "check_plan", side_effect=remote.Refused("Unknown UI test class")):
            code, output = self.run_main("NoSuchUITests")
        self.assertEqual(code, remote.EXIT_REFUSED)
        self.assertIn("Unknown UI test class", output)
        self.assertEqual(self.read_state().get("calls", []), [])


class LocalFallbackFlowTests(FlowFixture):
    """The choice between GitHub and this Mac, with the measurements and the local run replaced. The tests of the logic are in
    test_ci_local_fallback.py; here it is only checked that the script follows the decision and prints what an agent needs."""

    def setUp(self):
        super().setUp()
        fallback = remote.local
        self.fallback = fallback
        self.full_queue = fallback.GithubLoad(running=5, queued=11, runs=16)
        self.gate = fallback.Snapshot(pressure=1, swap_used_gb=7.0, load1=4.0, ncpu=10, power_source="AC Power", disk_free_gb=60.0)
        self.queue = mock.patch.object(fallback, "fetch_github_load", side_effect=lambda gh: self.full_queue)
        self.snapshot = mock.patch.object(remote, "read_gate_snapshot", side_effect=lambda override: self.gate)
        self.estimate = mock.patch.object(remote, "estimate_per_repetition", return_value=60.0)
        self.runner_calls = []
        self.local_result = fallback.LocalResult("passed", log_dir=str(Path(self.directory.name) / "logs"),
                                                 stages=[("ui", 0, str(Path(self.directory.name) / "logs" / "ui"))])
        outer = self

        class FakeRunner:
            def run(self, plan):
                outer.runner_calls.append(plan)
                return outer.local_result

        self.make_runner = mock.patch.object(remote, "make_local_runner", return_value=FakeRunner())
        self.prune = mock.patch.object(fallback, "prune_old_logs")
        for patcher in (self.queue, self.snapshot, self.estimate, self.make_runner, self.prune):
            patcher.start()
            self.addCleanup(patcher.stop)
        environment = mock.patch.dict(os.environ, {"TAGWERK_CI_WHERE": "auto"})
        environment.start()
        self.addCleanup(environment.stop)

    def dispatched(self):
        return [call for call in self.read_state().get("calls", []) if call[:2] == ["workflow", "run"]]

    def test_explainShowsTheDecisionAndTheValuesAndStartsNothing(self):
        code, output = self.run_main("ShortUITests", "--explain")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("5 running, 11 queued", output)
        self.assertIn("Local gate (measured): open", output)
        self.assertIn("Decision: LOCAL: GitHub is full: 5 running + 11 queued + 1 needed > 5 macOS jobs", output)
        self.assertEqual((self.dispatched(), self.runner_calls), ([], []))

    def test_explainWithoutTestsAndForAnUnpushedBranch(self):
        self.commit("local only")
        code, output = self.run_main("--explain")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Note (a real run would be refused)", output)
        self.assertIn("Decision:", output)

    def test_explainWithWhereGithubSaysSo(self):
        code, output = self.run_main("ShortUITests", "--explain", "--where", "github")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Decision: GITHUB: --where github", output)

    def test_aFullGithubAndAMacWithRoomRunsLocallyWithoutDispatching(self):
        code, output = self.run_main("ShortUITests", "--repeat", "3", "--collect")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Where: LOCAL", output)
        self.assertEqual(self.dispatched(), [])
        plan = self.runner_calls[0]
        self.assertEqual((plan.selection, plan.repeat, plan.collect, plan.run_fast, plan.sha), ("ShortUITests", 3, "collect", False, self.head))
        self.assertRegex(plan.token, r"^rt-\d{14}-[0-9a-f]{6}$")
        self.assertIn("Local run on this Mac: passed", output)

    def test_aFreeGithubGetsTheRun(self):
        self.full_queue = self.fallback.GithubLoad(running=1, queued=0, runs=1)
        code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Where: GITHUB (GitHub starts it at once", output)
        self.assertEqual(len(self.dispatched()), 1)
        self.assertEqual(self.runner_calls, [])

    def test_aClosedGateQueuesOnGithub(self):
        self.gate.pressure = 2
        code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Where: GITHUB", output)
        self.assertIn("memory pressure is warn", output)
        self.assertEqual((len(self.dispatched()), self.runner_calls), (1, []))

    def test_aQueueThatCannotBeReadMeansGithub(self):
        self.queue.stop()
        failing = mock.patch.object(self.fallback, "fetch_github_load", side_effect=self.fallback.GithubUnavailable("HTTP 502"))
        failing.start()
        self.addCleanup(failing.stop)
        code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Where: GITHUB (the queue of GitHub could not be read", output)
        self.assertEqual(len(self.dispatched()), 1)

    def test_aFullRunAndANoWaitRunNeverRunLocally(self):
        for arguments in (["--full"], ["ShortUITests", "--no-wait"]):
            code, output = self.run_main(*arguments)
            self.assertEqual(code, remote.EXIT_PASSED, output)
            self.assertIn("Where: GITHUB", output)
        self.assertEqual(self.runner_calls, [])

    def test_aRunThatDoesNotFitTheLocalBudgetGoesToGithub(self):
        with mock.patch.object(remote, "estimate_per_repetition", return_value=600.0):
            code, output = self.run_main("ShortUITests", "--repeat", "10")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("does not fit the local budget of 30 min", output)
        self.assertEqual(self.runner_calls, [])

    def test_aFailedLocalRunExitsWithOneAndNamesTheFailedTests(self):
        logs = Path(self.directory.name) / "logs" / "ui"
        logs.mkdir(parents=True)
        (logs / "iteration-1.log").write_text("Test Case '-[TagwerkUITests.NotesUITests testOther]' failed (3.0 seconds).\n")
        (logs / "ui-repetition-report.txt").write_text("Iterations: 1 of 1 expected\n")
        self.local_result = self.fallback.LocalResult("failed", log_dir=str(logs.parent), stages=[("ui", 1, str(logs))])
        code, output = self.run_main("NotesUITests")
        self.assertEqual(code, remote.EXIT_FAILED, output)
        self.assertIn("Local run on this Mac: failed", output)
        self.assertIn("Iterations: 1 of 1 expected", output)
        self.assertIn("- NotesUITests/testOther", output)
        self.assertEqual(self.dispatched(), [])

    def test_aRunThatMovedIsDispatchedToGithubWithTheReason(self):
        self.local_result = self.fallback.LocalResult("moved", "memory pressure is warn (level 2) for 60 s", log_dir="/logs/x")
        code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("MOVED TO GITHUB: memory pressure is warn (level 2) for 60 s. Logs of the local attempt: /logs/x", output)
        self.assertIn("Run 77 started", output)
        dispatch = self.dispatched()[0]
        self.assertIn("selection=ShortUITests", dispatch)
        self.assertIn("repeat=1", dispatch)

    def test_whereLocalWithAClosedGateIsRefusedWithTheReasons(self):
        self.gate.load1 = 30.0
        code, output = self.run_main("ShortUITests", "--where", "local")
        self.assertEqual(code, remote.EXIT_REFUSED, output)
        self.assertIn("load average 30.0", output)
        self.assertIn("--ignore-load", output)
        self.assertEqual((self.dispatched(), self.runner_calls), ([], []))

    def test_ignoreLoadStartsLocallyAnyway(self):
        self.gate.load1 = 30.0
        code, output = self.run_main("ShortUITests", "--where", "local", "--ignore-load")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertEqual(len(self.runner_calls), 1)

    def test_whereLocalForAFullRunIsRefused(self):
        code, output = self.run_main("--full", "--where", "local")
        self.assertEqual(code, remote.EXIT_REFUSED, output)
        self.assertIn("--full never runs locally", output)

    def test_whereLocalAndNoWaitAreAUsageError(self):
        self.assertEqual(self.run_main("ShortUITests", "--where", "local", "--no-wait")[0], remote.EXIT_USAGE)

    def test_theEnvironmentVariableChoosesTheDefaultAndAWrongValueIsAUsageError(self):
        with mock.patch.dict(os.environ, {"TAGWERK_CI_WHERE": "github"}):
            code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertEqual((len(self.dispatched()), self.runner_calls), (1, []))
        with mock.patch.dict(os.environ, {"TAGWERK_CI_WHERE": "moon"}):
            self.assertEqual(self.run_main("ShortUITests")[0], remote.EXIT_USAGE)
        with mock.patch.dict(os.environ, {"TAGWERK_CI_LOAD_FACTOR": "lots"}):
            self.assertEqual(self.run_main("ShortUITests")[0], remote.EXIT_USAGE)

    def test_dryRunLocalStartsNothing(self):
        code, output = self.run_main("ShortUITests", "--dry-run")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("Dry run: would run locally", output)
        self.assertEqual((self.dispatched(), self.runner_calls), ([], []))

    def test_theTestGateOverrideIsAnnounced(self):
        with mock.patch.dict(os.environ, {"TAGWERK_CI_TEST_GATE": "open"}):
            code, output = self.run_main("ShortUITests")
        self.assertEqual(code, remote.EXIT_PASSED, output)
        self.assertIn("TAGWERK_CI_TEST_GATE is set", output)


if __name__ == "__main__":
    unittest.main()
