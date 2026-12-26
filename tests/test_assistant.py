"""Offline checks of AssistantDemo reporting. These never connect to a phone."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4
import xml.etree.ElementTree as ET

import assistant_device as demo
import assistant_system as manual


class AssistantTests(unittest.TestCase):
    def test_reports(self):
        for error, status in [(None, 0), (AssertionError, 1), (ConnectionError, 2)]:
            with self.subTest(status=status), tempfile.TemporaryDirectory() as folder:
                path = Path(folder, "demo.xml")
                args = ["test", "--junit", str(path)]
                args += ["--device", str(uuid4())] if status else ["--skip"]
                with patch.object(sys, "argv", args), patch.object(demo, "execute", side_effect=error) as run, \
                        redirect_stderr(StringIO()):
                    self.assertEqual(demo.main(), status)
                    self.assertEqual(run.call_count, int(bool(status)))
                    with self.assertRaises(SystemExit):
                        demo.main()
                    self.assertEqual(run.call_count, int(bool(status)))
                root = ET.parse(path).getroot()
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
                self.assertEqual(root.get("tests"), "20")
                self.assertEqual(root.get("skipped"), "19" if status else "20")
                self.assertEqual(root.get("failures"), "1" if status == 1 else "0")
                self.assertEqual(root.get("errors"), "1" if status == 2 else "0")

    def verify(self, mode, counts):
        argv = ["probe", mode, "--device", str(uuid4()), "--check", str(uuid4())]
        with patch.object(sys, "argv", argv), patch.object(manual, "proof", return_value=counts), \
                redirect_stdout(StringIO()):
            manual.main()

    def test_requires_both_languages_in_the_requested_mode(self):
        for mode, keys in manual.REQUIRED.items():
            complete = dict.fromkeys(keys | {"started"}, 1)
            self.verify(mode, complete)
            for key in complete:
                with self.assertRaises(SystemExit):
                    self.verify(mode, {k: v for k, v in complete.items() if k != key})
            other = "system" if mode == "lock" else "lock"
            with self.assertRaises(SystemExit):
                self.verify(other, complete)
            for bad in ("unexpectedAccess", "unexpectedFailure", "failed", "noLockSignal"):
                with self.assertRaises(SystemExit):
                    self.verify(mode, {**complete, bad: 1})


if __name__ == "__main__":
    unittest.main()
