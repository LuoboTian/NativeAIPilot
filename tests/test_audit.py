"""Offline tests for the host-only QA runner."""
from argparse import Namespace
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "nap"))
import audit
import module_device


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


class JUnitTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        spec = self.folder / "privateName.json"
        spec.write_text(json.dumps([{"name": "privateName", "expect": {"privateField": "privateValue"}}] * 2))
        self.spec = ["--spec", str(spec), "--bundle", "org.privateBundle"]

    def invoke(self, runner, filename, status, *args):
        path = self.folder / filename
        argv = ["runner", "--device", "privateDevice", "--junit", str(path), *args]
        log = StringIO()
        with patch.object(sys, "argv", argv), redirect_stdout(log), redirect_stderr(log):
            self.assertEqual(runner.main(), status)
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("private", path.read_text() + log.getvalue())
        suite = ET.parse(path).getroot()
        self.assertEqual(suite.tag, "testsuite")
        self.assertEqual(int(suite.get("tests")), len(suite.findall("testcase")))
        for attr, tag in (("failures", "failure"), ("errors", "error"), ("skipped", "skipped")):
            self.assertEqual(int(suite.get(attr)), len(suite.findall("testcase/" + tag)))
        return suite

    def test_audit_cases_and_exit_codes(self):
        for index, (result, status, tag) in enumerate([
                ({"verified": True}, 0, None),
                ({"error": "stateMismatch", "failed": [{"field": "privateField", "reason": "wrongType",
                                                       "value": "privateValue"}]}, 1, "failure"),
                ({"error": "offline", "sessionId": "privateSession"}, 2, "error")]):
            def run(args, steps):
                return audit.run(args, steps, {})
            with patch.object(audit, "execute", run), patch.object(audit, "verify") as verify:
                verify.side_effect = [{"verified": True}, result] * 2
                suite = self.invoke(audit, f"audit-{index}.xml", status, *self.spec, "--rounds", "2")
                self.assertEqual(verify.call_count, 2 if tag else 4)
            self.assertEqual([x.get("name") for x in suite], [
                "round-1.step-1", "round-1.step-2", "round-2.step-1", "round-2.step-2"])
            if tag:
                self.assertIsNotNone(suite[1].find(tag))
                self.assertEqual(suite.get("skipped"), "2")
            else:
                self.assertTrue(all(not len(case) for case in suite))

    def test_module_cases_and_exit_codes(self):
        for status, error, tag in [(0, None, None), (1, AssertionError("privateValue"), "failure"),
                                   (2, ConnectionError("privateSession"), "error")]:
            def execute(args, results):
                results.record()
                if error:
                    raise error
                results.record()
            with patch.object(module_device, "execute", execute):
                suite = self.invoke(module_device, f"module-{status}.xml", status)
            self.assertEqual([c.get("classname") for c in suite],
                             ["ModuleDemo.swift", "ModuleDemo.objc", "ModuleDemo.limited"])
            if tag:
                self.assertIsNotNone(suite[1].find(tag))
                self.assertIsNotNone(suite[2].find("skipped"))
            else:
                self.assertTrue(all(not len(case) for case in suite))

    def test_skip_and_refuse_overwrite_before_launch(self):
        for runner, extra, total in [(audit, self.spec, 4), (module_device, [], 5)]:
            path = self.folder / (runner.__name__ + ".xml")
            argv = ["runner", "--junit", str(path), "--rounds", "2", "--skip", *extra]
            with patch.object(runner, "execute") as execute, patch.object(sys, "argv", argv), \
                    redirect_stdout(StringIO()), redirect_stderr(StringIO()):
                self.assertEqual(runner.main(), 0)
                first = path.read_bytes()
                self.assertEqual(ET.fromstring(first).get("skipped"), str(total))
                with self.assertRaises(SystemExit) as caught:
                    runner.main()
                self.assertEqual(caught.exception.code, 2)
                self.assertEqual(first, path.read_bytes())
                execute.assert_not_called()

    def test_host_failure_before_first_step_is_an_error(self):
        with patch.object(audit, "execute", side_effect=OSError("privateConnection")):
            suite = self.invoke(audit, "startup.xml", 2, *self.spec)
        self.assertIsNotNone(suite[0].find("error"))
        self.assertIsNotNone(suite[1].find("skipped"))

    def test_module_state_read_disconnect(self):
        with patch.object(module_device.qa, "tool", return_value={"error": "offline"}):
            with self.assertRaises(ConnectionError):
                module_device.check("privateSession", {})


if __name__ == "__main__":
    unittest.main()
