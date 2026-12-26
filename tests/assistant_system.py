"""Start or check a manual AssistantDemo probe. Only reads this run's aggregate counters."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
from uuid import UUID, uuid4

BUNDLE = "org.nativeaipilot.AssistantDemo"
REQUIRED = {"lock": {"lockedOC", "lockedSwift"}, "system": {"systemOC", "systemSwift"}}


def proof(device, token):
    with tempfile.TemporaryDirectory() as folder:
        for index in range(6):
            path = Path(folder, str(index))
            copy = subprocess.run([
                "xcrun", "devicectl", "device", "copy", "from", "--device", device,
                "--quiet", "--timeout", "12", "--domain-type", "appDataContainer",
                "--domain-identifier", BUNDLE, "--source", f"tmp/studio-proof-{token}.json",
                "--destination", str(path)
            ], timeout=18, stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
            if not copy.returncode:
                counts = json.loads(path.read_bytes())
                if (isinstance(counts, dict) and counts.keys() <= {
                        "started", "lockedSwift", "lockedOC", "systemOC", "systemSwift", "locked",
                        "denied", "failed", "unexpectedAccess", "unexpectedFailure", "noLockSignal"
                } and all(type(n) is int and n > 0 for n in counts.values())):
                    return counts
                raise ValueError("Unexpected probe data")
            time.sleep(.4)
    raise SystemExit("No evidence found. Check the QA build, run number and USB connection.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=REQUIRED)
    parser.add_argument("--device", type=UUID, required=True)
    op = parser.add_mutually_exclusive_group(required=True)
    op.add_argument("--start", action="store_true")
    op.add_argument("--check", type=UUID, metavar="RUN")
    args = parser.parse_args()
    token = str(args.check or uuid4()).upper()
    device = str(args.device).upper()
    if args.start:
        env = dict(os.environ, DEVICECTL_CHILD_NAP_STUDIO_PROBE=args.mode, DEVICECTL_CHILD_NAP_STUDIO_RUN=token)
        # Do not let an earlier automated session replace the user's permission or service choice.
        env.pop("DEVICECTL_CHILD_NAP_DEVICE_SESSION", None)
        env.pop("DEVICECTL_CHILD_NAP_STUDIO_MODE", None)
        subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", device,
                        "--quiet", "--timeout", "20", "--terminate-existing", BUNDLE],
                       env=env, check=True, timeout=25, stdout=subprocess.DEVNULL)
    counts = proof(device, token)
    if args.start and counts == {"started": 1}:
        print("Ready for", args.mode, "manual check. After completing it use --check", token)
        return
    print(args.mode, counts)
    required = REQUIRED[args.mode] | {"started"}
    allowed = required | ({"denied"} if args.mode == "system" else set())
    if args.start or not required <= counts.keys() <= allowed:
        raise SystemExit("Manual verification incomplete or unexpected behavior detected.")
    print("PASS", args.mode)


if __name__ == "__main__":
    main()
