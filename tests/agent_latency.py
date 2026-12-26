"""Compare warm MCP round trips on the same installed build. No raw screenshots or IDs logged."""
import json
import statistics
import time

import agent as qa


def benchmark(device, launch, revoke):
    for mode in ("swift", "objc"):
        for transport in ("files", "usb"):
            sid = launch(device, transport=transport, surface=mode)
            samples = {}

            def request(method, **args):
                start = time.monotonic()
                result = qa.rpc("tools/call", name=method, arguments=dict(target=sid, **args))["result"]
                elapsed = time.monotonic() - start
                meta = json.loads(result["content"][0]["text"])
                assert not result["isError"], (method, meta.get("error"))
                samples.setdefault(method, []).append(elapsed)
                if method == "ui.screenshot":
                    assert result["content"][1]["mimeType"] == "image/png"
                return meta

            for _ in range(5):
                tree = request("ui.tree")
                assert any(n["label"] == "Review order" for n in tree["nodes"])
                request("ui.screenshot", snapshotId=tree["snapshotId"])
                start = time.monotonic()
                request("ui.click", snapshotId=tree["snapshotId"], nodeId="confirm")
                after = request("ui.wait", label="Confirmed")
                assert after["verified"]
                samples.setdefault("click+verify", []).append(time.monotonic() - start)
                request("ui.back", snapshotId=after["snapshotId"], nodeId="back")
            revoke(sid)
            for key, values in samples.items():
                print(json.dumps(dict(mode=mode, transport=transport, method=key,
                                      ms=[round(t * 1000, 2) for t in values],
                                      medianMs=round(statistics.median(values) * 1000, 2))), flush=True)
