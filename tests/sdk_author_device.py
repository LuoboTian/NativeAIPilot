"""Compare installed QA declarations against reviewed catalogs; never persist device envelopes."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

import agent as qa
from module_device import session


def check_contract(catalog, inventory, reference, reduced):
    """Check the live pair, then corrupt local copies to exercise rejection paths."""
    sid = catalog["sessionId"]
    assert sid == inventory["sessionId"]
    baseline = "examples/SDKAuthor/" + reference.replace(".json", ".contract.json")
    pair = {"catalog": catalog, "runtime": inventory}

    def run(data, expected, compare=True, against=baseline):
        cmd = [".build/sdk-author/nap-sdk-check", "--contract"]
        if compare:
            cmd += ["--baseline", str(against)]
        result = sp.run([*cmd, "-"], input=json.dumps(data), text=True, capture_output=True, timeout=8)
        assert result.returncode == expected, "unexpected contract result"
        output = result.stdout + result.stderr
        assert all(reply[key] not in output for reply in pair.values() for key in ("sessionId", "requestId"))
        if reduced:
            assert all(hidden not in output for hidden in ('"account"', '"network"', '"cache"', '"requests"', '"hits"'))
        return json.loads(result.stdout)

    current = run(pair, 0, compare=False)
    assert current["objects"] == inventory["objects"]
    report = run(pair, int(reduced))
    if reduced:
        assert report["compatibility"] == "breaking"
        assert sum(c["change"] == "moduleRemoved" for c in report["changes"]) == 3
    else:
        assert report == {"compatibility": "compatible", "matched": True, "changes": []}
        assert run(current, 0) == report
        # Reuse untouched device replies against a hypothetical older API.
        # Each pair contains both a Swift and an Objective-C declaration.
        older = deepcopy(current)
        selected = [("index", "documents"), ("search", "pending")] if "index" in current["objects"] else [
            ("network", "requests"), ("player", "playing")]
        for module, field in selected:
            older["objects"][module][field] = "string"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "older.contract.json")
            path.write_text(json.dumps(older))
            rejected = run(pair, 1, against=path)
        assert rejected["compatibility"] == "breaking"
        assert [(d["module"], d["name"], d["to"]) for d in rejected["changes"]
                if d["change"] == "fieldType" and d["action"]] == [
                    (m, f, current["objects"][m][f]) for m, f in selected]
    # A different session must not complete a partial type inventory.
    changed = deepcopy(pair)
    changed["runtime"]["sessionId"] = "mismatched"
    assert run(changed, 2)["error"] == "sessionMismatch"
    changed = deepcopy(pair)
    field = "pending" if "search" in current["objects"] else "playing"
    key = "search" if field == "pending" else "player"
    changed["runtime"]["objects"][key][field] = "null"
    assert run(changed, 2)["error"] == "unknownType"
    changed["runtime"]["objects"][key][field] = "number"
    assert any(c["change"] == "fieldType" and c["severity"] == "breaking"
               for c in run(changed, 1)["changes"])


def check(device, mode, reference, expected):
    with session(device, mode) as sid:
        catalog = qa.cli("modules.list", target=sid)
        result = sp.run([".build/sdk-author/nap-sdk-check", "--baseline", "examples/SDKAuthor/" + reference, "-"],
                        input=json.dumps(catalog), text=True, capture_output=True, timeout=8)
        assert result.returncode == expected, "catalog comparison did not match expectation"
        diff = json.loads(result.stdout)
        if expected == 0:
            assert diff == {"changes": [], "matched": True}
        else:
            removed = {c["module"] for c in diff["changes"] if c["change"] == "moduleRemoved"}
            assert removed == {"account", "cache", "network"}
        check_contract(catalog, qa.cli("runtime.inspect", target=sid), reference, bool(expected))
        if mode == "author":
            state = qa.cli("state.snapshot", target=sid)["state"]
            assert state == {"search.queries": 1, "search.pending": False, "index.documents": 12}
            assert qa.cli("runtime.read", target=sid, objectId="index", property="secret")["error"] == "unavailableProperty"
            assert qa.cli("ui.tree", target=sid)["error"] == "denied"
    print("PASS", mode, "catalog and typed contract", "matched" if expected == 0 else "detected reduced scope")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    args = parser.parse_args()
    if not __debug__:
        parser.error("Enable assertions")
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"])
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            check(args.device, "author", "baseline.json", 0)
            for mode in ("swift", "objc", "limited"):
                check(args.device, mode, "module-demo.json", int(mode == "limited"))
        finally:
            host.terminate()
            host.wait()
