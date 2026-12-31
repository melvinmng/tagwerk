"""Exercise the actual decision and required-check shell blocks without runners or GitHub access."""
import json
import os
import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / ".github/workflows/tests.yml").read_text()


def job(name):
    """Read one top-level job without requiring a YAML package on the Xcode image."""
    return re.search(rf"^  {name}:\n(.*?)(?=^  [\w-]+:|\Z)", WORKFLOW, re.MULTILINE | re.DOTALL)[1]


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.output = self.folder / "outputs"
        gh = self.folder / "gh"
        gh.write_text('#!/bin/bash\nprintf "%s\\n" "$LISTING"\n')
        gh.chmod(0o755)

    def run_block(self, name, **values):
        # Each of these jobs has a single multi-line shell step. Stub the diff and the jobs API only.
        block, = re.findall(r"^        run: \|\n((?:(?:          [^\n]*)?\n)+)", job(name), re.MULTILINE)
        script = 'git() { echo "$CHANGED_FILE"; }\n' + textwrap.dedent(block)
        env = dict(PATH=f"{self.folder}:{os.environ['PATH']}", RUNNER_TEMP=str(self.folder),
                   GITHUB_OUTPUT=str(self.output), GITHUB_STEP_SUMMARY=str(self.folder / "summary"),
                   REPOSITORY="owner/repo", RUN_ID="1", REASON="test", **values)
        return subprocess.run(["bash", "-eo", "pipefail", "-c", script], cwd=ROOT, env=env,
                              capture_output=True, text=True, timeout=10)

    def test_dependencyChainAndSharedSteps(self):
        self.assertIn("    needs: changes\n", job("ui"))
        self.assertIn("    needs: changes\n", job("scripts"))
        self.assertIn("    needs: [changes, scripts]", job("fast"))
        self.assertIn("    needs: [changes, fast]", job("ui-late"))
        self.assertIn("    needs: [changes, ui, ui-late]", job("gate-ui"))
        self.assertIn("    needs: [changes, fast, scripts]", job("gate-fast"))
        self.assertIn("    name: Tests (fast)", job("gate-fast"))
        self.assertIn("    name: Tests (ui)", job("gate-ui"))
        for gate in ("gate-fast", "gate-ui"):
            self.assertIn("    if: ${{ always() && github.event_name != 'push' }}", job(gate))
        self.assertIn("    if: ${{ !cancelled() && needs.changes.result == 'success' && needs.changes.outputs.run_fast == 'true' }}",
                      job("fast"))
        self.assertIn("    if: ${{ !cancelled() && github.event_name == 'pull_request' && needs.changes.result == 'success' "
                      "&& needs.changes.outputs.run_ui == 'true' }}", job("ui-late"))
        self.assertIn("|| 'Deferred UI shard'", job("ui-late"))
        self.assertIn("shard: ${{ fromJSON(needs.changes.outputs.ui_shards) }}", job("ui"))
        self.assertIn("shard: [5]", job("ui-late"))
        self.assertIn("fail-fast: false", job("ui"))
        self.assertIn("steps: &ui_steps", job("ui"))
        self.assertIn("steps: *ui_steps", job("ui-late"))
        self.assertIn("LATE_RESULT: ${{ needs.ui-late.result }}", job("gate-ui"))
        self.assertIn("EVENT_NAME: ${{ github.event_name }}", job("gate-ui"))

    def test_matrixAndTotal(self):
        four = [1, 2, 3, 4]
        for event, path, selection, repeat, initial, total, ui, mode in [
            ("pull_request", ".github/workflows/tests.yml", "", "1", four, 5, "true", "shards"),
            ("pull_request", "app/Tagwerk/App.swift", "", "1", four, 5, "true", "shards"),
            ("pull_request", "README.md", "", "1", four, 4, "false", "shards"),
            ("pull_request", "scripts/check-colors.py", "", "1", four, 4, "false", "shards"),
            ("push", "", "", "1", [1], 1, "true", "shards"),
            ("schedule", "", "", "1", four, 4, "true", "shards"),
            ("workflow_dispatch", "", "", "1", four, 4, "true", "shards"),
            ("workflow_dispatch", "", "NotesUITests/testCreateAndFindNote", "1", [1], 1, "true", "repeat"),
            ("workflow_dispatch", "", "NotesUITests/testCreateAndFindNote", "8", four, 4, "true", "repeat"),
        ]:
            with self.subTest(event=event, path=path, repeat=repeat):
                self.output.write_text("")
                result = self.run_block("changes", EVENT_NAME=event, CHANGED_FILE=path, BASE_REF="main",
                                        PULL_REQUEST_HEAD_SHA="head", REF_NAME="main", CURRENT_SHA="new",
                                        UI_SHARD_COUNT=re.search(r'UI_SHARD_COUNT: "(\d+)"', WORKFLOW)[1],
                                        INPUT_SELECTION=selection, INPUT_REPEAT=repeat, INPUT_FAST="auto", INPUT_COLLECT="none")
                self.assertEqual(result.returncode, 0, result.stderr)
                plan = dict(line.split("=", 1) for line in self.output.read_text().splitlines())
                self.assertEqual(json.loads(plan["ui_shards"]), initial)
                self.assertEqual((int(plan["ui_shard_total"]), plan["run_ui"], plan["ui_mode"]), (total, ui, mode))

    def test_uiGateChecksBothResultsAndThePlannedCount(self):
        for event, runs, initial, late, total, expected in [
            ("pull_request", "true", "success", "success", 5, 0),
            ("pull_request", "true", "success", "skipped", 5, 1),
            ("pull_request", "true", "success", "failure", 5, 1),
            ("pull_request", "true", "success", "cancelled", 5, 1),
            ("pull_request", "true", "failure", "success", 5, 1),
            ("pull_request", "true", "success", "success", 4, 1),
            ("pull_request", "false", "skipped", "skipped", 4, 0),
            ("workflow_dispatch", "true", "success", "skipped", 4, 0),
            ("schedule", "true", "success", "skipped", 4, 0),
        ]:
            with self.subTest(event=event, initial=initial, late=late, total=total):
                listing = "\n".join(json.dumps(dict(name=f"UI shard ({i}/{total})", status="completed", conclusion="success"))
                                    for i in range(1, total + 1))
                result = self.run_block("gate-ui", EVENT_NAME=event, UI_RUNS=runs, UI_RESULT=initial,
                                        LATE_RESULT=late, SHARDS=str(total), CHANGES_RESULT="success", LISTING=listing)
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)

    def test_greenJobResultsDoNotMaskADuplicateInTheListing(self):
        listing = "\n".join(json.dumps(dict(name=f"UI shard ({i}/5)", status="completed", conclusion="success"))
                            for i in [1, 2, 3, 4, 4])
        result = self.run_block("gate-ui", EVENT_NAME="pull_request", UI_RUNS="true", UI_RESULT="success",
                                LATE_RESULT="success", SHARDS="5", CHANGES_RESULT="success", LISTING=listing)
        self.assertEqual(result.returncode, 1)
        self.assertIn("Missing required UI shard jobs: UI shard (5/5)", result.stdout)

    def test_failedDecisionBlocksBothGatesEvenIfEverythingWasSkipped(self):
        ui = self.run_block("gate-ui", EVENT_NAME="pull_request", UI_RUNS="", UI_RESULT="skipped",
                            LATE_RESULT="skipped", SHARDS="", CHANGES_RESULT="failure")
        fast = self.run_block("gate-fast", CHANGES_RESULT="failure", FAST_RUNS="", FAST_RESULT="skipped",
                              SCRIPTS_RUNS="", SCRIPTS_RESULT="skipped")
        for result in (ui, fast):
            self.assertEqual(result.returncode, 1)
            self.assertIn("Changes did not succeed", result.stdout)

    def test_fastGateRetainsBothVerdicts(self):
        for scripts, fast, expected in [("failure", "success", 1), ("success", "failure", 1),
                                        ("success", "success", 0), ("skipped", "success", 0)]:
            with self.subTest(scripts=scripts, fast=fast):
                result = self.run_block("gate-fast", CHANGES_RESULT="success", FAST_RUNS="true", FAST_RESULT=fast,
                                        SCRIPTS_RUNS="false" if scripts == "skipped" else "true", SCRIPTS_RESULT=scripts)
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
