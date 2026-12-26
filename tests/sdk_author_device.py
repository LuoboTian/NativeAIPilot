"""Compare installed QA declarations against reviewed catalogs; never persist device envelopes."""
import argparse
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

import agent as qa
from module_device import session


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
        if mode == "author":
            state = qa.cli("state.snapshot", target=sid)["state"]
            assert state == {"search.queries": 1, "search.pending": False, "index.documents": 12}
            assert qa.cli("runtime.read", target=sid, objectId="index", property="secret")["error"] == "unavailableProperty"
            assert qa.cli("ui.tree", target=sid)["error"] == "denied"
    print("PASS", mode, "catalog", "matched" if expected == 0 else "detected reduced scope")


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
