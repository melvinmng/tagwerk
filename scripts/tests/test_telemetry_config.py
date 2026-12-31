#!/usr/bin/python3
"""Unit tests for telemetry_config.py mtime preservation and write_if_changed safety."""
import importlib.util
import os
import plistlib
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SPEC = importlib.util.spec_from_file_location("telemetry_config", ROOT / "app" / "telemetry_config.py")
telemetry_config = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(telemetry_config)


class TelemetryConfigMtimeTests(unittest.TestCase):
    def test_invalid_destination_removes_previous_approved_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            local = Path(tmp)
            target = local / "build" / telemetry_config.RESOURCE
            telemetry_config.write(target, {"host": "metrics.example.ts.net", "approval": "funnel-v1"})
            telemetry_config.write(local / "target.plist", {"host": "invalid.example"})
            with patch.object(telemetry_config, "LOCAL", local), patch.object(telemetry_config, "OUTPUT", target):
                with self.assertRaises(ValueError):
                    telemetry_config.main("generate")
            self.assertFalse(target.exists())

    def test_write_if_changed_preserves_mtime_when_bytes_match(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "build" / "TelemetryTarget.plist"
            telemetry_config.write_if_changed(target, {})
            fixed_time = 1_700_000_000
            os.utime(target, (fixed_time, fixed_time))
            telemetry_config.write_if_changed(target, {})
            self.assertEqual(int(target.stat().st_mtime), fixed_time)
            self.assertEqual(plistlib.loads(target.read_bytes()), {})

    def test_write_if_changed_replaces_when_content_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "build" / "TelemetryTarget.plist"
            telemetry_config.write_if_changed(target, {})
            fixed_time = 1_700_000_000
            os.utime(target, (fixed_time, fixed_time))
            updated = {"host": "metrics.example.ts.net"}
            telemetry_config.write_if_changed(target, updated)
            self.assertNotEqual(int(target.stat().st_mtime), fixed_time)
            self.assertEqual(plistlib.loads(target.read_bytes()), updated)

    def test_write_if_changed_replaces_symlink(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "build" / "TelemetryTarget.plist"
            outside = Path(tmp) / "outside.plist"
            outside.write_bytes(plistlib.dumps({}))
            target.parent.mkdir(parents=True)
            os.symlink(outside, target)
            telemetry_config.write_if_changed(target, {})
            self.assertFalse(target.is_symlink())
            self.assertEqual(plistlib.loads(target.read_bytes()), {})


if __name__ == "__main__":
    unittest.main()
