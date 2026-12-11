#!/usr/bin/env python3
"""Z20 录音机后端（纯标准库）。

接口：
  GET  /                     -> index.html
  GET  /api/state            -> {recording, elapsed, name}
  POST /api/start            -> 开始录音（parecord 走 PA 默认输入口 = 内置麦）
  POST /api/stop             -> 停止并转成 wav，返回 {name, duration, size}
  GET  /api/list             -> [{name, duration, size, mtime}]
  GET  /api/file/<name>      -> 下载/播放 wav（支持 Range）
  DELETE /api/file/<name>    -> 删除录音
"""
import json
import os
import re
import signal
import subprocess
import threading
import time
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
STATIC = os.path.join(HERE, "static")
PORT = int(os.environ.get("RECORDER_PORT", "8810"))
REC_DIR = os.environ.get("RECORDER_DIR") or os.path.join(os.path.expanduser("~"), "Music", "Recordings")
os.makedirs(REC_DIR, exist_ok=True)

RATE = 48000
CHANNELS = 1
NAME_RE = re.compile(r"^rec_[0-9_\-]+\.wav$")

lock = threading.Lock()
proc = None
raw_path = None
started_at = 0.0


def _env():
    env = dict(os.environ)
    env.setdefault("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
    return env


def start_recording():
    global proc, raw_path, started_at
    with lock:
        if proc is not None and proc.poll() is None:
            return False, "already recording"
        raw_path = "/tmp/z20rec_%d.raw" % int(time.time())
        if os.path.exists(raw_path):
            os.unlink(raw_path)
        log = open("/tmp/z20rec.log", "ab")
        proc = subprocess.Popen(
            ["parecord", "--device=source.primary_input",
             "--format=s16le", "--rate=%d" % RATE, "--channels=%d" % CHANNELS,
             "--raw", raw_path],
            env=_env(), stdout=log, stderr=log, start_new_session=True)
        started_at = time.time()
        return True, ""


def stop_recording():
    global proc, raw_path, started_at
    with lock:
        p = proc
        raw = raw_path
        started = started_at
        proc = None
        raw_path = None
        started_at = 0.0
    if p is None:
        return None
    if p.poll() is None:
        try:
            p.send_signal(signal.SIGTERM)
            p.wait(timeout=5)
        except Exception:
            try:
                p.kill()
            except Exception:
                pass
    if not raw or not os.path.exists(raw):
        return None
    stamp = time.strftime("%Y%m%d_%H%M%S", time.localtime(started or time.time()))
    name = "rec_%s.wav" % stamp
    dest = os.path.join(REC_DIR, name)
    n = 1
    while os.path.exists(dest):
        name = "rec_%s-%d.wav" % (stamp, n)
        dest = os.path.join(REC_DIR, name)
        n += 1
    with open(raw, "rb") as f:
        data = f.read()
    os.unlink(raw)
    with wave.open(dest, "wb") as w:
        w.setnchannels(CHANNELS)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(data)
    dur = (len(data) // 2) / float(RATE)
    return {"name": name, "duration": round(dur, 1), "size": os.path.getsize(dest)}


def wav_duration(path):
    try:
        with open(path, "rb") as f:
            head = f.read(44)
        if len(head) >= 44 and head[:4] == b"RIFF":
            data_size = int.from_bytes(head[40:44], "little")
            return round(data_size / float(2 * 48000), 1)
    except Exception:
        pass
    return 0.0


def list_files():
    out = []
    for fn in os.listdir(REC_DIR):
        if not NAME_RE.match(fn):
            continue
        full = os.path.join(REC_DIR, fn)
        try:
            st = os.stat(full)
        except OSError:
            continue
        out.append({"name": fn, "duration": wav_duration(full),
                    "size": st.st_size, "mtime": int(st.st_mtime)})
    out.sort(key=lambda x: x["mtime"], reverse=True)
    return out


class Handler(BaseHTTPRequestHandler):
    server_version = "Z20Recorder/1.0"

    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body=b"", ctype="application/json", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _json(self, obj, code=200):
        self._send(code, json.dumps(obj).encode(), "application/json")

    def do_GET(self):
        p = self.path.split("?")[0]
        if p in ("/", "/index.html"):
            with open(os.path.join(STATIC, "index.html"), "rb") as f:
                self._send(200, f.read(), "text/html; charset=utf-8")
        elif p == "/api/state":
            r = proc is not None and proc.poll() is None
            el = round(time.time() - started_at, 1) if r else 0
            self._json({"recording": r, "elapsed": el})
        elif p == "/api/list":
            self._json(list_files())
        elif p.startswith("/api/file/"):
            name = os.path.basename(p[len("/api/file/"):])
            if not NAME_RE.match(name):
                return self._json({"error": "bad name"}, 400)
            full = os.path.join(REC_DIR, name)
            if not os.path.exists(full):
                return self._json({"error": "not found"}, 404)
            self._serve_wav(full)
        else:
            self._json({"error": "not found"}, 404)

    def do_POST(self):
        p = self.path.split("?")[0]
        if p == "/api/start":
            ok, msg = start_recording()
            self._json({"ok": ok, "error": msg}, 200 if ok else 409)
        elif p == "/api/stop":
            info = stop_recording()
            if info is None:
                self._json({"ok": False, "error": "not recording"}, 409)
            else:
                self._json({"ok": True, **info})
        else:
            self._json({"error": "not found"}, 404)

    def do_DELETE(self):
        p = self.path.split("?")[0]
        if p.startswith("/api/file/"):
            name = os.path.basename(p[len("/api/file/"):])
            if not NAME_RE.match(name):
                return self._json({"error": "bad name"}, 400)
            full = os.path.join(REC_DIR, name)
            if os.path.exists(full):
                os.unlink(full)
                self._json({"ok": True})
            else:
                self._json({"error": "not found"}, 404)
        else:
            self._json({"error": "not found"}, 404)

    def _serve_wav(self, full):
        size = os.path.getsize(full)
        rng = self.headers.get("Range")
        start, end = 0, size - 1
        code = 200
        extra = {"Accept-Ranges": "bytes"}
        if rng:
            m = re.match(r"bytes=(\d*)-(\d*)", rng.strip())
            if m:
                if m.group(1):
                    start = int(m.group(1))
                    if m.group(2):
                        end = min(int(m.group(2)), size - 1)
                else:
                    start = max(0, size - int(m.group(2) or 0))
                code = 206
                extra["Content-Range"] = "bytes %d-%d/%d" % (start, end, size)
        length = end - start + 1
        self.send_response(code)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(length))
        self.send_header("Cache-Control", "no-store")
        for k, v in extra.items():
            self.send_header(k, v)
        self.end_headers()
        try:
            with open(full, "rb") as f:
                f.seek(start)
                remain = length
                while remain > 0:
                    chunk = f.read(min(65536, remain))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remain -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    srv.daemon_threads = True
    srv.serve_forever()


if __name__ == "__main__":
    main()
