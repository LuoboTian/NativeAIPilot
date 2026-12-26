"""Check JUnit outcomes against the installed synthetic AgentDemo on one wired iPhone."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import time
from unittest.mock import patch
import xml.etree.ElementTree as ET

import agent

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "nap"))
import audit


def check(device, folder, mode, flags, scenario, expected):
    steps = json.loads(Path(f"tests/audit/{mode}.json").read_text())
    if scenario == "mismatch":
        steps[0].update(expect={"cart.source": "wrong"}, timeoutMs=300, stableMs=0)
    if scenario == "offline":
        steps[0].update(stableMs=4000, timeoutMs=7000)
    base = folder / f"{mode}-{scenario}"
    spec, xml = base.with_suffix(".json"), base.with_suffix(".xml")
    spec.write_text(json.dumps(steps))
    argv = ["audit", "--nap", agent.NAP, "--device", device, "--bundle", agent.BUNDLE,
            "--spec", str(spec), "--junit", str(xml)]
    if scenario == "skip":
        argv.append("--skip")

    # Intercept only the point of dispatch. Run the real CLI and revoke the
    # exact session being verified, using the runner's private host directory.
    run = sp.run
    revoked = False

    def dispatch(cmd, **kw):
        nonlocal revoked
        if scenario != "offline" or cmd[1] != "state.verify":
            return run(cmd, **kw)
        target = json.loads(cmd[2])["target"]
        with ThreadPoolExecutor(max_workers=1) as pool:
            pending = pool.submit(run, cmd, **kw)
            time.sleep(.5)
            assert not pending.done()
            reply = run([agent.NAP, "revoke", json.dumps({"target": target})], env=kw["env"],
                        capture_output=True, timeout=5, check=True)
            revoked = json.loads(reply.stdout).get("revoked") == target
            return pending.result()

    output = StringIO()
    with patch.object(sys, "argv", argv), patch.dict(os.environ, flags), \
            patch.object(audit.sp, "run", dispatch), redirect_stdout(output):
        code = audit.main()
    assert revoked == (scenario == "offline")
    if revoked:
        assert json.loads(output.getvalue())["checks"][0]["error"] == "offline"
    suite = ET.parse(xml).getroot()
    assert len(suite) == 2 and xml.stat().st_mode & 0o777 == 0o600
    counts = tuple(int(suite.get(k)) for k in ("failures", "errors", "skipped"))
    assert (code, *counts) == expected, (mode, scenario, code, counts)
    assert not any(s in xml.read_text() for s in (device, "cart.", "wrong", "objective-c", "fixture"))
    print("PASS", mode, scenario, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    args = parser.parse_args()
    if not __debug__:
        parser.error("Enable assertions")
    with tempfile.TemporaryDirectory() as folder:
        for mode, flags in [("swift", {"DEVICECTL_CHILD_NAP_OBSERVE": "1"}),
                            ("objc", {"DEVICECTL_CHILD_NAP_OBJC": "observe"})]:
            for scenario, expected in [("offline", (2, 0, 1, 1)), ("pass", (0, 0, 0, 0)),
                                       ("mismatch", (1, 1, 0, 1)), ("skip", (0, 0, 0, 2))]:
                check(args.device, Path(folder), mode, flags, scenario, expected)
