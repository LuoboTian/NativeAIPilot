"""Connect only to the selected QA process via the local Mac USB multiplexer."""
import json
import plistlib
import socket
import struct
import threading
from contextlib import closing

from websockets.exceptions import ConnectionClosed


def mux():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(4)
    sock.connect("/var/run/usbmuxd")
    return sock


def exchange(sock, kind, **args):
    def take(n):
        data = bytearray()
        while len(data) < n:
            part = sock.recv(n - len(data))
            if not part:
                raise ConnectionError("USB service closed")
            data.extend(part)
        return bytes(data)

    data = plistlib.dumps(dict(MessageType=kind, ProgName="nap", ClientVersionString="nap/1", **args))
    sock.sendall(struct.pack("<4I", 16 + len(data), 1, 8, 1) + data)
    size, version, message, tag = struct.unpack("<4I", take(16))
    if (version, message, tag) != (1, 8, 1) or not 16 < size <= 1048576:
        raise ConnectionError("Invalid USB service response")
    return plistlib.loads(take(size - 16))


def usb_id(udid):
    with closing(mux()) as sock:
        devices = exchange(sock, "ListDevices")["DeviceList"]
    serial = udid.replace("-", "").lower()
    matches = [d["DeviceID"] for d in devices if d["Properties"].get("ConnectionType") == "USB"
               and d["Properties"]["SerialNumber"].replace("-", "").lower() == serial]
    if len(matches) != 1:
        raise ConnectionError("Selected iPhone is not uniquely present on USB")
    return matches[0]


def run(ws, device_id, port, sid, ticket):
    if not 1024 <= port <= 65535:
        raise ConnectionError("Invalid application port")
    with closing(mux()) as sock:
        result = exchange(sock, "Connect", DeviceID=device_id, PortNumber=socket.htons(port))
        if result.get("Number") != 0:
            raise ConnectionError("Unable to connect to the QA process")
        with sock.makefile("rb") as reader:
            sock.sendall(json.dumps(dict(ticket=ticket, sessionId=sid)).encode() + b"\n")
            if json.loads(reader.readline(512)).get("ready") != sid:
                raise ConnectionError("Application session mismatch")
            sock.settimeout(None)

            def forward():
                try:
                    while True:
                        frame = reader.readline(262146)
                        if not frame or len(frame) > 262145 or not frame.endswith(b"\n"):
                            break
                        ws.send(frame[:-1].decode())
                except (OSError, ConnectionClosed, UnicodeError):
                    pass
                finally:
                    ws.close()

            thread = threading.Thread(target=forward, daemon=True)
            thread.start()
            print(sid, flush=True)
            try:
                while True:
                    command = ws.recv(timeout=110)
                    sock.sendall(command.encode() + b"\n")
            except (ConnectionClosed, TimeoutError, OSError, KeyboardInterrupt):
                pass
            finally:
                # EOF revokes the session. A lost action is never sent again.
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                thread.join(timeout=2)
