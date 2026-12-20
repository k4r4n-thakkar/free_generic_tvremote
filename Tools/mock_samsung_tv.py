#!/usr/bin/env python3
"""Minimal Samsung Tizen TV mock for Simulator testing.

Serves /api/v2/ and the remote-control WebSocket on port 8001.
"""

from __future__ import annotations

import base64
import hashlib
import json
import socket
import struct
import threading
from typing import Optional
from urllib.parse import parse_qs, unquote, urlparse

HOST = "0.0.0.0"
PORT = 8001
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
TOKEN = "mock-samsung-token"

state = {
    "volume": 12,
    "muted": False,
    "powered": True,
    "app": "Home",
}

DEVICE_INFO = {
    "device": {
        "name": "Mock Samsung TV",
        "modelName": "Mock Tizen",
        "manufacturer": "Samsung",
        "OS": "Tizen",
        "PowerState": "on",
        "TokenAuthSupport": "true",
        "wifiMac": "11:22:33:44:55:66",
    }
}


def log(message: str) -> None:
    print(message, flush=True)


def recvn(conn: socket.socket, count: int) -> bytes:
    data = b""
    while len(data) < count:
        chunk = conn.recv(count - len(data))
        if not chunk:
            return b""
        data += chunk
    return data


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


def parse_request(raw: bytes) -> tuple[str, str, dict[str, str]]:
    text = raw.decode("utf-8", errors="replace")
    lines = text.split("\r\n")
    first = lines[0].split(" ") if lines else []
    method = first[0] if first else "GET"
    path = first[1] if len(first) >= 2 else "/"
    headers: dict[str, str] = {}
    for line in lines[1:]:
        if ":" in line:
            key, value = line.split(":", 1)
            headers[key.strip().lower()] = value.strip()
    return method, path, headers


def send_http(conn: socket.socket, status: str, body: bytes, content_type: str) -> None:
    headers = (
        f"HTTP/1.1 {status}\r\n"
        f"Content-Type: {content_type}\r\n"
        f"Content-Length: {len(body)}\r\n"
        "Connection: close\r\n"
        "\r\n"
    )
    conn.sendall(headers.encode("ascii") + body)


def handle_http(conn: socket.socket, method: str, path: str) -> None:
    parsed = urlparse(path)
    if method == "GET" and parsed.path.startswith("/api/v2"):
        DEVICE_INFO["device"]["PowerState"] = "on" if state["powered"] else "standby"
        body = json.dumps(DEVICE_INFO).encode("utf-8")
        send_http(conn, "200 OK", body, "application/json")
        log(f"Samsung device info {parsed.path}")
        return
    if method == "POST" and parsed.path.startswith("/api/v2/applications/"):
        app_id = unquote(parsed.path.rsplit("/", 1)[-1])
        state["app"] = app_id
        log(f"Launch {app_id}")
        send_http(conn, "200 OK", b"", "text/plain")
        return
    send_http(conn, "404 Not Found", b"", "text/plain")


def handle_websocket(conn: socket.socket, path: str, headers: dict[str, str], address) -> None:
    key = headers.get("sec-websocket-key", "")
    accept = base64.b64encode(hashlib.sha1((key + GUID).encode("ascii")).digest()).decode("ascii")
    conn.sendall(
        (
            "HTTP/1.1 101 Switching Protocols\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Accept: {accept}\r\n"
            "\r\n"
        ).encode("ascii")
    )
    query = parse_qs(urlparse(path).query)
    log(f"Samsung websocket from {address} token={query.get('token', [''])[0]}")
    send_json(
        conn,
        {
            "event": "ms.channel.connect",
            "data": {"id": "mock", "token": TOKEN},
        },
    )
    while True:
        text = read_frame(conn)
        if text is None:
            break
        try:
            message = json.loads(text)
        except json.JSONDecodeError:
            log(f"Non-JSON: {text}")
            continue
        params = message.get("params") or {}
        event = params.get("event")
        if event == "ed.installedApp.get":
            send_json(
                conn,
                {
                    "event": "ed.installedApp.get",
                    "data": {
                        "data": [
                            {"appId": "3201907018807", "name": "Netflix"},
                            {"appId": "111299001912", "name": "YouTube"},
                        ]
                    },
                },
            )
            continue
        if event == "ed.apps.launch":
            app_id = (params.get("data") or {}).get("appId", "")
            state["app"] = app_id
            log(f"Launch {app_id}")
            continue
        key_name = params.get("DataOfCmd") or params.get("Cmd") or params.get("TypeOfRemote")
        log(f"Samsung command {key_name} {params}")
        if key_name == "KEY_VOLUP":
            state["volume"] = min(100, state["volume"] + 1)
        elif key_name == "KEY_VOLDOWN":
            state["volume"] = max(0, state["volume"] - 1)
        elif key_name == "KEY_MUTE":
            state["muted"] = not state["muted"]
        elif key_name in {"KEY_POWER", "KEY_POWEROFF"}:
            state["powered"] = not state["powered"] if key_name == "KEY_POWER" else False


def client_thread(conn: socket.socket, address) -> None:
    try:
        raw = recv_until(conn, b"\r\n\r\n")
        if not raw:
            return
        method, path, headers = parse_request(raw)
        upgrade = headers.get("upgrade", "").lower()
        if upgrade == "websocket" or "/api/v2/channels" in path:
            handle_websocket(conn, path, headers, address)
        else:
            handle_http(conn, method, path)
    except Exception as error:
        log(f"Samsung client error: {error}")
    finally:
        conn.close()


def main() -> None:
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((HOST, PORT))
    server.listen(8)
    log(f"Mock Samsung TV listening on http://127.0.0.1:{PORT}")
    log("In the Simulator, tap Add IP, choose Samsung TV, and enter 127.0.0.1")
    while True:
        conn, address = server.accept()
        threading.Thread(target=client_thread, args=(conn, address), daemon=True).start()


if __name__ == "__main__":
    main()
