"""Exercise the Swift and Objective-C QA containers on a paired phone."""
import base64
import json
from pathlib import Path
import subprocess as sp

import agent as qa


def nodes(tree):
    assert "nodes" in tree, tree.get("error")
    assert "SYNTHETIC" not in json.dumps(tree) and "blue" not in json.dumps(tree)
    return {node["nodeId"]: node for node in tree["nodes"]}


def check_png(sid, tree, mcp):
    args = dict(target=sid, snapshotId=tree["snapshotId"])
    if mcp:
        reply = qa.rpc("tools/call", name="ui.screenshot", arguments=args)["result"]
        meta = json.loads(reply["content"][0]["text"])
        assert not reply["isError"], meta.get("error")
        item = reply["content"][1]
        assert item["type"] == "image" and item["mimeType"] == "image/png" and "png" not in meta
        png = item["data"]
    else:
        meta = qa.cli("ui.screenshot", **args)
        assert "png" in meta, meta.get("error")
        png = meta.pop("png")
    assert meta["snapshotId"] == tree["snapshotId"] and meta["window"] == tree["window"]
    assert meta["maskCount"] == 3 and meta["scale"] in (1, 0.5)
    image = base64.b64decode(png, validate=True)
    assert image.startswith(b"\x89PNG") and len(image) <= 131072
    frame = nodes(tree)["confirm"]["frame"]
    arguments = [meta["scale"], frame["x"], frame["y"], tree["window"]["width"],
                 tree["window"]["height"], frame["width"]]
    sp.run([".build/check-capture", *map(str, arguments)], input=image, check=True)


def verify(device, launch, revoke):
    Path(".build").mkdir(exist_ok=True)
    sp.run(["swiftc", "-module-cache-path", ".build/mirror-cache",
            "tests/CheckCapture.swift", "-o", ".build/check-capture"], check=True)
    for mode, via in [("swift", qa.cli), ("objc", qa.tool)]:
        sid = launch(device, surface=mode)
        tree = via("ui.tree", target=sid)
        items = nodes(tree)
        assert {"back", "list", "query", "confirm", "covered"} <= items.keys(), list(items)
        assert "private" not in items and "secure" not in items
        assert items["confirm"]["clickable"] and not items["covered"]["enabled"]
        assert items["query"]["action"] == "ui.input" and items["query"]["label"] == ""
        assert any(n["label"] == "Review order" and n["nodeId"].startswith("auto.") for n in items.values())
        assert all(n["frame"]["width"] > 0 and n["frame"]["height"] > 0 for n in items.values())
        args = dict(target=sid, snapshotId=tree["snapshotId"])
        assert via("ui.click", **args, nodeId="covered")["error"] == "notActionable"
        assert via("ui.input", **args, nodeId="secure", text="test")["error"] == "notActionable"
        assert qa.cli("ui.screenshot", target="device", snapshotId=tree["snapshotId"])["error"] == "sessionRequired"
        check_png(sid, tree, via == qa.tool)

        def dispatch(snapshot, method, node, **extra):
            payload = dict(target=sid, snapshotId=snapshot["snapshotId"], nodeId=node, **extra)
            receipt = via(method, **payload)
            assert receipt.get("receipt") == "dispatched", receipt.get("error")
            assert via(method, **payload)["error"] == "staleSnapshot"
            return via("ui.tree", target=sid)

        edited = dispatch(tree, "ui.input", "query", text="blue")
        assert any(n["label"] == "Filter applied" for n in nodes(edited).values())
        assert via("ui.screenshot", **args).get("error") == "staleSnapshot"
        check_png(sid, edited, via == qa.cli)
        lower = dispatch(edited, "ui.scroll", "list", direction="down")
        assert "Item 0" not in {n["label"] for n in nodes(lower).values()}
        assert "Item 3" in {n["label"] for n in nodes(lower).values()}
        upper = dispatch(lower, "ui.scroll", "list", direction="up")
        assert "Item 0" in {n["label"] for n in nodes(upper).values()}
        clicked = dispatch(upper, "ui.click", "confirm")
        assert any(n["label"] == "Confirmed" for n in nodes(clicked).values())
        restored = dispatch(clicked, "ui.back", "back")
        assert any(n["label"] == "Review order" for n in nodes(restored).values())
        revoke(sid)
        print("PASS", mode, "discovery, occlusion, input, scroll, click, back, replay, images", flush=True)
    for mode, code in [("duplicate", "ambiguousNode"), ("denied", "denied"), ("unsafe", "unsafeCapture")]:
        sid = launch(device, surface=mode)
        result = qa.cli("ui.tree", target=sid)
        if mode != "duplicate":
            result = qa.cli("ui.screenshot", target=sid, snapshotId=result["snapshotId"])
        assert result.get("error") == code and "png" not in result, result.get("error")
        revoke(sid)
        print("PASS", mode, code, flush=True)
