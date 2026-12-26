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


class ContractTests(unittest.TestCase):
    baseline = BASE.with_name("baseline.contract.json")

    def setUp(self):
        self.contract = json.loads(self.baseline.read_text())
        self.index, self.search = self.contract["modules"]
        self.objects = self.contract["objects"]
        shared = {"version": 1, "sessionId": "neverEchoSession"}
        self.catalog = dict(shared, modules=self.contract["modules"], requestId="neverEchoList")
        self.runtime = dict(shared, objects=self.objects, requestId="neverEchoInspect")
        self.pair = {"catalog": self.catalog, "runtime": self.runtime}

    def check(self, status, data=None, baseline=baseline):
        cmd = [CHECK, "--contract"]
        if baseline:
            cmd.extend(["--baseline", baseline])
        result = subprocess.run([*cmd, "-"], input=json.dumps(self.pair if data is None else data),
                                text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, status, result.stderr)
        self.assertNotIn("neverEcho", result.stdout + result.stderr)
        report = json.loads(result.stdout)
        if status == 2:
            self.assertEqual(set(report), {"error"})
        elif baseline:
            self.assertEqual(report["matched"], not report["changes"])
            for change in report["changes"]:
                self.assertTrue(change["action"])
                self.assertIn(change["severity"], ("compatible", "review", "breaking"))
        return report

    def test_capture_and_compare_versions(self):
        self.catalog["modules"].reverse()
        self.search["fields"].reverse()
        generated = self.check(0, baseline=None)
        self.assertEqual(generated, json.loads(self.baseline.read_text()))
        self.assertEqual(self.check(0, generated), {"compatibility": "compatible", "changes": [], "matched": True})
        self.check(0)
        demo = BASE.with_name("module-demo.contract.json")
        self.check(0, data=json.loads(demo.read_text()), baseline=demo)
        self.assertEqual(self.check(2, baseline=BASE)["error"], "invalidContract")
        self.check(2, self.catalog)
        for invalid in (True, 0, 1.0, "1", 2):
            self.check(2, dict(generated, schemaVersion=invalid))
        self.check(2, dict(generated, sessionId="neverEcho"))

    def test_session_and_errors(self):
        for changes, reason in (({"sessionId": "neverEchoOther"}, "sessionMismatch"),
                                ({"sessionId": ""}, "sessionMismatch"),
                                ({"version": 2}, "unsupportedSchema"),
                                ({"limited": ["search"]}, "incompleteObservation"),
                                ({"error": "neverEcho"}, "unavailable"),
                                ({"state": {"queries": "neverEcho"}}, "invalidContract")):
            with self.subTest(reason=reason):
                pair = dict(self.pair, runtime=dict(self.runtime, **changes))
                self.assertEqual(self.check(2, pair)["error"], reason)
        self.catalog.pop("sessionId")
        self.runtime.pop("sessionId")
        self.check(2)

    def test_incomplete_and_hidden(self):
        self.objects["search"].pop("queries")
        self.check(2)
        self.objects["search"]["queries"] = "number"
        self.objects["search"]["neverEcho"] = "boolean"
        self.check(2)
        self.search["fields"].append("neverEcho.access_token")
        self.objects["search"] = {"pending": "boolean", "queries": "number", "neverEcho.access_token": "string"}
        self.check(2)
        self.search["fields"].pop()
        self.objects["search"].pop("neverEcho.access_token")
        self.objects["neverEcho"] = {}
        self.check(2)
        self.objects.pop("neverEcho")
        self.search["version"] = "1.0+secret-neverEcho"
        self.check(2)
        self.search["version"] = "1.0.0"
        del self.objects["index"]
        self.check(2)

    def test_unknown_or_value_instead_of_type(self):
        for invalid in ("null", "neverEcho", 0, True, None, [], {"value": "neverEcho"}):
            self.objects["index"]["documents"] = invalid
            self.check(2)
            self.check(2, self.contract, baseline=None)

    def test_change_severity(self):
        self.index["version"] = "2.0.1"
        self.search["dependencies"].clear()
        report = self.check(1)
        self.assertEqual(report["compatibility"], "review")
        self.assertEqual([c["change"] for c in report["changes"]], ["version", "dependencyRemoved"])
        self.objects["index"]["documents"] = "enum"
        self.objects["search"]["pending"] = "string"
        report = self.check(1)
        self.assertEqual(report["compatibility"], "breaking")
        changed = [row for row in report["changes"] if row["change"] == "fieldType"]
        self.assertEqual([(row["name"], row["from"], row["to"]) for row in changed],
                         [("documents", "number", "enum"), ("pending", "boolean", "string")])

    def test_redacted_removals(self):
        self.search["dependencies"].clear()
        self.search["fields"].remove("queries")
        self.objects["search"].pop("queries")
        self.catalog["modules"].remove(self.index)
        self.objects.pop("index")
        report = self.check(1)
        self.assertEqual(report["compatibility"], "breaking")
        self.assertNotIn('"index"', json.dumps(report))
        self.assertNotIn('"queries"', json.dumps(report))
        changes = report["changes"]
        self.assertEqual([c["change"] for c in changes], ["moduleRemoved", "fieldRemoved", "dependencyRemoved"])
        self.assertEqual(changes[0]["baselineModule"], "1")
        self.assertEqual(changes[1]["baselineMember"], "2")

    def test_additions(self):
        self.search["fields"].append("busy")
        self.objects["search"]["busy"] = "boolean"
        self.catalog["modules"].append({"id": "extra", "version": "1", "dependencies": [], "fields": ["x"]})
        self.objects["extra"] = {"x": "number"}
        report = self.check(0)
        self.assertEqual(report["compatibility"], "compatible")
        self.assertEqual([c["change"] for c in report["changes"]], ["moduleAdded", "fieldAdded"])
        self.search["dependencies"].append("extra")
        self.assertEqual(self.check(1)["compatibility"], "review")


if __name__ == "__main__":
    unittest.main()
