"""Interactive USB loss during reads. Start on SwiftUI and re-pair with UIKit."""
import argparse
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

import agent as qa
import module_device as demo
import usb_stream


def wait_usb(udid, connected, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        # A missing usbmuxd service is not proof that a device was unplugged.
        try:
            usb_stream.usb_id(udid)
            present = True
        except ConnectionError as error:
            if "not uniquely present" not in str(error):
                raise
            present = False
        if present == connected:
            return
        time.sleep(.5)
    raise TimeoutError("USB state did not change")


def verify(device):
    devices = json.loads(sp.check_output(["xcrun", "devicectl", "list", "devices", "--quiet",
                                         "--timeout", "8", "--json-output", "-"]))["result"]["devices"]
    udid = next(d["hardwareProperties"]["udid"] for d in devices if d["identifier"] == device)
    wait_usb(udid, True, 5)
    interrupted = False
    try:
        with demo.session(device, "swift") as old:
            demo.verify_catalog(old, set(demo.GRAPH))
            qa.click(old, "switchAccount")
            snapshot = demo.check(old, demo.state(2, 2, 2, 0))
            action = dict(snapshotId=qa.cli("ui.tree", target=old)["snapshotId"], nodeId="switchAccount")
            print("READY unplug now, leave unplugged until offline", flush=True)
            end = time.monotonic() + 600
            reads = 0
            while time.monotonic() < end:
                start = time.monotonic()
                reply = qa.cli("state.read", target=old)
                if reply.get("error") == "offline":
                    interrupted = True
                    print(f"offline after {reads} reads, last call {time.monotonic()-start:.3f}s", flush=True)
                    break
                assert reply.get("state") == snapshot["state"]
                reads += 1
                time.sleep(.1)
            if not interrupted:
                raise TimeoutError("No interrupted read")
    except ConnectionError:
        if not interrupted:
            raise
    wait_usb(udid, False, 15)
    assert not qa.cli("target.list")["targets"]
    assert qa.cli("ui.click", target=old, **action)["error"] == "offline"
    print("PASS absent on USB, old action offline. Reconnect unlocked now", flush=True)
    wait_usb(udid, True, 1200)
    time.sleep(4)
    with demo.session(device, "objc") as new:
        assert new != old
        demo.verify_catalog(new, set(demo.GRAPH))
        current = demo.check(new, demo.state(1, 1, 1, 0))
        assert qa.compare(new, snapshot, current)["error"] == "staleSnapshot"
        assert qa.cli("ui.click", target=old, **action)["error"] == "offline"
        assert qa.cli("ui.click", target=new, **action)["error"] == "staleSnapshot"
        demo.check(new, demo.state(1, 1, 1, 0))
        qa.click(new, "switchAccount")
        demo.check(new, demo.state(2, 2, 2, 0))
    print("PASS re-pair, no replay, stale snapshot, one fresh action and revoke")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    args = parser.parse_args()
    if not __debug__:
        parser.error("Assertions required")
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"])
        qa.mcp = sp.Popen([qa.NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, text=True)
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            qa.rpc("initialize", protocolVersion="2025-06-18")
            verify(args.device)
        finally:
            for process in (qa.mcp, host):
                process.terminate()
                process.wait()
