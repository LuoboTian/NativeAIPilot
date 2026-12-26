"""Exercise only the installed synthetic ModuleDemo on one explicitly paired iPhone."""
import argparse
import json
import os
from pathlib import Path
import select
import subprocess as sp
import sys
import tempfile
from contextlib import contextmanager

import agent as qa

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "nap"))
import nap_junit


BUNDLE = "org.nativeaipilot.ModuleDemo"
GRAPH = {
    "account": ("1.0.0", [], ["generation"]),
    "network": ("2.1.0", ["account"], ["generation", "requests"]),
    "cache": ("1.2.0", ["network"], ["generation", "hits"]),
    "feed": ("3.0.0", ["cache", "network"], ["generation"]),
    "player": ("1.8.0", ["feed"], ["generation", "playing"]),
}


@contextmanager
def session(device, mode):
    with sp.Popen([sys.executable, "tools/nap/device.py", "--device", device, "--bundle", BUNDLE,
                   "--nap", qa.NAP], stdout=sp.PIPE, stderr=sp.DEVNULL, text=True,
                  env={**os.environ, "DEVICECTL_CHILD_NAP_MODULE_MODE": mode}) as bridge:
        sid = None
        try:
            if not select.select([bridge.stdout], [], [], 35)[0]:
                raise TimeoutError("ModuleDemo did not open a QA session")
            sid = bridge.stdout.readline().strip()
            if not sid:
                raise ConnectionError
            qa.wait_for(lambda: qa.cli("capabilities.list", target=sid).get("activeWindows") == 1)
            try:
                yield sid
            except (AssertionError, KeyError):
                # A lost reply may surface as a missing field or a failed expectation.
                # Probe the connection once, without reissuing the action.
                if bridge.poll() is not None or qa.cli("capabilities.list", target=sid).get("error") in (
                    "offline", "hostUnavailable", "inactive", "ambiguousWindow", "busy"
                ):
                    raise ConnectionError from None
                raise
        finally:
            try:
                if sid:
                    revoked = qa.cli("revoke", target=sid)
                    status = bridge.wait(timeout=8)
            finally:
                if bridge.poll() is None:
                    bridge.terminate()
        if status != 0 or revoked.get("revoked") != sid:
            raise ConnectionError
        assert qa.cli("modules.list", target=sid)["error"] == "offline"


def verify_catalog(sid, visible):
    assert "modules.list" in qa.tool("capabilities.list", target=sid)["methods"]
    assert qa.cli("modules.list", target="device")["error"] == "sessionRequired"
    expected = [dict(id=name, version=version, dependencies=[dep for dep in deps if dep in visible], fields=fields)
                for name, (version, deps, fields) in sorted(GRAPH.items()) if name in visible]
    for via in (qa.tool, qa.cli):
        result = via("modules.list", target=sid)
        assert result.get("modules") == expected, result.get("error", "unexpected catalog")
    inventory = qa.tool("runtime.inspect", target=sid)["objects"]
    assert {key: sorted(fields) for key, fields in inventory.items()} == {m["id"]: m["fields"] for m in expected}


def state(current, content, requests, hits):
    return {"account.generation": current, "network.generation": current, "network.requests": requests,
            "cache.generation": content, "cache.hits": hits, "feed.generation": content,
            "player.generation": content, "player.playing": True}


def check(sid, expected):
    result = qa.tool("state.verify", target=sid, expect=expected, stableMs=100)
    if result.get("error") in ("offline", "hostUnavailable", "readTimeout", "busy", "inactive", "ambiguousWindow"):
        raise ConnectionError
    assert result.get("verified"), result.get("error")
    snapshot = qa.cli("state.snapshot", target=sid)
    assert snapshot.get("state") == expected, "unexpected joint snapshot"
    return snapshot


def workflow(sid, rounds, results):
    verify_catalog(sid, set(GRAPH))
    assert qa.cli("runtime.read", target=sid, objectId="network", property="private")["error"] == "unavailableProperty"
    qa.wait_for(lambda: len(qa.cli("ui.tree", target=sid).get("nodes", [])) == 5)
    check(sid, state(1, 1, 1, 0))
    for number in range(rounds):
        qa.click(sid, "switchAccount")
        before = check(sid, state(2, 2, 2, 0))
        fault = dict(when="全部同步", action="ui.click", nodeId="simulateStaleCache", expect="缓存未同步")
        result = qa.tool("ui.batch", target=sid, steps=[fault])
        assert result.get("verified"), result
        stale = check(sid, state(3, 2, 2, 1))
        assert qa.compare(sid, before, stale)["changed"] == [
            "account.generation", "cache.hits", "network.generation"]
        repair = dict(when="缓存未同步", action="ui.click", nodeId="repair", expect="全部同步")
        result = qa.cli("agent.run", target=sid, steps=[repair], goal="全部同步")
        assert result.get("completed") == [0], result
        restored = check(sid, state(3, 3, 3, 1))
        assert qa.compare(sid, stale, restored, qa.tool)["changed"] == [
            "cache.generation", "feed.generation", "network.requests", "player.generation"]
        assert qa.tool("agent.run", target=sid, steps=[repair], goal="全部同步")["completed"] == []
        assert qa.cli("runtime.read", target=sid, objectId="network", property="requests")["value"] == 3
        qa.click(sid, "reset", qa.tool)
        check(sid, state(1, 1, 1, 0))
        if number + 1 < rounds:
            results.record()  # The last round includes session teardown.


def execute(args, results):
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"], stderr=sp.DEVNULL)
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            with sp.Popen([qa.NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.DEVNULL, text=True) as qa.mcp:
                try:
                    qa.rpc("initialize", protocolVersion="2025-06-18")
                    assert "modules.list" in {t["name"] for t in qa.rpc("tools/list")["result"]["tools"]}
                    for mode in ("swift", "objc"):
                        with session(args.device, mode) as sid:
                            workflow(sid, args.rounds, results)
                        results.record()
                        print("PASS", mode, args.rounds, "rounds, discovery, fault, repair, no replay, reset", flush=True)
                    with session(args.device, "limited") as sid:
                        verify_catalog(sid, {"feed", "player"})
                        assert set(qa.cli("state.read", target=sid)["state"]) == {
                            "feed.generation", "player.generation", "player.playing"}
                        assert qa.cli("runtime.read", target=sid, objectId="network",
                                      property="requests")["error"] == "unavailableProperty"
                        assert qa.cli("ui.tree", target=sid)["error"] == "denied"
                    print("PASS filtered fields, hidden modules and dependencies, read-only, revoke")
                finally:
                    qa.mcp.terminate()
        finally:
            host.terminate()
            host.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device")
    parser.add_argument("--rounds", type=int, default=1)
    nap_junit.options(parser)
    args = parser.parse_args()
    if not __debug__ or not 1 <= args.rounds <= 100:
        parser.error("Enable assertions and use 1 to 100 rounds")
    if args.skip and not args.junit:
        parser.error("--skip requires --junit")
    if not args.device and not args.skip:
        parser.error("--device is required to run")

    plan = [(mode, r, 1) for mode in ("swift", "objc") for r in range(1, args.rounds + 1)]
    results = nap_junit.Results("ModuleDemo", plan + [("limited", 1, 1)])
    try:
        with nap_junit.private_output(args.junit) as xml:
            if not args.skip:
                try:
                    execute(args, results)
                    results.record()  # Limited read-only session, including teardown.
                except (AssertionError, KeyError):
                    print("FAIL module assertion", file=sys.stderr)
                    results.record("failure")
                except (OSError, sp.SubprocessError, ValueError):
                    print("ERROR module infrastructure", file=sys.stderr)
                    results.record("error")
            return results.finish(xml, args.skip)
    except OSError:
        parser.error("Cannot create a new report")


if __name__ == "__main__":
    sys.exit(main())
