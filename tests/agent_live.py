"""USB push, deltas, guarded sequences and goal seeking. Synthetic data only."""
import base64
import json
import subprocess as sp

import agent as qa


def apply(nodes, update):
    if update["reset"]:
        nodes = {}
    for key in update["removed"]:
        del nodes[key]
    for node in update["upsert"]:
        nodes[node["nodeId"]] = node
    return {key: nodes[key] for key in update["order"]}


def verify(device, launch, revoke):
    sp.run(["swiftc", "-module-cache-path", ".build/mirror-cache", "tests/CheckPatch.swift",
            "-o", ".build/check-patch"], check=True)
    for mode in ("swift", "objc"):
        sid = launch(device, surface=mode)
        caps = qa.cli("capabilities.list", target=sid)
        assert {"ui.watch", "ui.next", "ui.delta", "ui.batch", "agent.run"} <= set(caps["methods"]), caps
        assert qa.cli("ui.next", target=sid, after=0)["error"] == "notWatching"
        sub = qa.tool("ui.watch", target=sid, enabled=True)
        assert sub.get("watching"), sub
        assert qa.cli("ui.next", target=sid, after=sub["sequence"], timeoutMs=100)["error"] == "notObserved"
        first = qa.cli("ui.delta", target=sid, image=True)
        assert first.get("reset") and first.get("imageKind") == "full", first.get("error")
        nodes = apply({}, first)
        same = qa.tool("ui.delta", target=sid, image=True, baseId=first["snapshotId"])
        assert same.get("imageKind") == "unchanged" and not same["upsert"] and not same["removed"], same.get("error")
        assert qa.cli("ui.click", target=sid, snapshotId=same["snapshotId"], nodeId="confirm").get("receipt")
        event = qa.tool("ui.next", target=sid, after=sub["sequence"], timeoutMs=1500)
        assert event.get("event") == "ui.changed" and event["sequence"] > sub["sequence"], event
        assert set(event) == {"event", "sequence", "sessionId"}
        result = qa.rpc("tools/call", name="ui.delta", arguments=dict(
            target=sid, baseId=same["snapshotId"], image=True))["result"]
        patch = json.loads(result["content"][0]["text"])
        assert patch.get("imageKind") == "patch" and not patch["reset"], patch.get("error", patch.get("imageKind"))
        assert len(patch["upsert"]) == 1 and result["content"][1]["mimeType"] == "image/png"
        small = result["content"][1]["data"]
        updated = apply(nodes, patch)
        tree = qa.cli("ui.tree", target=sid)
        assert list(updated.values()) == tree["nodes"]
        after = qa.cli("ui.screenshot", target=sid, snapshotId=tree["snapshotId"])
        proof = dict(before=first["png"], after=after["png"], patch=small, rect=patch["rect"])
        sp.run([".build/check-patch"], input=json.dumps(proof).encode(), check=True)
        print("PASS", mode, "push, tree, unchanged, full/patch bytes",
              len(base64.b64decode(after["png"])), len(base64.b64decode(small)), flush=True)
        reset = qa.cli("ui.delta", target=sid, baseId="expired")
        assert reset["reset"] and list(updated.values()) == reset["upsert"] and "png" not in reset
        assert not qa.cli("ui.watch", target=sid, enabled=False)["watching"]
        assert qa.tool("ui.next", target=sid, after=0)["error"] == "notWatching"
        back = dict(when="Confirmed", action="ui.back", nodeId="back", expect="Review order")
        edit = dict(when="Review order", action="ui.input", nodeId="query", text="blue", expect="Filter applied")
        confirm = dict(when="Filter applied", action="ui.click", nodeId="confirm", expect="Confirmed")
        steps = [confirm, back, edit]
        done = qa.tool("agent.run", target=sid, steps=steps, goal="Filter applied")
        assert done.get("verified") and done["completed"] == [1, 2], done
        noop = qa.cli("agent.run", target=sid, steps=steps, goal="Filter applied")
        assert noop.get("verified") and noop["completed"] == [], noop
        batch = qa.cli("ui.batch", target=sid, steps=[confirm, back])
        assert batch.get("verified") and batch["completed"] == [0, 1], batch
        assert qa.tool("agent.run", target=sid, steps=[edit, edit], goal="Filter applied")["error"] == "ambiguousPlan"
        assert qa.tool("agent.run", target=sid, steps=steps, goal="Missing")["error"] == "noRoute"
        assert qa.cli("ui.batch", target=sid, steps=[back])["error"] == "preconditionFailed"
        bad = dict(edit, nodeId="secure")
        assert qa.cli("ui.batch", target=sid, steps=[bad])["error"] == "notActionable"
        assert qa.cli("agent.run", target="device", steps=steps, goal="Confirmed")["error"] == "sessionRequired"
        failure = qa.cli("ui.batch", target=sid, steps=[dict(edit, expect="Missing"), confirm])
        assert failure.get("error") == "notObserved" and failure.get("dispatched") and not failure["completed"], failure
        current = qa.cli("ui.tree", target=sid)
        assert any(n["label"] == "Filter applied" for n in current["nodes"])
        assert "error" in qa.rpc("tools/call", name="resume", arguments={"target": sid})
        assert qa.cli("pause", target="device")["error"] == "offline"
        assert qa.cli("pause", target=sid) == {"paused": True}
        paused = qa.tool("ui.tree", target=sid)
        for action, args in [("ui.click", dict(snapshotId=current["snapshotId"], nodeId="confirm")),
                             ("ui.batch", dict(steps=[confirm])), ("agent.run", dict(steps=steps, goal="Confirmed"))]:
            assert qa.tool(action, target=sid, **args)["error"] == "paused"
        assert qa.cli("resume", target=sid) == {"paused": False}
        for old in (current, paused):
            assert qa.cli("ui.click", target=sid, snapshotId=old["snapshotId"], nodeId="confirm")["error"] == "refreshRequired"
        fresh = qa.cli("ui.tree", target=sid)
        assert qa.cli("ui.click", target=sid, snapshotId=fresh["snapshotId"], nodeId="confirm").get("receipt")
        # Interrupt a plan while its first dispatched action is waiting for an impossible postcondition.
        command = dict(target=sid, steps=[dict(back, expect="Missing"), edit])
        with sp.Popen([qa.NAP, "ui.batch", json.dumps(command)], stdout=sp.PIPE) as batch_proc:
            assert qa.tool("ui.wait", target=sid, label="Review order", timeoutMs=1400).get("verified")
            assert qa.cli("pause", target=sid)["paused"]
            assert not qa.cli("resume", target=sid)["paused"]
            interrupted = json.loads(batch_proc.communicate(timeout=4)[0])
            assert interrupted.get("error") in ("paused", "interrupted") and interrupted.get("dispatched"), interrupted
        assert qa.cli("ui.batch", target=sid, steps=[edit]).get("verified")
        assert qa.cli("pause", target=sid)["paused"]
        revoke(sid)
        assert qa.cli("resume", target=sid)["error"] == "offline"
        print("PASS", mode, "operator pause, resume, stale action rejection and plan interruption", flush=True)
        assert qa.cli("ui.next", target=sid, after=0)["error"] == "offline"
        print("PASS", mode, "goal, idempotence, batch, ambiguity, failure stop, revoke", flush=True)
    sid = launch(device, surface="denied")
    denied = qa.cli("ui.delta", target=sid, image=True)
    assert denied.get("error") == "denied" and "png" not in denied
    revoke(sid)
    sid = launch(device, observe=True)
    for method, args in [("ui.watch", dict(enabled=True)), ("ui.delta", {}), ("ui.batch", dict(steps=[edit])),
                         ("agent.run", dict(goal="Confirmed", steps=steps))]:
        assert qa.cli(method, target=sid, **args)["error"] == "denied"
    revoke(sid)
    print("PASS capture and read-only policy", flush=True)
