"""Native CLI checks. Run through scripts/test-sdk-author.sh to build first."""
import json
from pathlib import Path
import subprocess
import unittest

CHECK = ".build/sdk-author/nap-sdk-check"
BASE = Path("examples/SDKAuthor/baseline.json")


class SDKAuthorTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(BASE.read_text())
        self.index, self.search = self.data["modules"]

    def check(self, status, data=None, baseline=BASE):
        cmd = [CHECK]
        if baseline:
            cmd += ["--baseline", baseline]
        payload = json.dumps(self.data) if data is None else data
        result = subprocess.run([*cmd, "-"], input=payload, text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, status, result.stderr)
        self.assertNotIn("neverEcho", result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_modules_list_and_sanitized_baseline(self):
        self.data.update(version=1, sessionId="neverEcho", requestId="neverEcho")
        self.data["modules"].reverse()
        self.search["fields"].reverse()
        self.assertEqual(self.check(0), {"matched": True, "changes": []})
        self.assertEqual(self.check(0, baseline=None), json.loads(BASE.read_text()))
        demo = BASE.with_name("module-demo.json")
        self.assertTrue(self.check(0, demo.read_text(), demo)["matched"])

    def test_invalid_sensitive_names_and_catalog(self):
        for changes in ({"fields": ["profile.access_Token"]}, {"id": "secret_key"}, {"fields": []},
                        {"version": "latest"}, {"fields": ["pending", "pending"]},
                        {"dependencies": ["index", "index"]}, {"dependencies": ["missing"]},
                        {"dependencies": ["search"]}, {"id": "index"}, {"value": "neverEcho"}):
            with self.subTest(changes=changes):
                data = json.dumps({"modules": [self.index, dict(self.search, **changes)]})
                self.assertEqual(self.check(2, data), {"error": "invalidCatalog"})
        self.index["dependencies"] = ["search"]
        self.check(2)

    def test_no_success_for_failed_or_malformed_input(self):
        for data in ("", "{", "{}", "[]", '{"error":"neverEcho"}', '{"modules":[]}',
                     json.dumps(dict(self.data, error="neverEcho")), " " * 1048577 + json.dumps(self.data)):
            self.assertEqual(self.check(2, data), {"error": "invalidCatalog"})

    def test_dependency_version_and_surface_drift(self):
        self.index["version"] = "2.0.1"
        self.search.update(fields=["queries", "busy"], dependencies=[])
        self.assertEqual(self.check(1), {"matched": False, "changes": [
            {"module": "index", "change": "version", "from": "2.0.0", "to": "2.0.1"},
            {"module": "search", "change": "fieldAdded", "name": "busy"},
            {"module": "search", "change": "fieldRemoved", "name": "pending"},
            {"module": "search", "change": "dependencyRemoved", "name": "index"}]})

    def test_changed_dependency(self):
        self.index["id"] = "storage"
        self.search["dependencies"] = ["storage"]
        changes = self.check(1)["changes"]
        self.assertEqual([row["change"] for row in changes],
                         ["moduleRemoved", "dependencyRemoved", "dependencyAdded", "moduleAdded"])


if __name__ == "__main__":
    unittest.main()
