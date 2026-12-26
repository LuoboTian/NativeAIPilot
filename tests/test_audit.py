"""Offline tests for the host-only QA runner."""
from argparse import Namespace
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "nap"))
import audit


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.steps = [{"name": "start", "expect": {"ok": False, "counter": 1}},
                      {"name": "next", "expect": {"phase": "ready"}}]

    def test_reject_invalid_later_steps_before_launch(self):
        with tempfile.TemporaryDirectory() as folder:
            spec = Path(folder, "steps.json")
            for update in ({"name": "bad\n"}, {"expect": {"x": -1}}, {"expect": {"x": 1.0}},
                           {"expect": {"x..y": None}}, {"cmd": "ignored"}, {"timeoutMs": True},
                           {"stableMs": 3000}, {"expect": {"a": "two words"}}):
                spec.write_text(json.dumps([self.steps[0], dict(self.steps[1], **update)]))
                with self.assertRaises(ValueError):
                    audit.load_steps(spec)
            spec.write_text('[{"name":"first","expect":{"a":false,"a":true}}]')
            with self.assertRaises(ValueError):
                audit.load_steps(spec)

    @patch.object(audit, "verify")
    def test_rounds(self, verify):
        verify.return_value = {"verified": True, "raw": "secret"}
        report = audit.run(Namespace(rounds=2), self.steps, {})
        ids = [call.args[1]["DEVICECTL_CHILD_NAP_QA_ROUND"] for call in verify.call_args_list]
        self.assertEqual(len(ids), 4)
        self.assertEqual(ids[0], ids[1])
        self.assertNotEqual(ids[1], ids[2])
        self.assertTrue(report["passed"])
        for hidden in [*ids, "secret", "counter", "phase", "ready"]:
            self.assertNotIn(hidden, json.dumps(report))

    @patch.object(audit, "verify")
    def test_stop_on_first_failure_and_redact(self, verify):
        verify.return_value = {"error": "stateMismatch", "failed": [
            {"field": "counter", "reason": "wrongType", "value": "secret"}]}
        report = audit.run(Namespace(rounds=10), self.steps, {})
        self.assertEqual(verify.call_count, 1)
        self.assertFalse(report["passed"])
        self.assertEqual(report["checks"][0]["failed"], [{"fieldIndex": 2, "reason": "wrongType"}])
        for hidden in ["secret", "counter", "start"]:
            self.assertNotIn(hidden, json.dumps(report))

    @patch.object(audit, "verify")
    def test_unknown_error(self, verify):
        verify.return_value = {"error": "secret"}
        report = audit.run(Namespace(rounds=1), self.steps, {})
        self.assertEqual(report["checks"][0]["error"], "readFailed")
        self.assertNotIn("secret", json.dumps(report))


if __name__ == "__main__":
    unittest.main()
