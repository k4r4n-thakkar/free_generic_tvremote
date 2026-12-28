#!/usr/bin/env python3
"""Minimal Roku ECP mock for Simulator testing."""

from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote

HOST = "0.0.0.0"
PORT = 8060

state = {
    "volume": 14,
    "muted": False,
    "powered": True,
    "app": "Home",
}


def log(message: str) -> None:
    print(message, flush=True)


class RokuHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args) -> None:
        return

    def do_GET(self) -> None:
        if self.path.startswith("/query/device-info"):
            body = """<?xml version="1.0" encoding="UTF-8" ?>
<device-info>
  <user-device-name>Mock Roku TV</user-device-name>
  <model-name>Mock Roku</model-name>
  <wifi-mac>aa:bb:cc:dd:ee:11</wifi-mac>
  <power-mode>PowerOn</power-mode>
  <vendor-name>Roku</vendor-name>
  <supports-private-listening>true</supports-private-listening>
</device-info>
""".encode("utf-8")
            self._send(200, body, "text/xml")
            return
        if self.path.startswith("/query/apps"):
            body = """<?xml version="1.0" encoding="UTF-8" ?>
<apps>
  <app id="12">Netflix</app>
  <app id="837">YouTube</app>
</apps>
""".encode("utf-8")
            self._send(200, body, "text/xml")
            return
        if self.path.startswith("/query/active-app"):
            body = f"""<?xml version="1.0" encoding="UTF-8" ?>
<active-app>
  <app>{state["app"]}</app>
</active-app>
""".encode("utf-8")
            self._send(200, body, "text/xml")
            return
        self.send_error(404)

    def do_POST(self) -> None:
        if self.path.startswith("/keypress/"):
            key = unquote(self.path.split("/keypress/", 1)[1])
            log(f"Roku key {key}")
            if key == "VolumeUp":
                state["volume"] = min(100, state["volume"] + 1)
            elif key == "VolumeDown":
                state["volume"] = max(0, state["volume"] - 1)
            elif key == "VolumeMute":
                state["muted"] = not state["muted"]
            elif key == "PowerOff":
                state["powered"] = False
            elif key in {"PowerOn", "Power"}:
                state["powered"] = True
            elif key == "Home":
                state["app"] = "Home"
            self._send(200, b"", "text/plain")
            return
        if self.path.startswith("/launch/"):
            app_id = self.path.split("/launch/", 1)[1]
            state["app"] = app_id
            log(f"Roku launch {app_id}")
            self._send(200, b"", "text/plain")
            return
        self.send_error(404)

    def _send(self, status: int, body: bytes, content_type: str) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)


def main() -> None:
    server = ThreadingHTTPServer((HOST, PORT), RokuHandler)
    log(f"Mock Roku TV listening on http://127.0.0.1:{PORT}")
    log("In the Simulator, tap Add IP, choose Roku TV, and enter 127.0.0.1")
    server.serve_forever()


if __name__ == "__main__":
    main()
