"""Exercise a fresh pair of simulators. Only devices created here are removed."""
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

NAP = os.environ.get("NAP_TEST_BINARY", "tools/nap/target/debug/nap")
APP = ".build/agent/Build/Products/Debug-iphonesimulator/AgentDemo.app"
BUNDLE = "org.nativeaipilot.AgentDemo"


def sim(*args, **env):
    return sp.check_output(["xcrun", "simctl", *args], text=True,
                           env={**os.environ, **env}).strip()


def cli(method, **args):
    result = sp.run([NAP, method, json.dumps(args)], capture_output=True, text=True)
    reply = json.loads(result.stdout)
    assert result.returncode == int("error" in reply), reply
    return reply


def rpc(method, **params):
    req = {"jsonrpc": "2.0", "id": 1, "method": method, "params": params}
    print(json.dumps(req), file=mcp.stdin, flush=True)
    return json.loads(mcp.stdout.readline())


def tool(method, **args):
    reply = rpc("tools/call", name=method, arguments=args)["result"]
    return json.loads(reply["content"][0]["text"])


def wait_for(predicate):
    for _ in range(240):
        if value := predicate():
            return value
        time.sleep(.2)
    raise TimeoutError(cli("target.list"))


def launch(device, native=False, edge=False, observe=False):
    before = cli("target.list")["targets"]
    pair = cli("pair", alias="demo")
    sim("launch", "--terminate-running-process", device, BUNDLE,
        SIMCTL_CHILD_NAP_OBSERVE=str(int(observe)),
        SIMCTL_CHILD_NAP_EDGE_STATE=str(int(edge)),
        SIMCTL_CHILD_NAP_UIKIT=str(int(native)),
        SIMCTL_CHILD_NAP_TICKET=pair["ticket"], SIMCTL_CHILD_NAP_PORT=str(pair["port"]))
    target = wait_for(lambda: next((t for t in cli("target.list")["targets"] if t not in before), None))
    sid = target["sessionId"]
    wait_for(lambda: cli("capabilities.list", target=sid).get("activeWindows") == 1)
    return sid


def read(sid):
    tree = cli("ui.tree", target=sid)
    return dict(session=sid, version=tree["revision"], nodes=tree["nodes"],
                state=cli("state.read", target=sid)["state"])


def click(sid, node, via=cli):
    snapshot = via("ui.tree", target=sid)["snapshotId"]
    args = dict(target=sid, snapshotId=snapshot, nodeId=node)
    receipt = via("ui.click", **args)
    assert receipt.get("receipt") == "dispatched", receipt
    assert cli("ui.click", **args)["error"] == "staleSnapshot"
    return receipt


OBSERVATIONS = {"runtime.inspect", "runtime.read", "state.snapshot", "state.diff"}


def compare(sid, before, after, via=cli):
    return via("state.diff", target=sid, beforeId=before["snapshotId"], afterId=after["snapshotId"])


def verify_observations(a, b):
    assert OBSERVATIONS <= set(tool("capabilities.list", target=a)["methods"])
    expected = {"rowCount": "number", "currentName": "string", "pendingNote": "string", "broken": "string"}
    inspected = tool("runtime.inspect", target=a)
    objects = inspected["objects"]
    assert objects["counters"] == expected and "expired" not in objects, inspected
    assert objects["limitedCart"] == {"items.0.quantity": "number"}, objects
    assert objects["summary"] == {"added": "boolean"}, objects
    assert set(objects["cart"]) == {
        "items.0.quantity", "phase", "note", "receipt.count", "receipt.hasItems",
        "flags.local", "source"
    }, inspected
    assert "limited" not in inspected
    def field(path, root="cart", via=tool):
        return via("runtime.read", target=a, objectId=root, property=path)
    assert field("flags.local")["value"] is True
    assert field("source")["value"] == "fixture"
    assert field("phase")["value"] == "empty"
    assert field("note")["value"] is None
    assert field("added", "summary")["value"] is False
    assert field("items.0.quantity", "limitedCart")["value"] == 0
    assert field("source", "limitedCart")["error"] == "unavailableProperty"
    for key in ("flags.access_token", "credentials.name", "parent.source", "computed",
                "items.1.quantity", "items..0.quantity", "receipt.description", "phase.value"):
        assert field(key)["error"] == "unavailableProperty", key
    args = dict(target=a, objectId="counters")
    assert cli("runtime.read", **args, property="currentName")["value"] == "A"
    assert cli("runtime.read", **args, property="pendingNote")["value"] is None
    for key in ("privateNote", "accessToken", "missing", "currentName.length", "description"):
        assert tool("runtime.read", **args, property=key)["error"] == "unavailableProperty"
    assert cli("runtime.read", **args, property="broken")["error"] == "invalidValue"
    for root in ("other", "expired"):
        assert cli("runtime.read", target=a, objectId=root, property="rowCount")["error"] == "unavailableProperty"
    assert cli("runtime.read", target=a, objectId="counters")["error"] == "invalidArguments"
    assert "error" in rpc("tools/call", name="state.diff", arguments=dict(target=a, beforeId="x"))
    first = cli("state.snapshot", target=a)
    foreign = cli("state.snapshot", target=b)
    assert compare(b, first, foreign)["error"] == "staleSnapshot"
    for _ in range(10):
        before = tool("state.snapshot", target=a)
        assert before["state"] == first["state"]
        click(a, "edit", tool)
        assert tool("runtime.read", **args, property="rowCount")["value"] == 901
        assert field("items.0.quantity", via=cli)["value"] == 1
        assert field("phase")["value"] == "ready" and field("phase.value")["value"] == 1
        assert field("receipt.hasItems")["value"] == True
        assert field("added", "summary")["value"] is True
        assert field("note")["value"] == "Added"
        after = cli("state.snapshot", target=a)
        diff = compare(a, before, after, tool)
        assert diff["changed"] == ["counts", "rows", "unique"] and not diff["added"] and not diff["removed"], diff
        click(a, "edit")
        assert field("items.0.quantity")["value"] == 0
        assert field("phase.value")["error"] == "unavailableProperty"
        restored = cli("state.snapshot", target=a)
        assert compare(a, before, restored)["changed"] == []
        assert restored["state"] == first["state"]
    assert compare(a, first, restored)["error"] == "staleSnapshot"
    assert compare(b, foreign, tool("state.snapshot", target=b))["changed"] == []
    print("PASS runtime allowlist, 10 edit/undo cycles, eviction and session isolation", flush=True)
    return restored


def verify(a, b):
    assert rpc("initialize", protocolVersion="2025-06-18")["result"]["protocolVersion"] == "2025-06-18"
    print('{"jsonrpc":"2.0","method":"notifications/initialized"}', file=mcp.stdin, flush=True)
    assert {t["name"] for t in rpc("tools/list")["result"]["tools"]} == OBSERVATIONS | {
        "target.list", "capabilities.list", "ui.tree", "ui.click", "ui.wait", "ui.input", "ui.back", "ui.scroll", "ui.screenshot", "state.read", "state.verify",
        "ui.watch", "ui.next", "ui.delta", "ui.batch", "agent.run", "modules.list", "modules.trace"}
    last_state = verify_observations(a, b)
    assert "error" in rpc("tools/call", name="pair", arguments={"alias": "x"})
    assert cli("target.list") == tool("target.list")
    assert tool("ui.tree", target=a)["nodes"] == cli("ui.tree", target=a)["nodes"]
    before = [read(a), read(b)]
    print("before", json.dumps(before), flush=True)
    assert cli("ui.click", target="demo", snapshotId="x", nodeId="settings")["error"] == "ambiguousTarget"
    assert [read(a), read(b)] == before
    click(a, "noop")
    assert tool("ui.wait", target=a, role="heading", timeoutMs=300)["error"] == "notObserved"
    receipt = click(a, "settings", tool)
    proof = cli("ui.wait", target=a, role="heading", label="Settings")
    assert proof.get("verified"), proof
    assert any(node["role"] == "dialog" for node in proof["nodes"])
    after = [read(a), read(b)]
    assert before[1] == after[1] and before[0]["version"] != after[0]["version"]
    print("after", json.dumps(dict(receipt=receipt, verified=True, targets=after)), flush=True)
    click(a, "back")
    history = [before[0]["state"]]
    for index in range(3):
        click(a, f"row.{index}")
        assert tool("ui.wait", target=a, nodeId=f"row.{index}", selected=True)["verified"]
        for delta in (1, 0):
            click(a, "edit")
            state = tool("state.read", target=a)["state"]
            counts = [10000] * 3
            counts[index] += delta
            assert state == dict(counts=counts, rows=900 + delta, unique=900 + delta), state
            history.append(state)
    assert history[0] == history[-1] and read(b) == before[1]
    print("states", json.dumps(history), flush=True)
    old = cli("ui.tree", target=a)["snapshotId"]
    assert cli("revoke", target=a)["revoked"] == a
    assert cli("runtime.inspect", target="demo")["error"] == "sessionRequired"
    new = launch(devices[0], edge=True)
    inventory = tool("runtime.inspect", target=new)
    assert inventory.get("limited") == ["deep", "large"], inventory
    assert len(inventory["objects"]["large"]) == 32 and not inventory["objects"]["deep"]
    assert cli("runtime.read", target=new, objectId="bad", property="number")["error"] == "invalidValue"
    edge = cli("state.snapshot", target=new)
    assert compare(new, last_state, edge)["error"] == "staleSnapshot"
    click(new, "edit")
    delta = compare(new, edge, tool("state.snapshot", target=new))
    assert delta["added"] == ["new"] and delta["removed"] == ["old"], delta
    assert delta["changed"] == ["flag", "nested", "value"], delta
    assert new != a
    assert tool("state.read", target=a)["error"] == "offline"
    assert cli("ui.click", target=a, nodeId="edit", snapshotId=old)["error"] == "offline"
    assert cli("ui.click", target=new, nodeId="edit", snapshotId=old)["error"] == "staleSnapshot"
    assert cli("revoke", target=new)["revoked"] == new
    native = launch(devices[0], native=True)
    assert not OBSERVATIONS.intersection(cli("capabilities.list", target=native)["methods"])
    assert cli("runtime.inspect", target=native)["error"] == "denied"
    assert tool("runtime.read", target=native, objectId="counters", property="rowCount")["error"] == "denied"
    assert tool("state.snapshot", target=native)["error"] == "denied"
    assert compare(native, edge, last_state)["error"] == "denied"
    wait_for(lambda: cli("ui.tree", target=native).get("nodes"))
    assert [node["nodeId"] for node in cli("ui.tree", target=native)["nodes"]] == ["native.edit"]
    click(native, "native.edit")
    assert tool("state.read", target=native)["state"] == history[1]
    assert read(b) == before[1]
    assert cli("revoke", target=native)["revoked"] == native
    observer = launch(devices[0], observe=True)
    methods = set(cli("capabilities.list", target=observer)["methods"])
    assert methods == OBSERVATIONS | {"state.read"}, methods
    assert tool("ui.tree", target=observer)["error"] == "denied"
    assert cli("ui.click", target=observer, snapshotId=old, nodeId="edit")["error"] == "denied"
    snapshot = tool("state.snapshot", target=observer)
    auto = snapshot["state"]
    assert auto == {"cart.flags.local": True, "cart.items.0.quantity": 0,
                    "cart.note": None, "cart.phase": "empty", "cart.receipt.count": 0,
                    "cart.receipt.hasItems": False, "cart.source": "fixture"}, auto
    assert cli("state.read", target=observer)["state"] == auto
    assert compare(observer, snapshot, cli("state.snapshot", target=observer))["changed"] == []
    assert compare(observer, snapshot, last_state)["error"] == "staleSnapshot"
    print("PASS Swift + Objective-C paths, live projection, read-only snapshots and original DTO", flush=True)
    print("PASS isolation, assertion failure, counters, revocation, restart and UIKit")


def run_simulators():
    global mcp, devices
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([NAP, "host"])
        mcp = sp.Popen([NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, text=True)
        devices = []
        try:
            wait_for(lambda: Path(home, "host.sock").exists())
            runtimes = json.loads(sim("list", "runtimes", "-j"))["runtimes"]
            runtime, kind = next((r["identifier"], d["identifier"]) for r in runtimes
                           if r["isAvailable"] and r["name"].startswith("iOS ") for d in r["supportedDeviceTypes"] if d["name"].startswith("iPhone"))
            print("Starting two temporary simulators", runtime, flush=True)
            for name in ("A", "B"):
                device = sim("create", f"NAP-{name}", kind, runtime)
                devices.append(device)
                sim("boot", device)
            for device in devices:
                sim("bootstatus", device, "-b")
                sim("install", device, APP)
            print("Launching both demo sessions", flush=True)
            targets = [launch(d) for d in devices]
            if os.getenv("NAP_INTERACTIVE") == "1":
                print("NAP_HOME=" + home, "sessions", *targets, flush=True)
                input("Press Return to end both sessions and remove the demo devices. ")
            else:
                verify(*targets)
        finally:
            for proc in (mcp, host):
                proc.terminate()
                proc.wait()
            for device in devices:
                sp.run(["xcrun", "simctl", "delete", device], check=False)



if __name__ == "__main__":
    run_simulators()
