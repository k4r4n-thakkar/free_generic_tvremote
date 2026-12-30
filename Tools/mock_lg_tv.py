#!/usr/bin/env python3
"""Minimal LG webOS TV mock for Simulator testing.

Listens on ws://0.0.0.0:3000, accepts pairing, and logs remote commands.
"""

from __future__ import annotations

import base64
import hashlib
import json
import socket
import struct
import threading
from typing import Optional

HOST = "0.0.0.0"
PORT = 3000
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
CLIENT_KEY = "mock-lg-client-key"
PAIRING_PIN = "12345678"
CURRENT_HOST = f"127.0.0.1:{PORT}"

state = {
    "volume": 18,
    "muted": False,
    "powered": True,
    "app": "com.webos.app.home",
    "channel": 7,
}


def log(message: str) -> None:
    print(message, flush=True)


def recv_until(conn: socket.socket, marker: bytes) -> bytes:
    data = b""
    while marker not in data:
        chunk = conn.recv(4096)
        if not chunk:
            break
        data += chunk
    return data


def read_frame(conn: socket.socket) -> Optional[str]:
    header = recvn(conn, 2)
    if not header:
        return None
    opcode = header[0] & 0x0F
    masked = (header[1] & 0x80) != 0
    length = header[1] & 0x7F
    if length == 126:
        length = struct.unpack("!H", recvn(conn, 2))[0]
    elif length == 127:
        length = struct.unpack("!Q", recvn(conn, 8))[0]
    mask = recvn(conn, 4) if masked else b""
    payload = recvn(conn, length)
    if masked:
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    if opcode == 0x8:
        return None
    if opcode == 0x9:
        send_frame(conn, payload, opcode=0xA)
        return read_frame(conn)
    return payload.decode("utf-8", errors="replace")


def recvn(conn: socket.socket, count: int) -> bytes:
    data = b""
    while len(data) < count:
        chunk = conn.recv(count - len(data))
        if not chunk:
            return b""
        data += chunk
    return data


def send_frame(conn: socket.socket, payload: bytes, opcode: int = 0x1) -> None:
    header = bytearray()
    header.append(0x80 | opcode)
    length = len(payload)
    if length < 126:
        header.append(length)
    elif length <= 0xFFFF:
        header.append(126)
        header.extend(struct.pack("!H", length))
    else:
        header.append(127)
        header.extend(struct.pack("!Q", length))
    conn.sendall(bytes(header) + payload)


def send_json(conn: socket.socket, payload: dict) -> None:
    send_frame(conn, json.dumps(payload).encode("utf-8"))


def handshake(conn: socket.socket) -> tuple[str, str]:
    request = recv_until(conn, b"\r\n\r\n").decode("utf-8", errors="replace")
    path = "/"
    host = f"127.0.0.1:{PORT}"
    first = request.split("\r\n", 1)[0]
    parts = first.split(" ")
    if len(parts) >= 2:
        path = parts[1]
    key = ""
    for line in request.split("\r\n"):
        lower = line.lower()
        if lower.startswith("sec-websocket-key:"):
            key = line.split(":", 1)[1].strip()
        elif lower.startswith("host:"):
            host = line.split(":", 1)[1].strip()
    accept = base64.b64encode(hashlib.sha1((key + GUID).encode("ascii")).digest()).decode("ascii")
    response = (
        "HTTP/1.1 101 Switching Protocols\r\n"
        "Upgrade: websocket\r\n"
        "Connection: Upgrade\r\n"
        f"Sec-WebSocket-Accept: {accept}\r\n"
        "\r\n"
    )
    conn.sendall(response.encode("ascii"))
    return path, host


def handle_ssap(conn: socket.socket, message: dict) -> None:
    msg_type = message.get("type")
    msg_id = message.get("id")
    if msg_type == "register":
        payload = message.get("payload") or {}
        pairing_type = str(payload.get("pairingType") or "PROMPT").upper()
        if payload.get("client-key") == CLIENT_KEY:
            send_json(
                conn,
                {
                    "type": "registered",
                    "id": msg_id,
                    "payload": {"client-key": CLIENT_KEY},
                },
            )
            log("Reconnected mock LG TV")
            return
        if pairing_type == "PIN":
            send_json(
                conn,
                {
                    "type": "response",
                    "id": msg_id,
                    "payload": {"pairingType": "PIN", "returnValue": True},
                },
            )
            log(f"Mock LG TV is showing pairing code {PAIRING_PIN}")
            return
        send_json(
            conn,
            {
                "type": "response",
                "id": msg_id,
                "payload": {"pairingType": "PROMPT", "returnValue": True},
            },
        )
        send_json(
            conn,
            {
                "type": "registered",
                "id": msg_id,
                "payload": {"client-key": CLIENT_KEY},
            },
        )
        log("Paired mock LG TV")
        return

    uri = message.get("uri", "")
    payload = message.get("payload") or {}
    log(f"SSAP {uri} {payload}")

    response = {"returnValue": True}
    if uri.endswith("/getVolume"):
        response.update({"volume": state["volume"], "muted": state["muted"]})
    elif uri.endswith("/volumeUp"):
        state["volume"] = min(100, state["volume"] + 1)
        response["volume"] = state["volume"]
    elif uri.endswith("/volumeDown"):
        state["volume"] = max(0, state["volume"] - 1)
        response["volume"] = state["volume"]
    elif uri.endswith("/setMute"):
        state["muted"] = bool(payload.get("mute"))
        response["mute"] = state["muted"]
    elif uri.endswith("/turnOff"):
        state["powered"] = False
    elif uri.endswith("/getForegroundAppInfo"):
        response["appId"] = state["app"]
    elif uri.endswith("/listLaunchPoints"):
        response["launchPoints"] = [
            {"id": "netflix", "title": "Netflix"},
            {"id": "youtube.leanback.v4", "title": "YouTube"},
            {"id": "com.webos.app.livetv", "title": "Live TV"},
        ]
    elif uri.endswith("/getExternalInputList"):
        response["devices"] = [
            {"id": "HDMI_1", "label": "HDMI 1"},
            {"id": "HDMI_2", "label": "HDMI 2"},
        ]
    elif uri.endswith("/switchInput"):
        state["app"] = payload.get("inputId", state["app"])
    elif uri.endswith("/launch"):
        state["app"] = payload.get("id", state["app"])
    elif uri.endswith("/channelUp"):
        state["channel"] += 1
    elif uri.endswith("/channelDown"):
        state["channel"] = max(1, state["channel"] - 1)
    elif uri.endswith("/getPointerInputSocket"):
        response["socketPath"] = f"ws://{CURRENT_HOST}/pointer"
    elif uri.endswith("/getinfo"):
        response["wifiInfo"] = {"macAddress": "AA:BB:CC:DD:EE:FF"}
    elif uri.endswith("/createToast"):
        log(f"Toast: {payload.get('message')}")
    elif uri.endswith("/insertText"):
        log(f"Typed: {payload.get('text')}")
    elif uri.endswith("/setPin"):
        pin = str(payload.get("pin") or "")
        if pin != PAIRING_PIN:
            send_json(conn, {"type": "error", "id": msg_id, "error": "Invalid PIN"})
            log("Rejected mock pairing code")
            return
        send_json(conn, {"type": "response", "id": msg_id, "payload": {"returnValue": True}})
        send_json(
            conn,
            {
                "type": "registered",
                "id": "register_0",
                "payload": {"client-key": CLIENT_KEY},
            },
        )
        log("Paired mock LG TV with PIN")
        return

    send_json(conn, {"type": "response", "id": msg_id, "payload": response})


def handle_pointer(text: str) -> None:
    log("Pointer " + text.replace("\n", " | "))


def client_thread(conn: socket.socket, address) -> None:
    try:
        global CURRENT_HOST
        path, host = handshake(conn)
        CURRENT_HOST = host
        log(f"Connection from {address} path={path}")
        while True:
            text = read_frame(conn)
            if text is None:
                break
            if path.startswith("/pointer"):
                handle_pointer(text)
                continue
            try:
                message = json.loads(text)
            except json.JSONDecodeError:
                log(f"Non-JSON message: {text}")
                continue
            handle_ssap(conn, message)
    except Exception as error:
        log(f"Client error: {error}")
    finally:
        conn.close()
        log(f"Closed {address}")


def main() -> None:
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((HOST, PORT))
    server.listen(8)
    log(f"Mock LG TV listening on ws://127.0.0.1:{PORT}")
    log("In the Simulator, tap Add IP and enter 127.0.0.1")
    while True:
        conn, address = server.accept()
        threading.Thread(target=client_thread, args=(conn, address), daemon=True).start()


if __name__ == "__main__":
    main()
