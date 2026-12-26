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
                for item in result.get("failed", []):
                    if item.get("field") in step["expect"] and item.get("reason") in ("missing", "wrongType", "mismatch"):
                        check.setdefault("failed", []).append({
                            "fieldIndex": list(step["expect"]).index(item["field"]) + 1, "reason": item["reason"]})
                return report
    report["passed"] = True
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec", type=Path, required=True)
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--nap", default="nap")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    try:
        steps = load_steps(args.spec)
        if not 1 <= args.rounds <= 100 or not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.bundle):
            raise ValueError
    except (ValueError, TypeError, RecursionError, OSError):
        parser.error("Invalid audit configuration")
    try:
        with tempfile.TemporaryDirectory(dir="/tmp") as home:
            env = {**os.environ, "NAP_HOME": home}
            output = open(args.report, "x", opener=lambda p, flags: os.open(p, flags, 0o600)) if args.report else None
            try:
                host = sp.Popen([args.nap, "host"], env=env, stderr=sp.DEVNULL)
                try:
                    for _ in range(100):
                        if Path(home, "host.sock").exists():
                            break
                        time.sleep(.05)
                    else:
                        raise OSError
                    report = run(args, steps, env)
                finally:
                    stop(host)
                if output:
                    print(json.dumps(report), file=output)
                print(json.dumps(report))
                return int(not report["passed"])
            finally:
                if output:
                    output.close()
    except OSError:
        parser.error("Cannot start host or create a new report")


if __name__ == "__main__":
    sys.exit(main())
