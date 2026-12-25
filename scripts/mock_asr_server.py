#!/usr/bin/env python3
"""Local Mock HTTP server for SnapFlow DeepSeek ASR contract smoke tests.
Binds 127.0.0.1 on an ephemeral port (writes port to <dir>/port).
Never used by the app at runtime; only by --asr-smoke.
"""
import argparse
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", required=True)
    args = parser.parse_args()
    root = Path(args.dir)
    root.mkdir(parents=True, exist_ok=True)

    state = {
        "mode": "ok",
        "lock": threading.Lock(),
        "counter": 0,
        "counters": {},
        "jsonl": root / "requests.jsonl",
    }

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass

        def _send(self, code, payload):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            try:
                self.send_response(code)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate")
                self.end_headers()
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass

        def do_GET(self):
            if self.path.startswith("/__count"):
                with state["lock"]:
                    count = state["counter"]
                self._send(200, {"count": count})
                return
            self._send(404, {"error": "not found"})

        def do_POST(self):
            if self.path.startswith("/__mode/"):
                mode = self.path.split("/__mode/", 1)[1].split("?", 1)[0]
                with state["lock"]:
                    state["mode"] = mode
                self._send(200, {"ok": True, "mode": mode})
                return

            if self.path.startswith("/v1/tools/asr"):
                length = int(self.headers.get("Content-Length", "0"))
                body = self.rfile.read(length) if length > 0 else b""
                ctype = self.headers.get("Content-Type", "")
                auth = self.headers.get("Authorization", "")
                header_blob = body[:2048]
                filenames = [x.decode("utf-8", "replace") for x in re.findall(rb'filename="([^"]+)"', body)]
                part_ctypes = [x.decode("ascii", "replace") for x in re.findall(rb"Content-Type: ([^\r\n]+)", body)]
                name_count = len(re.findall(rb'\bname="', body))
                has_model = re.search(rb'\bname="model"', body) is not None
                wav_ok = False
                idx = body.find(b"\r\n\r\n")
                if idx >= 0 and idx + 4 + 12 <= len(body):
                    start = idx + 4
                    wav_ok = body[start:start + 4] == b"RIFF" and body[start + 8:start + 12] == b"WAVE"

                with state["lock"]:
                    state["counter"] += 1
                    n = state["counter"]
                    mode = state["mode"]
                    fname = filenames[0] if filenames else f"req-{n}.wav"
                    key = (mode, fname)
                    state["counters"][key] = state["counters"].get(key, 0) + 1
                    hit = state["counters"][key]

                record = {
                    "n": n,
                    "method": self.command,
                    "path": self.path.split("?", 1)[0],
                    "query": self.path.split("?", 1)[1] if "?" in self.path else "",
                    "contentType": ctype,
                    "authorization": auth,
                    "nameCount": name_count,
                    "filenames": filenames,
                    "partContentTypes": part_ctypes,
                    "hasModelPart": has_model,
                    "wavHeaderOK": wav_ok,
                    "modeAtReceipt": mode,
                }
                with state["lock"]:
                    with open(state["jsonl"], "a", encoding="utf-8") as f:
                        f.write(json.dumps(record, ensure_ascii=False) + "\n")

                if mode == "ok":
                    self._send(200, {"text": f"{fname} 的识别文本"})
                    return
                if mode == "empty":
                    self._send(200, {"text": ""})
                    return
                if mode == "retry503":
                    if hit < 3:
                        self._send(503, {"error": "busy"})
                    else:
                        self._send(200, {"text": f"retry-ok-{fname}"})
                    return
                if mode == "fail503always":
                    self._send(503, {"error": "still busy"})
                    return
                if mode == "401":
                    self._send(401, {"error": "unauthorized"})
                    return
                if mode == "403":
                    self._send(403, {"error": "forbidden"})
                    return
                if mode == "402":
                    self._send(402, {"error": "payment required"})
                    return
                if mode == "balance":
                    self._send(400, {"error": {"message": "Insufficient Balance"}})
                    return
                if mode == "413":
                    self._send(413, {"error": "too large"})
                    return
                if mode == "400":
                    self._send(400, {"error": "bad format"})
                    return
                if mode == "flaky500":
                    if "segment-00002" in fname:
                        self._send(500, {"error": "injected failure for segment-00002"})
                    else:
                        self._send(200, {"text": f"识别:{fname}"})
                    return
                if mode == "slow":
                    time.sleep(30)
                    self._send(200, {"text": "slow done"})
                    return

                self._send(200, {"text": "ok"})

            else:
                self._send(404, {"error": "not found"})

    class Server(ThreadingHTTPServer):
        daemon_threads = True
        block_on_close = False
        allow_reuse_address = True

    server = Server(("127.0.0.1", 0), Handler)
    (root / "port").write_text(str(server.server_address[1]), encoding="utf-8")
    try:
        server.serve_forever(poll_interval=0.1)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
