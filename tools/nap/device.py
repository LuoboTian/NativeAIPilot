"""Bridge one explicitly selected, paired iOS Debug app to a local nap host."""
import argparse
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

import usb_stream
from uuid import uuid4

from websockets.sync.client import connect
from websockets.exceptions import ConnectionClosed


def wired(identifier):
    # CoreDevice may switch to wireless without terminating a paired session.
    data = sp.check_output(["xcrun", "devicectl", "list", "devices", "--quiet",
                            "--timeout", "5", "--json-output", "-"])
    for entry in json.loads(data)["result"]["devices"]:
        if entry["identifier"] == identifier:
            link = entry["connectionProperties"]
            return link.get("transportType") == "wired" and link.get("pairingState") == "paired"
    return False


def bridge(device, bundle, alias, nap, transport):
    def control(*args, env=None, check=True):
        return sp.run(["xcrun", "devicectl", "device", *args[:2], "--device", device,
                       "--timeout", "10", "--quiet", *args[2:]], check=check, env=env, stdout=sp.DEVNULL)

    with tempfile.TemporaryDirectory() as info:
        details = Path(info, "details.json")
        control("info", "details", "--json-output", str(details))
        selected = json.loads(details.read_text())["result"]
        device = selected["identifier"]
        connection = selected["connectionProperties"]
        if connection.get("transportType") != "wired" or connection.get("pairingState") != "paired":
            raise RuntimeError("Select a paired iPhone connected by cable")

    domain = ["--domain-type", "appDataContainer", "--domain-identifier", bundle]
    pair = json.loads(sp.check_output([nap, "pair", json.dumps({"alias": alias})]))
    with connect(f'ws://127.0.0.1:{pair["port"]}/', proxy=None, ping_interval=None) as ws, \
            tempfile.TemporaryDirectory() as folder:
        ws.send(json.dumps(dict(version=1, ticket=pair["ticket"], bundle=bundle, instance=str(uuid4()))))
        sid = json.loads(ws.recv(timeout=4))["sessionId"]
        env = {**os.environ, "DEVICECTL_CHILD_NAP_DEVICE_SESSION": sid}
        env.pop("DEVICECTL_CHILD_NAP_STREAM", None)
        if transport == "usb":
            usb = usb_stream.usb_id(selected["hardwareProperties"]["udid"])
            ticket = str(uuid4())
            env["DEVICECTL_CHILD_NAP_STREAM"] = ticket
        control("process", "launch", "--terminate-existing", bundle, env=env)
        if transport == "usb":
            port = Path(folder, "port")
            for _ in range(12):
                time.sleep(0.2)
                if not wired(device):
                    raise ConnectionError("USB connection lost")
                result = control("copy", "from", *domain, "--source", "tmp/nap-port-" + sid,
                                 "--destination", str(port), check=False)
                if result.returncode == 0:
                    return usb_stream.run(ws, usb, int(port.read_text()), sid, ticket)
            raise ConnectionError("No QA stream. Check the build or explicitly select --transport files.")
        prefix = f"tmp/nap-{sid}/"
        local = Path(folder, "command.json")
        index = 0

        def send(command):
            if not wired(device):
                raise ConnectionError("Paired USB connection lost")
            local.write_text(command)
            control("copy", "to", *domain, "--source", str(local), "--destination", prefix + f"in-{index}")

        print(sid, flush=True)
        try:
            while True:
                command = ws.recv(timeout=110)
                send(command)  # Never resend an action, even if the reply is missing.
                reply = Path(folder, f"out-{index}")
                for _ in range(3):
                    if not wired(device):
                        raise ConnectionError("Paired USB connection lost")
                    result = control("copy", "from", *domain, "--source", prefix + reply.name,
                                     "--destination", str(reply), check=False)
                    if result.returncode == 0:
                        break
                else:
                    raise ConnectionError("Device response unavailable")
                response = reply.read_text()
                reply.unlink()
                index += 1
                ws.send(response)
        except (ConnectionClosed, TimeoutError, KeyboardInterrupt):
            pass
        except (ConnectionError, sp.CalledProcessError):
            # Never issue further transfers, including stop, on a failed link.
            return
        # The app also expires the directory after 120 seconds without a request.
        try:
            send(json.dumps(dict(method="stop", version=1, sessionId=sid, requestId=str(uuid4()))))
        except (ConnectionError, sp.CalledProcessError):
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--alias", default="device")
    parser.add_argument("--nap", default="nap")
    parser.add_argument("--transport", choices=["usb", "files"], default="usb")
    args = parser.parse_args()
    bridge(args.device, args.bundle, args.alias, args.nap, args.transport)
