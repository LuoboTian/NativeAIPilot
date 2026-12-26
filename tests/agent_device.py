"""Exercise the installed synthetic AgentDemo on a named, paired iPhone."""
import argparse
import json
import signal
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import time

import agent as qa
import agent_surface
import agent_latency
import agent_live


def launch(device, transport="usb", **flags):
    env = {**os.environ, **{"DEVICECTL_CHILD_NAP_" + key.upper(): "1" if value is True else value
                          for key, value in flags.items()}}
    bridge = sp.Popen([sys.executable, "tools/nap/device.py", "--device", device,
                       "--bundle", qa.BUNDLE, "--nap", qa.NAP, "--transport", transport], env=env, stdout=sp.PIPE, text=True)
    bridges.append(bridge)
    sid = bridge.stdout.readline().strip()
    assert sid, "device launch failed"
    time.sleep(1)
    caps = qa.cli("capabilities.list", target=sid)
    assert caps.get("activeWindows") == 1, caps
    return sid


def expect_field(sid, path, expected, via=qa.tool, root="cart"):
    start = time.monotonic()
    reply = via("runtime.read", target=sid, objectId=root, property=path)
    if "value" not in reply or type(reply["value"]) is not type(expected) or reply["value"] != expected:
        # Keep protocol failures distinct from an absent payload, including JSON null.
        elapsed = time.monotonic() - start
        reason = reply.get("error", "unexpected type or value")
        raise AssertionError(f"{via.__name__} {root}.{path}: {reason} after {elapsed:.2f}s")


def check_phase(sid, ready, via):
    expect_field(sid, "phase", "ready" if ready else "empty", via)
    if ready:
        expect_field(sid, "phase.value", 1, via)
    else:
        reply = via("runtime.read", target=sid, objectId="cart", property="phase.value")
        assert reply.get("error") == "unavailableProperty" and "value" not in reply, reply


def revoke(sid):
    assert qa.cli("revoke", target=sid)["revoked"] == sid
    assert bridges[-1].wait(timeout=15) == 0
    assert qa.cli("state.read", target=sid)["error"] == "offline"


def verify_readonly(sid, expected):
    args = dict(target=sid, expect=expected, stableMs=90, timeoutMs=1000)
    for via in (qa.cli, qa.tool):
        reply = via("state.verify", **args)
        assert set(reply) == {"verified", "elapsedMs", "samples"} and reply["verified"], reply
        assert reply["elapsedMs"] >= 90 and reply["samples"] >= 2
    assert qa.cli("state.verify", target="device", expect=expected)["error"] == "sessionRequired"
    bad = qa.tool("state.verify", target=sid, timeoutMs=35,
                  expect={"cart.note": False, "cart.source": "unknown", "missing": None})
    assert bad.get("error") == "stateMismatch" and bad.get("failed") == [
        {"field": "cart.note", "reason": "wrongType"}, {"field": "cart.source", "reason": "mismatch"},
        {"field": "missing", "reason": "missing"}], bad
    assert all(v not in json.dumps(bad) for v in ("unknown", "objective-c", "fixture", sid))
    print("PASS read-only CLI/MCP stable verification, mismatch redaction and exact target", flush=True)


def verify(device):
    sid = launch(device)
    swiftui = qa.cli("ui.tree", target=sid)
    assert "nodes" in swiftui and any(n["nodeId"] == "edit" and n["frame"]["width"] > 0
                                      for n in swiftui["nodes"]), swiftui
    assert qa.cli("ui.screenshot", target=sid, snapshotId=swiftui["snapshotId"])["error"] == "denied"
    print("PASS SwiftUI anchor coordinates and capture denial", flush=True)
    args = dict(target=sid, objectId="cart")
    tree = qa.tool("runtime.inspect", target=sid)
    assert "objects" in tree, tree.get("error")
    fields = tree["objects"]
    assert "expired" not in fields
    assert set(fields["cart"]) == {"items.0.quantity", "phase", "note", "receipt.count",
                                    "receipt.hasItems", "flags.local", "source"}
    assert fields["limitedCart"] == {"items.0.quantity": "number"}
    assert fields["summary"] == {"added": "boolean"}
    check_phase(sid, False, qa.cli)
    expect_field(sid, "note", None)
    expect_field(sid, "flags.local", True)
    expect_field(sid, "source", "fixture")
    assert qa.cli("runtime.inspect", target="device")["error"] == "sessionRequired"
    for field in ("flags.access_token", "credentials.name", "parent.source", "computed", "items..0"):
        assert qa.cli("runtime.read", **args, property=field)["error"] == "unavailableProperty"
    assert qa.tool("runtime.read", target=sid, objectId="limitedCart", property="source")["error"] == "unavailableProperty"
    assert qa.cli("runtime.read", target=sid, objectId="counters", property="broken")["error"] == "invalidValue"
    before = qa.cli("state.snapshot", target=sid)
    assert set(before["state"]) == {"counts", "rows", "unique"}
    first = before
    for i in range(10):
        qa.click(sid, "edit", qa.tool)
        via = qa.cli if i % 2 else qa.tool
        check_phase(sid, True, via)
        expect_field(sid, "items.0.quantity", 1, qa.cli)
        expect_field(sid, "receipt.hasItems", True)
        if i == 0:
            inventory = qa.cli("runtime.inspect", target=sid)
            assert inventory["objects"]["cart"]["phase.value"] == "number"
            expect_field(sid, "rowCount", 901, qa.cli, root="counters")
            expect_field(sid, "added", True, qa.cli, root="summary")
        after = qa.tool("state.snapshot", target=sid)
        assert qa.compare(sid, before, after)["changed"] == ["counts", "rows", "unique"]
        qa.click(sid, "edit")
        check_phase(sid, False, via)
        restored = qa.cli("state.snapshot", target=sid)
        assert restored["state"] == before["state"]
        before = restored
        print(f"PASS {i+1}/10 {via.__name__}: ready(1) -> empty, restored", flush=True)
    assert qa.compare(sid, first, before)["error"] == "staleSnapshot"
    expect_field(sid, "receipt.hasItems", False, qa.cli)
    assert "phase.value" not in qa.tool("runtime.inspect", target=sid)["objects"]["cart"]
    qa.click(sid, "settings")
    assert qa.tool("ui.wait", target=sid, role="heading", label="Settings")["verified"]
    qa.click(sid, "back")
    revoke(sid)
    edge = launch(device, edge_state=True)
    inventory = qa.tool("runtime.inspect", target=edge)
    assert inventory.get("limited") == ["deep", "large"], inventory
    assert len(inventory["objects"]["large"]) == 32 and not inventory["objects"]["deep"]
    assert qa.cli("runtime.read", target=edge, objectId="bad", property="number")["error"] == "invalidValue"
    original = qa.cli("state.snapshot", target=edge)
    qa.click(edge, "edit")
    delta = qa.compare(edge, original, qa.tool("state.snapshot", target=edge))
    assert delta["added"] == ["new"] and delta["removed"] == ["old"], delta
    assert delta["changed"] == ["flag", "nested", "value"], delta
    revoke(edge)
    print("PASS traversal limits, non-finite values and typed state diff", flush=True)
    native = launch(device, uikit=True)
    assert qa.tool("runtime.inspect", target=native)["error"] == "denied"
    assert qa.cli("state.snapshot", target=native)["error"] == "denied"
    qa.click(native, "native.edit")
    assert qa.tool("state.read", target=native)["state"]["rows"] == 901
    # Close only our own transport, without revoking through nap. No physical unplug.
    bridges[-1].send_signal(signal.SIGINT)
    assert bridges[-1].wait(timeout=15) == 0
    assert qa.cli("state.read", target=native)["error"] == "offline"
    print("PASS UIKit action, permissions and bridge disconnect", flush=True)
    observer = launch(device, observe=True)
    assert set(qa.cli("capabilities.list", target=observer)["methods"]) == qa.OBSERVATIONS | {"state.read"}
    assert qa.tool("ui.tree", target=observer)["error"] == "denied"
    assert qa.cli("ui.click", target=observer, snapshotId="x", nodeId="edit")["error"] == "denied"
    auto = qa.cli("state.snapshot", target=observer)
    verify_readonly(observer, auto["state"])
    assert auto["state"] == {"cart.flags.local": True, "cart.items.0.quantity": 0, "cart.note": None,
                             "cart.phase": "empty", "cart.receipt.count": 0,
                             "cart.receipt.hasItems": False, "cart.source": "fixture"}
    assert qa.compare(observer, auto, qa.tool("state.snapshot", target=observer))["changed"] == []
    assert qa.compare(observer, before, auto)["error"] == "staleSnapshot"
    assert qa.cli("state.read", target=sid)["error"] == "offline"
    revoke(observer)
    assert qa.cli("state.verify", target=observer, expect={"a": True})["error"] == "offline"
    print("PASS physical device CLI and MCP, read-only snapshots, restart and revocation", flush=True)


def verify_objc(device):
    sid = launch(device, objc="observe")
    fields = qa.tool("runtime.inspect", target=sid)
    assert fields.get("objects") == {"cart": {
        "added": "boolean", "quantity": "number", "note": "string",
        "source": "string", "total": "number"}}, fields
    expect_field(sid, "quantity", 0)
    expect_field(sid, "source", "objective-c", qa.cli)
    expect_field(sid, "note", None)
    assert qa.cli("ui.tree", target=sid)["error"] == "denied"
    before = qa.tool("state.snapshot", target=sid)
    assert before.get("state") == {"cart.quantity": 0, "cart.added": False, "cart.total": 0,
                                   "cart.note": None, "cart.source": "objective-c"}, before
    verify_readonly(sid, before["state"])
    revoke(sid)
    edge = launch(device, objc="edge")
    assert qa.cli("runtime.inspect", target=edge)["objects"] == {"fault": {"broken": "string"}}
    assert qa.tool("runtime.read", target=edge, objectId="fault", property="broken")["error"] == "invalidValue"
    assert qa.cli("state.snapshot", target=edge)["error"] == "denied"
    revoke(edge)
    print("PASS Objective-C direct registration, inheritance, exception, expiry and permissions", flush=True)

    live = launch(device, objc="interactive")
    inventory = qa.tool("runtime.inspect", target=live)
    assert inventory.get("objects") == {
        "cart": {"added": "boolean", "note": "string", "quantity": "number"},
        "details": {"items.0.quantity": "number", "local": "boolean", "optional": "null"}
    }, inventory
    for field in ("total", "accessToken", "getQuantity"):
        assert qa.cli("runtime.read", target=live, objectId="cart", property=field)["error"] == "unavailableProperty"
    initial = qa.cli("state.snapshot", target=live)
    assert initial.get("state") == {"cart.quantity": 0, "cart.added": False, "cart.note": None,
                                    "details.items.0.quantity": 0, "details.local": True,
                                    "details.optional": None}, initial
    assert qa.compare(live, before, initial)["error"] == "staleSnapshot"
    for i in range(10):
        via = qa.tool if i % 2 == 0 else qa.cli
        qa.click(live, "native.edit", via)
        expect_field(live, "quantity", 1, via)
        expect_field(live, "added", True, via)
        expect_field(live, "items.0.quantity", 1, via, root="details")
        updated = via("state.snapshot", target=live)
        delta = qa.compare(live, initial, updated, via)
        assert delta.get("changed") == ["cart.added", "cart.note", "cart.quantity",
                                         "details.items.0.quantity"], delta
        assert not delta["added"] and not delta["removed"]
        qa.click(live, "native.edit", via)
        restored = via("state.snapshot", target=live)
        assert restored["state"] == initial["state"]
        initial = restored
        print(f"PASS Objective-C {i+1}/10 {via.__name__} UIKit change, diff and restore", flush=True)
    revoke(live)


def cable_test(device):
    """Interactively disconnect and reconnect a single CoreDevice identifier."""
    def linked():
        data = sp.check_output(["xcrun", "devicectl", "list", "devices", "--quiet",
                                "--timeout", "5", "--json-output", "-"])
        for entry in json.loads(data)["result"]["devices"]:
            if entry["identifier"] == device:
                link = entry["connectionProperties"]
                return link.get("transportType") == "wired" and link.get("pairingState") == "paired"
        return False

    def wait_link(expected, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if linked() == expected:
                return
            time.sleep(1)
        raise TimeoutError("USB state did not change")

    assert linked(), "Specify the paired CoreDevice identifier"
    sid = launch(device, observe=True)
    before = qa.tool("state.snapshot", target=sid)
    assert before["state"]["cart.phase"] == "empty"
    print("READY unplug now during repeated reads, leave disconnected", flush=True)
    deadline = time.monotonic() + 600
    i = 0
    while time.monotonic() < deadline:
        started = time.monotonic()
        reply = qa.cli("state.read", target=sid)
        if reply.get("error") == "offline":
            print(f"offline after {i} reads, last request {time.monotonic()-started:.2f}s", flush=True)
            break
        assert reply.get("state") == before["state"], reply.get("error")
        i += 1
        time.sleep(0.05)
    else:
        raise TimeoutError("No interrupted read")
    wait_link(False, 15)
    assert bridges[-1].wait(timeout=18) == 0
    assert not qa.cli("target.list")["targets"]
    assert qa.tool("state.read", target=sid)["error"] == "offline"
    print("PASS physical disconnect. Reconnect and unlock now", flush=True)
    wait_link(True, 1200)
    time.sleep(3)
    assert qa.cli("state.read", target=sid)["error"] == "offline"
    fresh = launch(device, observe=True)
    assert fresh != sid
    after = qa.cli("state.snapshot", target=fresh)
    assert after["state"] == before["state"]
    assert qa.compare(fresh, before, after, qa.tool)["error"] == "staleSnapshot"
    assert qa.tool("state.read", target=sid)["error"] == "offline"
    expect_field(fresh, "phase", "empty")
    revoke(fresh)
    print("PASS wired re-pair, fresh session, old session offline, staleSnapshot, revoke", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--live", action="store_true", help="only test streaming, deltas and plans")
    modes.add_argument("--latency", action="store_true", help="compare five MCP rounds on files and USB")
    modes.add_argument("--surface", action="store_true", help="only run page and redacted capture tests")
    modes.add_argument("--swift", action="store_true", help="only run the Swift and mixed model fixtures")
    modes.add_argument("--objc", action="store_true", help="only run the Objective-C fixture")
    modes.add_argument("--cable", action="store_true", help="interactive unplug/re-pair test")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"])
        qa.mcp = sp.Popen([qa.NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, text=True)
        bridges = []
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            qa.rpc("initialize", protocolVersion="2025-06-18")
            if args.latency:
                agent_latency.benchmark(args.device, launch, revoke)
            elif args.live:
                agent_live.verify(args.device, launch, revoke)
            elif args.cable:
                cable_test(args.device)
            else:
                if not args.objc and not args.swift and not args.surface:
                    agent_live.verify(args.device, launch, revoke)
                if not args.objc and not args.swift:
                    agent_surface.verify(args.device, launch, revoke)
                if not args.objc and not args.surface:
                    verify(args.device)
                if not args.swift and not args.surface:
                    verify_objc(args.device)
        finally:
            for proc in (qa.mcp, host):
                proc.terminate()
                proc.wait()
            for proc in bridges:
                proc.wait(timeout=15)
