"""Exercise a fresh pair of simulators. Only devices created here are removed."""
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

NAP = "tools/nap/target/debug/nap"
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


def launch(device, native=False):
    before = cli("target.list")["targets"]
    pair = cli("pair", alias="demo")
    sim("launch", "--terminate-running-process", device, BUNDLE,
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


def verify(a, b):
    assert rpc("initialize", protocolVersion="2025-06-18")["result"]["protocolVersion"] == "2025-06-18"
    print('{"jsonrpc":"2.0","method":"notifications/initialized"}', file=mcp.stdin, flush=True)
    assert len(rpc("tools/list")["result"]["tools"]) == 6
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
    new = launch(devices[0])
    assert new != a
    assert tool("state.read", target=a)["error"] == "offline"
    assert cli("ui.click", target=a, nodeId="edit", snapshotId=old)["error"] == "offline"
    assert cli("ui.click", target=new, nodeId="edit", snapshotId=old)["error"] == "staleSnapshot"
    assert cli("revoke", target=new)["revoked"] == new
    native = launch(devices[0], native=True)
    wait_for(lambda: cli("ui.tree", target=native).get("nodes"))
    assert [node["nodeId"] for node in cli("ui.tree", target=native)["nodes"]] == ["native.edit"]
    click(native, "native.edit")
    assert tool("state.read", target=native)["state"] == history[1]
    assert read(b) == before[1]
    print("PASS isolation, assertion failure, counters, revocation, restart and UIKit")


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
        for name in ("A", "B"):
            device = sim("create", f"NAP-{name}", kind, runtime)
            devices.append(device)
            sim("boot", device)
        for device in devices:
            sim("bootstatus", device, "-b")
            sim("install", device, APP)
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
