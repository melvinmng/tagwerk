"""Exercise both inventory checks against a small temporary repository."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]


class PreflightTests(unittest.TestCase):
    def test_reports_each_failure_even_when_both_checks_fail(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ("preflight-test-inventories.py", "tests/test_ui_test_shards.py",
                         "ui-test-shards.py", "check-remote-parity.py"):
                target = root / "scripts" / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(SCRIPTS / name, target)

            ui = root / "app/TagwerkUITests"
            ui.mkdir(parents=True)
            (ui / "SampleUITests.swift").write_text("class SampleUITests: XCTestCase {\n    func testRead() {}\n}\n")
            kit = root / "app/Packages/GitHubKit/Sources/GitHubKit"
            kit.mkdir(parents=True)
            catalog = root / "docs/superpowers/specs/2026-12-26-remote-verifikation.md"
            catalog.parent.mkdir(parents=True)
            catalog.write_text("| Provider | read | example | SampleUITests.testRead | SampleUITests.testRead |\n")

            for missing_duration, missing_function in [(False, False), (True, False), (False, True), (True, True)]:
                with self.subTest(duration=missing_duration, parity=missing_function):
                    (ui / "ui-test-durations.txt").write_text("" if missing_duration else "SampleUITests 5\n")
                    (kit / "Provider.swift").write_text("func read() {}\n" + ("func write() {}\n" if missing_function else ""))
                    result = subprocess.run(
                        [sys.executable, str(root / "scripts/preflight-test-inventories.py")],
                        cwd=SCRIPTS, capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, int(missing_duration or missing_function), result.stderr)
                    self.assertEqual("SampleUITests" in result.stderr, missing_duration, result.stderr)
                    self.assertEqual("Missing: Provider.write" in result.stderr, missing_function, result.stderr)
