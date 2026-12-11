#!/usr/bin/env python3
"""Lanshare 局域网互传 —— Ubuntu Touch 端服务

协议 v1（与鸿蒙端共用）：
  * UDP 8899 广播发现，每 1.5s 一次，收到他人广播后随机延迟单播回应
  * HTTP 同端口提供 REST API：配对、文本、文件、目录浏览
  * 消息按 JSONL 落盘，附件落在 ~/Downloads/lanshare

只用标准库，不引入任何第三方依赖（设备上没法 pip）。
"""

from __future__ import annotations

import hashlib
import http.client
import json
import mimetypes
import os
import random
import secrets
import socket
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PROTO = "lanshare"
PROTO_V = 1
UDP_PORT = 8899                      # 发现端口固定，HTTP 端口可被占用后顺延
HTTP_PORT = int(os.environ.get("LS_PORT", UDP_PORT))
HOME = os.path.expanduser("~")
DATA = os.path.join(HOME, ".local", "share", "lanshare")
INBOX = os.path.join(HOME, "Downloads", "lanshare")
STATE_FILE = os.path.join(DATA, "state.json")
MSG_FILE = os.path.join(DATA, "messages.jsonl")

DEFAULTS = {
    "id": "",
    "name": "Z20 · Ubuntu Touch",
    "pin": "",
    "tokens": [],          # 本机签发、且被对端使用的 token
    "peers": {},           # peerId -> {id,name,plat,ip,port,lastSeen,token}
    "port": UDP_PORT,
    "ts": 0,
}


def now_ms() -> int:
    return int(time.time() * 1000)


def jd(obj) -> str:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"))


def guess_mime(name: str) -> str:
    mt, _ = mimetypes.guess_type(name)
    return mt or "application/octet-stream"


def human_name() -> str:
    try:
        host = socket.gethostname()
    except Exception:
        host = "phablet"
    return "Z20 · Ubuntu Touch" if "phablet" in host else host


def local_ip() -> str:
    """取本机在 WiFi 上的地址；不真的发包。"""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(0.3)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        try:
            return socket.gethostbyname(socket.gethostname())
        except Exception:
            return "127.0.0.1"


# --------------------------------------------------------------------------- 存储


class Store:
    def __init__(self) -> None:
        os.makedirs(DATA, exist_ok=True)
        os.makedirs(INBOX, exist_ok=True)
        self.lock = threading.RLock()
        self.state = self._load_state()
        self.msgs: list[dict] = []
        self.seq = 0
        self._load_msgs()

    # ---- state
    def _load_state(self) -> dict:
        st = dict(DEFAULTS)
        try:
            with open(STATE_FILE, "r", encoding="utf-8") as f:
                st.update(json.load(f))
        except Exception:
            pass
        if not st.get("id"):
            st["id"] = secrets.token_hex(8)
        if not st.get("pin"):
            st["pin"] = "%04d" % random.randint(0, 9999)
        return st

    def save(self) -> None:
        with self.lock:
            tmp = STATE_FILE + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.state, f, ensure_ascii=False, indent=1)
            os.replace(tmp, STATE_FILE)

    # ---- messages
    def _load_msgs(self) -> None:
        if not os.path.exists(MSG_FILE):
            return
        with open(MSG_FILE, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    m = json.loads(line)
                except Exception:
                    continue
                self.msgs.append(m)
                self.seq = max(self.seq, int(m.get("seq", 0)))

    def append(self, msg: dict) -> dict:
        with self.lock:
            self.seq += 1
            msg["seq"] = self.seq
            msg.setdefault("ts", now_ms())
            self.msgs.append(msg)
            with open(MSG_FILE, "a", encoding="utf-8") as f:
                f.write(jd(msg) + "\n")
            return msg

    def update(self, seq: int, **kw) -> None:
        """更新消息字段并整体重写（消息量级小，简单可靠）。"""
        with self.lock:
            for m in self.msgs:
                if m.get("seq") == seq:
                    m.update(kw)
                    break
            tmp = MSG_FILE + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                for m in self.msgs:
                    f.write(jd(m) + "\n")
            os.replace(tmp, MSG_FILE)

    def find(self, mid: str) -> dict | None:
        with self.lock:
            for m in self.msgs:
                if m.get("mid") == mid:
                    return m
        return None

    # ---- peers
    def touch_peer(self, info: dict, ip: str, port: int) -> dict:
        pid = info.get("id") or ""
        if not pid or pid == self.state["id"]:
            return {}
        with self.lock:
            peers = self.state["peers"]
            p = peers.get(pid) or {}
            p.update(
                {
                    "id": pid,
                    "name": info.get("name") or p.get("name") or "未知设备",
                    "plat": info.get("plat") or p.get("plat") or "?",
                    "ip": ip,
                    "port": int(port or p.get("port") or UDP_PORT),
                    "lastSeen": now_ms(),
                }
            )
            p.setdefault("token", "")
            peers[pid] = p
            return p


STORE = Store()
ME = STORE.state


# --------------------------------------------------------------------------- 发现


class Beacon(threading.Thread):
    """UDP 广播：通告自己 + 监听别人，兼顾收发。"""

    daemon = True

    def __init__(self) -> None:
        super().__init__(name="beacon")
        self.running = True
        self.ip = local_ip()

    def payload(self) -> bytes:
        return jd(
            {
                "proto": PROTO,
                "v": PROTO_V,
                "id": ME["id"],
                "name": ME["name"],
                "plat": "ut",
                "port": ME.get("port") or HTTP_PORT,
                "pin": True,
            }
        ).encode("utf-8")

    def broadcasts(self) -> list[str]:
        out = ["255.255.255.255"]
        parts = self.ip.split(".")
        if len(parts) == 4:
            out.append(".".join(parts[:3] + ["255"]))
        return out

    def run(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        try:
            sock.bind(("0.0.0.0", UDP_PORT))
        except OSError:
            # 端口被占用（例如另一个实例）：仍可发送，发现降级为单向
            try:
                sock.bind(("0.0.0.0", 0))
            except OSError:
                return
        sock.settimeout(1.5)
        while self.running:
            self.ip = local_ip()
            try:
                for addr in self.broadcasts():
                    sock.sendto(self.payload(), (addr, UDP_PORT))
            except OSError:
                pass
            # 在 1.5s 窗口内收集别人的广播
            while self.running:
                try:
                    data, addr = sock.recvfrom(2048)
                except socket.timeout:
                    break
                except OSError:
                    break
                try:
                    info = json.loads(data.decode("utf-8", "replace"))
                except Exception:
                    continue
                if info.get("proto") != PROTO or info.get("id") == ME["id"]:
                    continue
                STORE.touch_peer(info, addr[0], info.get("port") or UDP_PORT)
                # 单播回应，让对方也能发现我（避免对端只听不发的情况）
                try:
                    sock.sendto(self.payload(), (addr[0], UDP_PORT))
                except OSError:
                    pass


# --------------------------------------------------------------------------- 对外请求


def call_peer(peer: dict, method: str, path: str, body: bytes | None = None,
              headers: dict | None = None, timeout: float = 20.0,
              body_file=None, body_len: int = 0):
    """访问对端 HTTP API，返回 (status, dict)。"""
    hdrs = {
        "X-Token": peer.get("token") or "",
        "X-LS-Id": ME["id"],
        "X-LS-Name": urllib.parse.quote(ME["name"]),
    }
    if headers:
        hdrs.update(headers)
    conn = http.client.HTTPConnection(peer["ip"], int(peer["port"]), timeout=timeout)
    try:
        if body_file is not None:
            hdrs["Content-Length"] = str(body_len)
            conn.request(method, path, body=body_file, headers=hdrs)
        else:
            if body is not None:
                hdrs.setdefault("Content-Type", "application/json")
                hdrs["Content-Length"] = str(len(body))
            conn.request(method, path, body=body, headers=hdrs)
        resp = conn.getresponse()
        raw = resp.read()
        try:
            data = json.loads(raw.decode("utf-8")) if raw else {}
        except Exception:
            data = {"raw": raw[:200].decode("utf-8", "replace")}
        return resp.status, data
    finally:
        conn.close()


def _reverse_pair(peer_id: str, back_pin: str) -> None:
    """对端主动配对成功后，反向配对一次，拿到访问对端用的 token。"""
    peer = ME["peers"].get(peer_id)
    if not peer:
        return
    try:
        st, d = call_peer(
            {"ip": peer["ip"], "port": peer["port"], "token": ""},
            "POST", "/api/pair",
            body=jd({"pin": back_pin,
                     "from": {"id": ME["id"], "name": ME["name"], "plat": "ut",
                              "port": ME.get("port")}}).encode(),
            timeout=10)
        if st == 200 and d.get("ok"):
            with STORE.lock:
                ME["peers"][peer_id]["token"] = d["token"]
                STORE.save()
    except Exception:
        pass


def send_text_worker(seq: int, peer: dict, text: str, mid: str) -> None:
    body = jd({"mid": mid, "text": text, "ts": now_ms(),
               "from": {"id": ME["id"], "name": ME["name"], "plat": "ut"}}).encode()
    try:
        status, data = call_peer(peer, "POST", "/api/text", body=body, timeout=15)
        ok = status == 200 and data.get("ok")
        STORE.update(seq, state="ok" if ok else "failed",
                     err="" if ok else f"HTTP {status}")
    except Exception as e:
        STORE.update(seq, state="failed", err=str(e)[:120])


def send_file_worker(seq: int, peer: dict, path: str, mid: str) -> None:
    name = os.path.basename(path)
    mime = guess_mime(name)
    size = os.path.getsize(path)
    q = urllib.parse.urlencode({"mid": mid, "name": name, "mime": mime})
    try:
        with open(path, "rb") as f:
            status, data = call_peer(
                peer, "POST", "/api/file?" + q,
                headers={"Content-Type": "application/octet-stream"},
                timeout=max(60.0, size / 400_000 + 20),
                body_file=f, body_len=size,
            )
        ok = status == 200 and data.get("ok")
        STORE.update(seq, state="ok" if ok else "failed",
                     err="" if ok else f"HTTP {status}")
    except Exception as e:
        STORE.update(seq, state="failed", err=str(e)[:120])


# --------------------------------------------------------------------------- HTTP


def safe_name(name: str) -> str:
    name = os.path.basename(name or "file")
    name = "".join(c for c in name if c not in '\\/:*?"<>|\n\r\t' and ord(c) >= 32)
    return name.strip() or "file"


def unique_path(dirpath: str, name: str) -> str:
    base, ext = os.path.splitext(name)
    p = os.path.join(dirpath, name)
    i = 1
    while os.path.exists(p):
        p = os.path.join(dirpath, f"{base} ({i}){ext}")
        i += 1
    return p


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "Lanshare/1.0"

    # ---- 基础
    def log_message(self, fmt, *args):  # 静默，日志走 journal
        pass

    def _json(self, obj, code=200) -> None:
        raw = jd(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(raw)

    def _body(self, limit=1 << 20) -> bytes:
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0:
            return b""
        return self.rfile.read(min(n, limit))

    def _json_body(self) -> dict:
        try:
            return json.loads(self._body().decode("utf-8") or "{}")
        except Exception:
            return {}

    def _query(self) -> dict:
        return {k: v[0] for k, v in
                urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).items()}

    def _authed(self) -> bool:
        # 本机前端（QML 走 127.0.0.1）天然可信，免 token，避免"新机没有 token
        # 就连自己状态都取不到"的死锁；跨设备请求一律要 token。
        if self._client_ip() in ("127.0.0.1", "::1"):
            return True
        tok = self.headers.get("X-Token") or self._query().get("token", "")
        return bool(tok) and tok in ME["tokens"]

    def _peer_of_request(self) -> dict | None:
        pid = self.headers.get("X-LS-Id") or ""
        if not pid:
            return None
        p = ME["peers"].get(pid)
        return p

    def _client_ip(self) -> str:
        return self.client_address[0]

    # ---- 路由
    def do_OPTIONS(self):  # noqa: N802
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type,X-Token,X-LS-Id,X-LS-Name")
        self.send_header("Access-Control-Allow-Methods", "GET,POST")
        self.end_headers()

    def do_GET(self):  # noqa: N802
        path = urllib.parse.urlparse(self.path).path
        q = self._query()

        if path == "/api/ping":
            return self._json({
                "proto": PROTO, "v": PROTO_V, "id": ME["id"], "name": ME["name"],
                "plat": "ut", "port": ME.get("port") or HTTP_PORT, "pin": True,
            })

        if not self._authed():
            return self._json({"ok": False, "err": "unauthorized"}, 401)

        if path == "/api/state":
            after = int(q.get("after") or 0)
            with STORE.lock:
                msgs = [m for m in STORE.msgs if m.get("seq", 0) > after]
                peers = list(ME["peers"].values())
            return self._json({
                "ok": True,
                "me": {"id": ME["id"], "name": ME["name"], "pin": ME["pin"],
                       "port": ME.get("port") or HTTP_PORT, "ip": local_ip(),
                       "inbox": INBOX},
                "peers": peers,
                "msgs": msgs[-300:],
                "lastSeq": STORE.seq,
            })

        if path == "/api/browse":
            return self._json(self._browse(q.get("path") or HOME, q.get("type") or ""))

        if path.startswith("/api/file/"):
            mid = path[len("/api/file/"):]
            m = STORE.find(mid)
            fp = ((m or {}).get("file") or {}).get("path") or ""
            if not fp or not os.path.isfile(fp):
                return self._json({"ok": False, "err": "notfound"}, 404)
            size = os.path.getsize(fp)
            self.send_response(200)
            self.send_header("Content-Type", ((m.get("file") or {}).get("mime")
                                              or "application/octet-stream"))
            self.send_header("Content-Length", str(size))
            self.send_header("Content-Disposition",
                             "inline; filename*=UTF-8''" +
                             urllib.parse.quote(os.path.basename(fp)))
            self.end_headers()
            with open(fp, "rb") as f:
                while True:
                    chunk = f.read(256 * 1024)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
            return

        return self._json({"ok": False, "err": "notfound"}, 404)

    def do_POST(self):  # noqa: N802
        path = urllib.parse.urlparse(self.path).path
        q = self._query()

        if path == "/api/pair":
            return self._pair(q)

        if path == "/api/text":
            if not self._authed():
                return self._json({"ok": False, "err": "unauthorized"}, 401)
            body = self._json_body()
            text = (body.get("text") or "").strip()
            if not text:
                return self._json({"ok": False, "err": "empty"}, 400)
            from_ = body.get("from") or {}
            pid = from_.get("id") or (self.headers.get("X-LS-Id") or "")
            pname = from_.get("name") or urllib.parse.unquote(
                self.headers.get("X-LS-Name") or "")
            if pid:
                STORE.touch_peer({"id": pid, "name": pname, "plat": from_.get("plat")},
                                 self._client_ip(), from_.get("port") or 0)
            m = STORE.append({
                "mid": body.get("mid") or secrets.token_hex(8),
                "dir": "in", "kind": "text", "text": text,
                "peer": {"id": pid, "name": pname or "对方"},
                "ts": int(body.get("ts") or now_ms()), "state": "ok",
            })
            return self._json({"ok": True, "seq": m["seq"]})

        if path == "/api/file":
            if not self._authed():
                return self._json({"ok": False, "err": "unauthorized"}, 401)
            name = safe_name(urllib.parse.unquote(q.get("name") or "file"))
            mime = urllib.parse.unquote(q.get("mime") or guess_mime(name))
            mid = q.get("mid") or secrets.token_hex(8)
            n = int(self.headers.get("Content-Length") or 0)
            dest = unique_path(INBOX, name)
            tmp = dest + ".part"
            written = 0
            with open(tmp, "wb") as f:
                remain = n
                while remain > 0:
                    chunk = self.rfile.read(min(256 * 1024, remain))
                    if not chunk:
                        break
                    f.write(chunk)
                    written += len(chunk)
                    remain -= len(chunk)
            if n and written != n:
                os.unlink(tmp)
                return self._json({"ok": False, "err": "incomplete"}, 400)
            os.replace(tmp, dest)
            pname = urllib.parse.unquote(self.headers.get("X-LS-Name") or "")
            pid = self.headers.get("X-LS-Id") or ""
            m = STORE.append({
                "mid": mid, "dir": "in", "kind": "file",
                "file": {"name": os.path.basename(dest), "size": written,
                         "mime": mime, "path": dest},
                "peer": {"id": pid, "name": pname or "对方"},
                "ts": now_ms(), "state": "ok",
            })
            if pid and pname:
                STORE.touch_peer({"id": pid, "name": pname}, self._client_ip(), 0)
            return self._json({"ok": True, "seq": m["seq"], "name": os.path.basename(dest)})

        # ---- 以下为本机前端（QML）调用的控制接口，只允许回环地址
        if self._client_ip() not in ("127.0.0.1", "::1"):
            return self._json({"ok": False, "err": "forbidden"}, 403)
        if not self._authed():
            return self._json({"ok": False, "err": "unauthorized"}, 401)

        if path == "/api/send":
            body = self._json_body()
            pid = body.get("peer") or ""
            text = (body.get("text") or "").strip()
            peer = ME["peers"].get(pid)
            if not peer or not peer.get("token"):
                return self._json({"ok": False, "err": "notpaired"}, 400)
            if not text:
                return self._json({"ok": False, "err": "empty"}, 400)
            mid = secrets.token_hex(8)
            m = STORE.append({
                "mid": mid, "dir": "out", "kind": "text", "text": text,
                "peer": {"id": pid, "name": peer.get("name") or "对方"},
                "ts": now_ms(), "state": "pending",
            })
            threading.Thread(target=send_text_worker, args=(m["seq"], peer, text, mid),
                             daemon=True).start()
            return self._json({"ok": True, "seq": m["seq"], "mid": mid})

        if path == "/api/sendfile":
            body = self._json_body()
            pid = body.get("peer") or ""
            src = body.get("path") or ""
            peer = ME["peers"].get(pid)
            if not peer or not peer.get("token"):
                return self._json({"ok": False, "err": "notpaired"}, 400)
            if not os.path.isfile(src):
                return self._json({"ok": False, "err": "nofile"}, 400)
            mid = secrets.token_hex(8)
            m = STORE.append({
                "mid": mid, "dir": "out", "kind": "file",
                "file": {"name": os.path.basename(src), "size": os.path.getsize(src),
                         "mime": guess_mime(src), "path": src},
                "peer": {"id": pid, "name": peer.get("name") or "对方"},
                "ts": now_ms(), "state": "pending",
            })
            threading.Thread(target=send_file_worker, args=(m["seq"], peer, src, mid),
                             daemon=True).start()
            return self._json({"ok": True, "seq": m["seq"], "mid": mid})

        if path == "/api/pair_peer":     # 本机主动去配对对方
            body = self._json_body()
            pid = body.get("peer") or ""
            pin = (body.get("pin") or "").strip()
            peer = ME["peers"].get(pid)
            if not peer:
                return self._json({"ok": False, "err": "nodev"}, 400)
            try:
                status, data = call_peer(
                    {"ip": peer["ip"], "port": peer["port"], "token": ""},
                    "POST", "/api/pair",
                    body=jd({"pin": pin,
                             "back": ME["pin"],
                             "from": {"id": ME["id"], "name": ME["name"],
                                      "plat": "ut", "port": ME.get("port")}}).encode(),
                    timeout=10)
            except Exception as e:
                return self._json({"ok": False, "err": "unreachable: %s" % str(e)[:80]}, 200)
            if status == 200 and data.get("ok"):
                with STORE.lock:
                    peer["token"] = data["token"]
                    ME["peers"][pid] = peer
                    STORE.save()
                return self._json({"ok": True, "peer": peer.get("name")})
            return self._json({"ok": False, "err": data.get("err") or ("HTTP %s" % status)}, 200)

        if path == "/api/settings":
            body = self._json_body()
            with STORE.lock:
                if body.get("name"):
                    ME["name"] = str(body["name"])[:32]
                if body.get("pin"):
                    pin = str(body["pin"]).strip()
                    if pin.isdigit() and len(pin) == 4:
                        ME["pin"] = pin
                STORE.save()
            return self._json({"ok": True, "me": {"id": ME["id"], "name": ME["name"],
                                                  "pin": ME["pin"]}})

        if path == "/api/open":
            body = self._json_body()
            m = STORE.find(body.get("mid") or "")
            fp = ((m or {}).get("file") or {}).get("path") or ""
            if not fp or not os.path.isfile(fp):
                return self._json({"ok": False, "err": "nofile"}, 400)

            def _open():
                env = dict(os.environ)
                env.setdefault("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
                try:
                    subprocess.Popen(["xdg-open", fp], env=env,
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                except Exception:
                    pass

            threading.Thread(target=_open, daemon=True).start()
            return self._json({"ok": True})

        if path == "/api/clear":
            with STORE.lock:
                STORE.msgs = []
                open(MSG_FILE, "w").close()
                STORE.seq = 0
            return self._json({"ok": True})

        return self._json({"ok": False, "err": "notfound"}, 404)

    # ---- 配对
    def _pair(self, q: dict) -> None:
        """对端拿本机的配对码来换 token。

        body.from.pin 是对端自己的配对码：拿到后立刻反向配对一次，双方各持一个
        token，否则只能单向发消息（A 有 B 的 token，B 没有 A 的）。
        """
        body = self._json_body()
        pin = (body.get("pin") or "").strip()
        from_ = body.get("from") or {}
        if pin != ME["pin"]:
            return self._json({"ok": False, "err": "badpin"})
        token = secrets.token_hex(16)
        with STORE.lock:
            ME["tokens"].append(token)
            if from_.get("id"):
                STORE.touch_peer(from_, self._client_ip(), from_.get("port") or 0)
            STORE.save()
        back = str(body.get("back") or "")
        if from_.get("id") and len(back) == 4 and back.isdigit():
            threading.Thread(target=_reverse_pair, args=(from_.get("id"), back),
                             daemon=True).start()
        return self._json({"ok": True, "token": token,
                           "me": {"id": ME["id"], "name": ME["name"], "plat": "ut"}})

    # ---- 目录浏览（供 QML 选附件）
    def _browse(self, path: str, kind: str) -> dict:
        path = os.path.realpath(path or HOME)
        if not path.startswith(os.path.realpath(HOME)):
            path = HOME
        if not os.path.isdir(path):
            path = HOME
        dirs, files = [], []
        try:
            entries = sorted(os.scandir(path), key=lambda e: e.name.lower())
        except Exception:
            entries = []
        for e in entries:
            if e.name.startswith("."):
                continue
            try:
                if e.is_dir(follow_symlinks=False):
                    dirs.append({"name": e.name, "path": e.path})
                    continue
                if kind and kind not in guess_mime(e.name):
                    continue
                st = e.stat()
                files.append({"name": e.name, "path": e.path, "size": st.st_size,
                              "mime": guess_mime(e.name), "mtime": int(st.st_mtime)})
            except Exception:
                continue
        files.sort(key=lambda f: f["mtime"], reverse=True)
        return {"ok": True, "path": path, "parent": os.path.dirname(path),
                "dirs": dirs[:200], "files": files[:400]}


def pick_port(start: int) -> int:
    for p in range(start, start + 30):
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            s.bind(("0.0.0.0", p))
            s.close()
            return p
        except OSError:
            continue
        finally:
            try:
                s.close()
            except Exception:
                pass
    return start


def main() -> None:
    port = int(os.environ.get("LS_PORT") or 0) or pick_port(HTTP_PORT)
    ME["port"] = port
    STORE.save()
    Beacon().start()
    httpd = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    httpd.daemon_threads = True
    print("lanshare: id=%s name=%s pin=%s ip=%s port=%d inbox=%s" % (
        ME["id"], ME["name"], ME["pin"], local_ip(), port, INBOX), flush=True)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
