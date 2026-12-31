#!/usr/bin/python3
"""Unit tests for scripts/run-script-tests.sh parallel execution, TMPDIR isolation and error aggregation."""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
RUNNER = ROOT / "scripts" / "run-script-tests.sh"


class RunScriptTestsRunnerTests(unittest.TestCase):
    def make_sandbox(self, scripts, python_test_body):
        tmp = tempfile.TemporaryDirectory()
        root = Path(tmp.name)
        (root / "scripts" / "tests").mkdir(parents=True)
        shutil.copy2(RUNNER, root / "scripts" / "run-script-tests.sh")
        (root / "scripts" / "tests" / "test_sample.py").write_text(python_test_body)
        for name, body in scripts.items():
            path = root / "scripts" / "tests" / name
            path.write_text(body)
            path.chmod(0o755)
        return tmp, root

    def test_parallel_run_isolates_tmpdir_and_reports_all_failures(self):
        sandbox, root = self.make_sandbox(
            scripts={
                "alpha.zsh": "#!/bin/zsh\nprint \"TMP=$TMPDIR\"\nexit 0\n",
                "beta.zsh": "#!/bin/zsh\nprint \"TMP=$TMPDIR\"\nprint \"boom beta\"\nexit 1\n",
                "gamma.zsh": "#!/bin/zsh\nprint \"TMP=$TMPDIR\"\nprint \"boom gamma\"\nexit 1\n",
            },
            python_test_body=(
                "import os, unittest\n"
                "class T(unittest.TestCase):\n"
                "    def test_ok(self):\n"
                "        print('PYTMP=' + os.environ.get('TMPDIR', ''))\n"
                "        self.assertTrue(os.path.isdir(os.environ['TMPDIR']))\n"
            ),
        )
        with sandbox:
            env = dict(os.environ, TAGWERK_SCRIPT_TEST_JOBS="3")
            result = subprocess.run(
                ["zsh", str(root / "scripts" / "run-script-tests.sh")],
                capture_output=True, text=True, env=env,
            )
            self.assertEqual(result.returncode, 1)
            self.assertIn("SCRIPT TESTS FAILED:", result.stderr)
            self.assertIn("scripts/tests/beta.zsh", result.stderr)
            self.assertIn("scripts/tests/gamma.zsh", result.stderr)
            self.assertNotIn("scripts/tests/alpha.zsh", result.stderr)
            tmps = [line.split("=", 1)[1] for line in result.stdout.splitlines() if line.startswith(("TMP=", "PYTMP="))]
            self.assertEqual(len(tmps), 4)
            self.assertEqual(len(set(tmps)), 4, f"Each task must receive a distinct TMPDIR: {tmps}")

    def test_rejects_invalid_job_count(self):
        result = subprocess.run(
            ["zsh", str(RUNNER)],
            capture_output=True, text=True,
            env=dict(os.environ, TAGWERK_SCRIPT_TEST_JOBS="0"),
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("Invalid TAGWERK_SCRIPT_TEST_JOBS", result.stderr)

    def test_serial_and_parallel_pass_when_all_green(self):
        sandbox, root = self.make_sandbox(
            scripts={"ok.zsh": "#!/bin/zsh\nprint ok\n"},
            python_test_body="import unittest\nclass T(unittest.TestCase):\n    def test_ok(self): self.assertTrue(True)\n",
        )
        with sandbox:
            for jobs in ("1", "2"):
                result = subprocess.run(
                    ["zsh", str(root / "scripts" / "run-script-tests.sh")],
                    capture_output=True, text=True,
                    env=dict(os.environ, TAGWERK_SCRIPT_TEST_JOBS=jobs),
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("ALL SCRIPT TESTS PASSED", result.stdout)


if __name__ == "__main__":
    unittest.main()
