"""Offline gate tests. No daemon, volume or network is required."""

import os
import unittest
from pathlib import Path
from unittest.mock import patch

import standby


class StandbyTests(unittest.TestCase):
    def setUp(self):
        env = {
            "PILOT_COMMIT": standby.V1,
            "PILOT_VOLUME_UUID": "test",
            "PILOT_REPORTS": "held",
        }
        self.enterContext(patch.dict(os.environ, env, clear=True))
        self.approval = self.enterContext(patch.object(standby, "APPROVAL"))
        self.approval.exists.return_value = False
        self.host = self.enterContext(patch.object(standby, "pilot"))
        self.host.ROOT.name = standby.V1
        self.host.DEVICE.exists.return_value = False
        self.host.STORAGE.is_mount.return_value = False
        self.host.output.side_effect = ["test", "{}"]

    def test_closed_production_volume(self):
        standby.guard()

    def test_reject_release_or_report_approval(self):
        for key, value in (
            ("PILOT_RELEASES", "1.0:42"),
            ("PILOT_REPORTS", "approved"),
            ("PILOT_COMMIT", "other"),
        ):
            with (
                self.subTest(key=key),
                patch.dict(os.environ, {key: value}),
                self.assertRaises(ValueError),
            ):
                standby.guard()
        self.approval.exists.return_value = True
        with self.assertRaises(ValueError):
            standby.guard()

    def test_reject_open_volume(self):
        self.host.DEVICE.exists.return_value = True
        with self.assertRaises(ValueError):
            standby.guard()

    def test_reject_different_volume_and_public_main_node(self):
        for answers in (["other"], ["test", '{"AllowFunnel":{"host":true}}']):
            self.host.output.side_effect = answers
            with self.assertRaises(ValueError):
                standby.guard()

    def test_no_upstream_or_file_service(self):
        config = Path(__file__).with_name("standby.conf").read_text()
        self.assertIn("return 503;", config)
        self.assertIn("location / { return 404; }", config)
        self.assertNotRegex(config, r"\b(\w+_pass|root|alias|include|upstream)\b")


if __name__ == "__main__":
    unittest.main()
