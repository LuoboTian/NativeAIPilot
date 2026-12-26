"""Verify approved state across fresh launches of an explicitly selected wired QA app."""
import argparse
import json
import os
from pathlib import Path
import re
import select
import subprocess as sp
import sys
import tempfile
import time
from uuid import UUID, uuid4

import nap_junit


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError
    return result


def load_steps(path):
    if path.stat().st_size > 131072:
        raise ValueError
    steps = json.loads(path.read_bytes(), object_pairs_hook=unique)
    if not isinstance(steps, list) or not 1 <= len(steps) <= 16:
        raise ValueError
    for step in steps:
        if not isinstance(step, dict) or step.keys() - {"name", "expect", "timeoutMs", "stableMs"}:
            raise ValueError
        if not re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_-]{0,31}", step.get("name", "")):
            raise ValueError
        expected = step.get("expect")
        if not isinstance(expected, dict) or not 1 <= len(expected) <= 32:
            raise ValueError
        for key, val in expected.items():
            if len(key) > 128 or not re.fullmatch(r"[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*", key):
                raise ValueError
            if not (val is None or type(val) is bool or type(val) is int and 0 <= val <= 2147483647
                    or isinstance(val, str) and re.fullmatch("[A-Za-z][A-Za-z0-9_-]{0,63}", val)):
                raise ValueError
        stable, timeout = step.get("stableMs", 0), step.get("timeoutMs", 3000)
        if type(stable) is not int or type(timeout) is not int or not 0 <= stable < timeout <= 10000 or stable > 5000:
            raise ValueError
    return steps


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(4)
        except sp.TimeoutExpired:
            proc.kill()
            proc.wait()


def verify(args, env, step, seen):
    def call(method, **params):
        result = sp.run([args.nap, method, json.dumps(params)], env=env, capture_output=True, timeout=14)
        return json.loads(result.stdout)

    proc = sp.Popen([sys.executable, str(Path(__file__).with_name("device.py")),
                     "--device", args.device, "--bundle", args.bundle, "--nap", args.nap],
                    env={**env, "DEVICECTL_CHILD_NAP_QA_STEP": step["name"]},
                    stdout=sp.PIPE, stderr=sp.DEVNULL)
    try:
        if not select.select([proc.stdout], [], [], 30)[0]:
            return {"error": "launchTimeout"}
        sid = proc.stdout.readline(64).decode().strip()
        if not sid:
            return {"error": "launchFailed"}
        if str(UUID(sid)) != sid or sid in seen:
            return {"error": "invalidSession"}
        seen.add(sid)
        try:
            reply = call("state.verify", target=sid, **{k: v for k, v in step.items() if k != "name"})
        finally:
            revoked = call("revoke", target=sid)
        if revoked.get("revoked") != sid:
            return {"error": "offline" if revoked.get("error") == "offline" else "revokeFailed"}
        if proc.wait(8) != 0 or call("state.read", target=sid).get("error") != "offline":
            return {"error": "revokeFailed"}
        return reply
    finally:
        stop(proc)
        proc.stdout.close()


def run(args, steps, env):
    report = {"passed": False, "checks": []}
    seen = set()
    for number in range(1, args.rounds + 1):
        launch_env = {**env, "DEVICECTL_CHILD_NAP_QA_ROUND": str(uuid4())}
        for index, step in enumerate(steps, 1):
            check = {"round": number, "step": index}
            report["checks"].append(check)
            start = time.monotonic()
            try:
                result = verify(args, launch_env, step, seen)
            except (sp.SubprocessError, OSError, ValueError):
                result = {"error": "bridgeFailed"}
            check["elapsedMs"] = round(1000 * (time.monotonic() - start))
            if result.get("verified") is not True or "error" in result:
                code = result.get("error")
                check["error"] = code if code in (
                    "denied", "offline", "invalidState", "inactive", "ambiguousWindow", "unsupported",
                    "readTimeout", "notStable", "stateMismatch", "busy", "launchFailed", "launchTimeout",
                    "invalidSession", "revokeFailed", "bridgeFailed", "hostUnavailable", "invalidArguments"
                ) else "readFailed"
                failures = result.get("failed", [])
                for item in failures if isinstance(failures, list) else []:
                    if not isinstance(item, dict) or not isinstance(item.get("field"), str):
                        continue
                    if item["field"] in step["expect"] and item.get("reason") in ("missing", "wrongType", "mismatch"):
                        check.setdefault("failed", []).append({
                            "fieldIndex": list(step["expect"]).index(item["field"]) + 1, "reason": item["reason"]})
                return report
    report["passed"] = True
    return report


def execute(args, steps):
    with tempfile.TemporaryDirectory(dir="/tmp") as home:
        env = {**os.environ, "NAP_HOME": home}
        host = sp.Popen([args.nap, "host"], env=env, stderr=sp.DEVNULL)
        try:
            for _ in range(100):
                if Path(home, "host.sock").exists():
                    return run(args, steps, env)
                if host.poll() is not None:
                    break
                time.sleep(.05)
            raise OSError
        finally:
            stop(host)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec", type=Path, required=True)
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--device")
    parser.add_argument("--bundle")
    parser.add_argument("--nap", default="nap")
    parser.add_argument("--report", type=Path)
    nap_junit.options(parser)
    args = parser.parse_args()
    if args.skip and not args.junit:
        parser.error("--skip requires --junit")
    if not args.skip and not (args.device and args.bundle):
        parser.error("--device and --bundle are required to run")
    if args.junit and args.report and (args.junit == args.report or args.report.exists()):
        parser.error("Choose different, new report paths")
    try:
        steps = load_steps(args.spec)
        if not 1 <= args.rounds <= 100 or (args.bundle and not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.bundle)):
            raise ValueError
    except (ValueError, TypeError, RecursionError, OSError):
        parser.error("Invalid audit configuration")
    plan = (("check", r, s) for r in range(1, args.rounds + 1) for s in range(1, len(steps) + 1))
    results = nap_junit.Results("audit", plan)
    try:
        with nap_junit.private_output(args.junit) as xml, nap_junit.private_output(args.report) as output:
            if args.skip:
                report = {"passed": False, "skipped": True, "checks": []}
            else:
                try:
                    report = execute(args, steps)
                except (OSError, sp.SubprocessError):
                    if not args.junit:
                        parser.error("Cannot start host")
                    report = {"passed": False, "checks": [{"round": 1, "step": 1, "error": "hostUnavailable"}]}
                for check in report["checks"]:
                    status = "pass"
                    if "error" in check:
                        status = "failure" if check["error"] in ("stateMismatch", "notStable") else "error"
                    elapsed = check.get("elapsedMs")
                    results.record(status, elapsed / 1000 if elapsed is not None else None)
            code = results.finish(xml, args.skip)
            if output:
                print(json.dumps(report), file=output)
            print(json.dumps(report))
            # Preserve the original JSON-only status for existing CI callers.
            return code if args.junit else int(not report["passed"])
    except OSError:
        parser.error("Cannot create a new report")


if __name__ == "__main__":
    sys.exit(main())
