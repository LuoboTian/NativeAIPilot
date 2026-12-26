"""Measure synthetic, paired ModuleDemo only. No device/session IDs in measurements."""
import argparse
from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import statistics
import subprocess as sp
import tempfile
import time
from uuid import uuid4

import agent as qa
import module_device as demo


def control(device, group, verb, *args, **kw):
    return sp.run(["xcrun", "devicectl", "device", group, verb, "--device", device,
                   "--quiet", "--timeout", "12", *args], stdout=sp.DEVNULL, timeout=18, **kw)


def metric(device, run, phase, mode, count, qa_enabled):
    with tempfile.TemporaryDirectory() as folder:
        for i in range(12):
            path = Path(folder, str(i))
            result = control(device, "copy", "from", "--domain-type", "appDataContainer",
                             "--domain-identifier", demo.BUNDLE, "--source", f"tmp/bench-{run}-{phase}.json",
                             "--destination", str(path), stderr=sp.DEVNULL)
            if not result.returncode:
                data = json.loads(path.read_bytes())
                assert data["mode"] == mode and data["count"] == count and data["qa"] is qa_enabled
                assert 0 < data["startupMs"] < 60000 and 0 < data["footprintBytes"] <= data["peakBytes"]
                return data
            time.sleep(.2)
    raise RuntimeError(f"Missing {phase} measurement; check build and wired connection")


@contextmanager
def environment(mode, count, oversized=False):
    run = str(uuid4())
    values = {"NAP_BENCH_MODE": mode, "NAP_BENCH_COUNT": str(count), "NAP_BENCH_RUN": run,
              "NAP_BENCH_OVERSIZE": "1" if oversized else "0"}
    previous = os.environ.copy()
    try:
        os.environ.update({"DEVICECTL_CHILD_" + k: v for k, v in values.items()})
        yield run
    finally:
        os.environ.clear()
        os.environ.update(previous)


def snapshots(sid, count, samples):
    # A system overlay can temporarily deactivate the only foreground window.
    # Never mix samples from opposite sides of an interruption.
    for attempt in range(2):
        for _ in range(60):
            windows = qa.cli("capabilities.list", target=sid)
            if windows.get("activeWindows") != 0:
                break
            time.sleep(.2)
        assert windows.get("activeWindows") == 1, windows.get("error", "inactive")
        group = sample_group(sid, count, samples)
        if group is not None:
            return group
        print("inactive: discarded entire sample group", flush=True)
        time.sleep(.5)
    raise RuntimeError("Repeated loss of foreground window")


def sample_group(sid, count, samples):
    inventory = qa.tool("modules.list", target=sid)
    if inventory.get("error") == "inactive":
        return None
    assert len(inventory.get("modules", [])) == count, inventory.get("error", "catalog")
    elapsed = []
    for i in range(samples + 3):
        begin = time.monotonic_ns()
        response = qa.tool("state.snapshot", target=sid)
        ms = (time.monotonic_ns() - begin) / 1e6
        if response.get("error") == "inactive":
            return None
        state = response.get("state")
        assert state is not None and len(state) == 2 * count, response.get("error", "incomplete")
        for n in range(count):
            assert state[f"m{n}.ready"] is True and type(state[f"m{n}.generation"]) is int
            assert state[f"m{n}.generation"] == 1
        if i >= 3:
            elapsed.append(ms)
    return elapsed


def measure(args, mode, count):
    startup, start_memory, peaks, latency = [], [], [], []
    for _ in range(args.runs):
        with environment(mode, count) as run:
            if args.qa:
                with demo.session(args.device, mode) as sid:
                    first = metric(args.device, run, "start", mode, count, True)
                    latency.extend(snapshots(sid, count, args.samples))
                last = metric(args.device, run, "end", mode, count, True)
                assert qa.cli("state.snapshot", target=sid)["error"] == "offline"
            else:
                control(args.device, "process", "launch", "--terminate-existing", demo.BUNDLE, check=True)
                first = last = metric(args.device, run, "start", mode, count, False)
            startup.append(first["startupMs"])
            start_memory.append(first["footprintBytes"] / 1048576)
            peaks.append(last["peakBytes"] / 1048576)
    result = dict(mode=mode, modules=count, qa=args.qa, launches=args.runs,
                  startupMedianMs=round(statistics.median(startup), 3),
                  startFootprintMedianMiB=round(statistics.median(start_memory), 2),
                  maxPeakMiB=round(max(peaks), 2))
    if latency:
        result.update(samples=len(latency), p50Ms=round(statistics.median(latency), 3),
                      p95Ms=round(sorted(latency)[math.ceil(.95 * len(latency)) - 1], 3))
    print(json.dumps(result), flush=True)
    return result


def oversized(device, mode):
    with environment(mode, 100, oversized=True):
        with demo.session(device, mode) as sid:
            assert len(qa.cli("modules.list", target=sid)["modules"]) == 100
            reply = qa.tool("state.snapshot", target=sid)
            assert reply.get("error") == "invalidState" and "state" not in reply and "snapshotId" not in reply
            assert qa.cli("runtime.read", target=sid, objectId="m0", property="generation")["value"] == 1
        assert qa.cli("state.snapshot", target=sid)["error"] == "offline"
    print("PASS", mode, "overflow invalidState, live single-field read, revoke offline", flush=True)


def install(device, variant):
    app = Path(".build/module-scale", variant, "Build/Products/Debug-iphoneos/ModuleDemo.app")
    sp.run(["xcrun", "devicectl", "device", "install", "app", "--device", device,
            "--quiet", "--timeout", "60", str(app)], stdout=sp.DEVNULL, check=True, timeout=65)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--samples", type=int, default=40)
    args = parser.parse_args()
    if not __debug__ or not 1 <= args.runs <= 10 or not 20 <= args.samples <= 200:
        parser.error("Enable assertions, 1..10 launches and 20..200 samples per launch")
    from device import wired
    if not wired(args.device):
        parser.error("Use an exact, paired, wired CoreDevice identifier")

    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        os.environ["NAP_HOME"] = home
        host = sp.Popen([qa.NAP, "host"])
        qa.mcp = sp.Popen([qa.NAP, "mcp"], stdin=sp.PIPE, stdout=sp.PIPE, text=True)
        try:
            qa.wait_for(lambda: Path(home, "host.sock").exists())
            qa.rpc("initialize", protocolVersion="2025-06-18")
            for variant in ("baseline", "qa"):
                install(args.device, variant)
                args.qa = variant == "qa"
                for count in (10, 50, 100):
                    for mode in ("swift", "objc"):
                        measure(args, mode, count)
            for mode in ("swift", "objc"):
                oversized(args.device, mode)
        finally:
            for proc in (qa.mcp, host):
                proc.terminate()
                proc.wait()


if __name__ == "__main__":
    main()
