"""Check the installed synthetic AssistantDemo on a paired iPhone. No Siri or system dispatch."""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import select
import subprocess as sp
import sys
import tempfile
from uuid import UUID

import agent as qa

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "nap"))
import nap_junit
from audit import stop


BUNDLE = "org.nativeaipilot.AssistantDemo"
MODES = ("swift", "objc")
STEPS = ("privacy", "clarification", "invalid", "cancellation", "today", "tomorrow",
         "service error", "identity change", "permission loss", "in-app perform and revoke")
TRANSPORT_ERRORS = {"offline", "hostUnavailable", "inactive", "ambiguousWindow", "readTimeout", "busy"}


@contextmanager
def session(device, mode):
    env = os.environ.copy()
    env.pop("DEVICECTL_CHILD_NAP_STUDIO_PROBE", None)
    env.pop("DEVICECTL_CHILD_NAP_STUDIO_RUN", None)
    if mode:
        env["DEVICECTL_CHILD_NAP_STUDIO_MODE"] = mode
    else:
        env.pop("DEVICECTL_CHILD_NAP_STUDIO_MODE", None)
    with sp.Popen([sys.executable, "tools/nap/device.py", "--device", device,
                   "--bundle", BUNDLE, "--nap", qa.NAP], env=env,
                  stdout=sp.PIPE, stderr=sp.DEVNULL, text=True) as bridge:
        sid = None
        try:
            if not select.select([bridge.stdout], [], [], 35)[0]:
                raise TimeoutError
            sid = str(UUID(bridge.stdout.readline(64).strip()))
            qa.wait_for(lambda: qa.cli("capabilities.list", target=sid).get("activeWindows") == 1)
            try:
                yield sid
            except (AssertionError, KeyError):
                if bridge.poll() is not None or qa.cli("capabilities.list", target=sid).get("error") in TRANSPORT_ERRORS:
                    raise ConnectionError from None
                raise
        finally:
            try:
                if sid:
                    if qa.cli("revoke", target=sid).get("revoked") != sid or bridge.wait(timeout=8) != 0:
                        raise ConnectionError
            finally:
                stop(bridge)
        assert qa.tool("state.read", target=sid).get("error") == "offline"


def workflow(sid, mode, results):
    generation, allowed = 1, True

    def check(phase, calls, day=None):
        expected = dict(objc=mode == "objc", allowed=allowed, phase=phase, calls=calls, generation=generation)
        if day:
            expected["day"] = day
        # Wait for async provider and intent callbacks, then independently check the full allowlist.
        reply = qa.tool("state.verify", target=sid, expect=expected, stableMs=100, timeoutMs=5000)
        if reply.get("error") in TRANSPORT_ERRORS:
            raise ConnectionError
        assert reply.get("verified") and set(reply) == {"verified", "elapsedMs", "samples"}
        state = qa.cli("state.read", target=sid)["state"]
        assert set(state) == expected.keys() | {"day"}
        assert state["day"] in ("", "today", "tomorrow")
        if day == "":
            assert state["day"] == ""
        assert all(type(state[k]) is type(v) and state[k] == v for k, v in expected.items())

    def click(node, phase, calls, day=None, via=qa.cli):
        # qa.click verifies a second dispatch using the consumed snapshot is rejected.
        qa.click(sid, node, via)
        check(phase, calls, day)

    def invalidate(node, phase):
        saved = qa.tool("ui.tree", target=sid)
        assert any(n["nodeId"] == "approve" and n["enabled"] for n in saved["nodes"])
        click(node, phase, 3, via=qa.tool)
        stale = qa.tool("ui.click", target=sid, snapshotId=saved["snapshotId"], nodeId="approve")
        assert stale.get("error") == "staleSnapshot"
        check(phase, 3)

    methods = set(qa.tool("capabilities.list", target=sid)["methods"])
    assert {"state.read", "ui.tree", "ui.click"} <= methods
    assert not {"ui.screenshot", "runtime.inspect", "runtime.read", "ui.input"} & methods
    assert qa.cli("runtime.inspect", target=sid).get("error") == "denied"
    tree = qa.cli("ui.tree", target=sid)
    capture = qa.cli("ui.screenshot", target=sid, snapshotId=tree["snapshotId"])
    assert capture.get("error") == "denied" and "png" not in capture
    check("idle", 0, "")
    results.record()

    click("askMissing", "clarify", 0)
    click("askToday", "review", 0, "today")
    click("reject", "cancelled", 0, via=qa.tool)
    results.record()

    click("askUnsupported", "unsupported", 0, via=qa.tool)
    click("askInvalid", "failed", 0)
    results.record()

    click("askTomorrow", "review", 0, "tomorrow")
    click("cancel", "cancelled", 0)
    results.record()

    click("askToday", "review", 0, "today", qa.tool)
    click("approve", "success", 1, "today")
    results.record()
    click("askTomorrow", "review", 1, "tomorrow")
    click("approve", "success", 2, "tomorrow", qa.tool)
    results.record()

    click("askError", "review", 2, "today")
    click("approve", "failed", 3)
    results.record()

    click("askToday", "review", 3, "today")
    generation += 1
    invalidate("switchSession", "invalidated")
    results.record()

    click("askTomorrow", "review", 3, "tomorrow")
    allowed = False
    invalidate("togglePermission", "denied")
    click("askToday", "denied", 3)
    click("shortcut", "denied", 3, via=qa.tool)
    results.record()

    allowed = True
    click("togglePermission", "idle", 3)
    # The synthetic control invokes AppIntent.perform() inside the app process.
    click("shortcut", "success", 4, "today", qa.tool)


def execute(device, results):
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"], stderr=sp.DEVNULL)
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            with sp.Popen([qa.NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.DEVNULL, text=True) as qa.mcp:
                try:
                    qa.rpc("initialize", protocolVersion="2025-06-18")
                    # Missing language must start denied, even after a prior test granted access.
                    for mode in (None, "invalid"):
                        with session(device, mode) as previous:
                            initial = qa.cli("state.read", target=previous)["state"]
                            assert initial["allowed"] is False and initial["calls"] == 0
                            qa.click(previous, "togglePermission", qa.cli)
                            assert qa.cli("state.read", target=previous)["state"]["allowed"] is True
                    print("PASS isolated defaults for missing and invalid language", flush=True)
                    for mode in MODES:
                        with session(device, mode) as sid:
                            if previous:
                                assert previous != sid
                                assert qa.cli("state.read", target=previous).get("error") == "offline"
                            workflow(sid, mode, results)
                            previous = sid
                        results.record()
                        print("PASS", mode, len(STEPS), "checks including in-app perform and revoke", flush=True)
                finally:
                    stop(qa.mcp)
        finally:
            stop(host)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", type=UUID, help="exact paired CoreDevice identifier")
    nap_junit.options(parser)
    args = parser.parse_args()
    if not __debug__ or (not args.device and not args.skip) or (args.skip and not args.junit):
        parser.error("Enable assertions and supply --device UUID or --skip --junit PATH")
    plan = [(mode, 1, i + 1) for mode in MODES for i in range(len(STEPS))]
    results = nap_junit.Results("AssistantDemo", plan)
    try:
        with nap_junit.private_output(args.junit) as output:
            if not args.skip:
                try:
                    execute(str(args.device).upper(), results)
                except (AssertionError, KeyError, OSError, sp.SubprocessError, ValueError) as exc:
                    status = "failure" if isinstance(exc, (AssertionError, KeyError)) else "error"
                    mode, _, step = plan[results.count]
                    print(status, mode, step, STEPS[step - 1], file=sys.stderr)
                    results.record(status)
            return results.finish(output, args.skip)
    except OSError:
        parser.error("Cannot create a new report")


if __name__ == "__main__":
    sys.exit(main())
