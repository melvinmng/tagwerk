import runpy
import unittest
from pathlib import Path

plan = runpy.run_path(str(Path(__file__).resolve().parents[1] / "testflight-external.py"))["plan"]


class ExternalReleaseTests(unittest.TestCase):
    def setUp(self):
        self.target = dict(version="1.0", build=3)
        self.rows = [dict(version="1.0", build=2, status="Testing", groups=["Tagwerk Friends & Family"]),
                     dict(self.target, status="Ready to Submit", groups=["Tagwerk intern"])]

    def test_pending_or_unknown_blocks_every_write(self):
        for state in ("In Review", "Waiting for Review", "Unknown"):
            self.rows[0]["status"] = state
            with self.assertRaises(ValueError):
                plan(self.target, self.rows, ["friends"])

    def test_groups_and_notification(self):
        result = plan(self.target, self.rows, ["friends", "beta"])
        self.assertEqual(result["add"], ["Tagwerk Beta", "Tagwerk Friends & Family"])
        self.assertTrue(result["notify"] and result["submit_if_requested"])

    def test_existing_assignment_does_not_resubmit(self):
        self.rows[1].update(status="Testing", groups=["Tagwerk Beta"])
        result = plan(self.target, self.rows, ["beta"])
        self.assertFalse(result["add"] or result["submit_if_requested"])

    def test_reject_ambiguous_or_unapproved_scope(self):
        for groups in ([], ["internal"], ["other"]):
            with self.assertRaises(ValueError):
                plan(self.target, self.rows, groups)
        self.rows[1]["groups"].append("Tagwerk Beta")
        with self.assertRaises(ValueError):
            plan(self.target, self.rows, ["friends"])
        with self.assertRaises(ValueError):
            plan(self.target, self.rows[:1], ["friends"])
        self.rows[0]["version"] = "1.1"
        with self.assertRaises(ValueError):
            plan(self.target, self.rows, ["beta"])

    def test_claim_consumes_blocked_and_expired_requests(self):
        import io
        import json
        import sys
        import tempfile
        from unittest.mock import patch

        main = plan.__globals__["main"]
        with tempfile.TemporaryDirectory() as directory, patch.dict(main.__globals__, {
            "ROOT": Path(directory), "receipt": lambda number: self.target
        }), patch.object(sys, "argv", ["tool", "claim", "3", "--groups", "beta"]):
            request = Path(directory) / "external-request.json"
            for expiry, status in [(0, "Testing"), (9999999999, "In Review")]:
                self.rows[0]["status"] = status
                request.write_text(json.dumps(dict(target=self.target, groups=["beta"], expires=expiry)))
                with patch.object(sys, "stdin", io.StringIO(json.dumps(self.rows))), self.assertRaises(ValueError):
                    main()
                self.assertFalse(request.exists())
