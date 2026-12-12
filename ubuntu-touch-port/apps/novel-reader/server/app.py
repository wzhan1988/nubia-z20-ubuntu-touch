#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""小说阅读器后端（Python 标准库，无第三方依赖）。

数据目录：~/.local/share/com.example.novel
  books/<id>/source.txt   导入后的正文（统一转 UTF-8）
  books/<id>/meta.json    书名 / 作者 / 章节索引（字符 offset）
  state.json              阅读进度与界面设置

接口：
  GET    /api/books                  书架列表（含阅读进度）
  GET    /api/importable             扫描可导入的 txt
  POST   /api/import                 {"path": "..."} 导入
  DELETE /api/book/<id>              删书
  GET    /api/book/<id>/toc          章节目录
  GET    /api/book/<id>/chapter/<n>  单章正文
  POST   /api/book/<id>/progress     {"chapter": n, "percent": 0.42}
  GET    /api/settings               界面设置
  POST   /api/settings               合并保存界面设置
  GET    /api/sources                书源列表
  GET    /api/sources/importable     扫描可导入的书源 json
  POST   /api/sources/import         {"path": "..."} 或 {"text": "<json>"}
  POST   /api/sources/<id>           {"enabled": true/false}
  DELETE /api/sources/<id>           删除书源
  GET    /api/search?q=关键字&sourceId=可选
  POST   /api/online                 网络书加入书架并抓目录
"""
import hashlib
import json
import os
import re
import shutil
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

import sources as book_sources
import purify

HOME = os.path.expanduser("~")
DATA_ROOT = os.environ.get("NOVEL_DATA") or os.path.join(
    HOME, ".local", "share", "com.example.novel")
LIB = os.path.join(DATA_ROOT, "books")
STATE_FILE = os.path.join(DATA_ROOT, "state.json")
SOURCES_FILE = os.path.join(DATA_ROOT, "sources.json")
PORT = int(os.environ.get("NOVEL_PORT", "8812"))

MAX_IMPORT = 80 * 1024 * 1024      # 单个 txt 上限
MAX_CHAPTER_CHARS = 600000         # 防御性截断，避免超大单章拖死 QML Text
SCAN_LIMIT = 200                   # 导入列表最多展示条数

os.makedirs(LIB, exist_ok=True)

_lock = threading.Lock()
_text_cache = {"id": None, "mtime": 0.0, "text": ""}
_sources_cache = {"key": None, "data": []}

DEFAULT_SETTINGS = {"fontSize": 17, "theme": "paper", "lastBookId": ""}

CHAPTER_RE = re.compile(
    r"^(?:正文\s*)?(?:"
    r"第[0-9０-９零〇一二三四五六七八九十百千万两]{1,12}[章节回卷集部篇幕]"
    r"|(?:Chapter|CHAPTER|Book|BOOK)\s*[0-9IVXLCivxlc]{1,8}\b"
    r"|(?:序章|序言|自序|楔子|引子|前言|引言|后记|尾声|终章|番外|外传|附录)"
    r")"
)

AUTHOR_RE = re.compile(r"作者[:：]\s*([^\s，,。;；]{1,20})")


# ---------------------------------------------------------------- 状态文件

def load_state():
    st = {"books": {}, "settings": dict(DEFAULT_SETTINGS)}
    try:
        with open(STATE_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            if isinstance(data.get("books"), dict):
                st["books"] = data["books"]
            if isinstance(data.get("settings"), dict):
                st["settings"].update(data["settings"])
    except (OSError, ValueError):
        pass
    return st


def save_state(st):
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(st, f, ensure_ascii=False)
    os.replace(tmp, STATE_FILE)


def save_state_locked(mutator):
    """加锁读改写 state。"""
    with _lock:
        st = load_state()
        mutator(st)
        save_state(st)
        return st


# ---------------------------------------------------------------- 文本处理

def decode_text(raw):
    if raw.startswith(b"\xef\xbb\xbf"):
        return raw.decode("utf-8-sig", "replace")
    if raw.startswith(b"\xff\xfe") or raw.startswith(b"\xfe\xff"):
        return raw.decode("utf-16", "replace")
    for enc in ("utf-8", "gb18030"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    return raw.decode("utf-8", "replace")


def split_chapters(text):
    """按章节标题切分；无标题时按字数切块。返回 [{title,start,end}]。"""
    marks = []
    pos = 0
    for line in text.splitlines(True):
        s = line.strip()
        if s and len(s) <= 60 and CHAPTER_RE.match(s):
            marks.append((pos, s))
        pos += len(line)

    chapters = []
    if marks:
        if marks[0][0] > 0 and len(text[:marks[0][0]].strip()) >= 100:
            chapters.append({"title": "开篇", "start": 0})
        for off, title in marks:
            chapters.append({"title": title, "start": off})
    else:
        total = len(text)
        if total <= 12000:
            return [{"title": "全文", "start": 0, "end": total}]
        start, n = 0, 1
        while start < total:
            end = min(start + 4000, total)
            if end < total:
                cut = text.rfind("\n\n", start + 3000, end)
                if cut > 0:
                    end = cut
            chapters.append({"title": "第 %d 节" % n, "start": start, "end": end})
            start, n = end, n + 1
        return chapters

    for i, ch in enumerate(chapters):
        ch["end"] = chapters[i + 1]["start"] if i + 1 < len(chapters) else len(text)
    return chapters


def extract_author(text, fallback_name):
    m = AUTHOR_RE.search(text[:3000])
    if m:
        return m.group(1)
    m = re.search(r"[（(]([^）)]{1,12})[）)]\s*$", fallback_name)
    if m:
        return m.group(1)
    return ""


# ---------------------------------------------------------------- 章节顺序

_CN_DIGITS = {"零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
              "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9}
_CN_UNITS = {"十": 10, "百": 100, "千": 1000}
CH_NUM_RE = re.compile(
    r"第\s*([0-9]{1,6}|[零〇一二三四五六七八九十百千万两]{1,8})\s*[章节回]")
LEAD_NUM_RE = re.compile(r"^\s*([0-9]{1,6})[\.、:：\s]")


def _cn_to_int(text):
    total = 0
    cur = 0
    for ch in text:
        if ch in _CN_DIGITS:
            cur = _CN_DIGITS[ch]
        elif ch in _CN_UNITS:
            total += (cur or 1) * _CN_UNITS[ch]
            cur = 0
        elif ch == "万":
            total = (total + cur) * 10000
            cur = 0
        else:
            return None
    return total + cur


def chapter_number(title):
    t = title or ""
    m = CH_NUM_RE.search(t) or LEAD_NUM_RE.match(t)
    if not m:
        return None
    raw = m.group(1)
    if raw.isdigit():
        return int(raw)
    return _cn_to_int(raw)


def normalize_chapter_order(chapters):
    """清理目录：去重（书源常把「最新章节」块插在开头）+ 倒序自动翻转。"""
    seen = set()
    cleaned = []
    for ch in reversed(chapters):
        key = ch.get("url") or ch.get("title")
        if key in seen:
            continue
        seen.add(key)
        cleaned.append(ch)
    cleaned.reverse()

    nums = [n for n in (chapter_number(c.get("title")) for c in cleaned)
            if n is not None]
    if len(nums) >= 3:
        up = sum(1 for a, b in zip(nums, nums[1:]) if b > a)
        down = sum(1 for a, b in zip(nums, nums[1:]) if b < a)
        if down > up * 2 and nums[0] > nums[-1]:
            cleaned.reverse()
    return cleaned


def _chapter_index_map(old_chs, new_chs):
    """按章节地址把旧下标映射到新下标。"""
    by_url = {}
    for i, ch in enumerate(new_chs):
        by_url.setdefault(ch.get("url"), i)
    mapping = {}
    for i, ch in enumerate(old_chs):
        j = by_url.get(ch.get("url"))
        if j is not None:
            mapping[i] = j
    return mapping


def _remap_chapter_cache(bid, mapping):
    """目录重排后，把已缓存的章节文件按新下标重命名。"""
    d = os.path.join(book_dir(bid), "ch")
    if not os.path.isdir(d):
        return
    try:
        names = [x for x in os.listdir(d) if x.endswith(".txt")]
    except OSError:
        return
    items = []
    for name in names:
        stem = name[:-4]
        if not stem.isdigit():
            continue
        old = int(stem)
        new = mapping.get(old)
        if new is None or new == old:
            continue
        items.append((os.path.join(d, name),
                      os.path.join(d, name + ".swap"),
                      os.path.join(d, "%d.txt" % new)))
    for src, tmp, _ in items:
        try:
            os.replace(src, tmp)
        except OSError:
            pass
    for _, tmp, dst in items:
        try:
            os.replace(tmp, dst)
        except OSError:
            pass


def migrate_online_toc_order():
    """启动时修正历史上导入的倒序/重复网络书目录，并同步进度与缓存。"""
    try:
        bids = os.listdir(LIB)
    except OSError:
        return
    for bid in bids:
        try:
            meta = read_meta(bid)
        except (OSError, ValueError):
            continue
        if (meta.get("type") or "local") != "online":
            continue
        chs = meta.get("chapters") or []
        fixed = normalize_chapter_order(chs)
        if fixed == chs:
            continue
        mapping = _chapter_index_map(chs, fixed)
        old_idx = int((load_state()["books"].get(bid) or {}).get("chapter", 0))
        new_idx = mapping.get(old_idx, min(old_idx, len(fixed) - 1))
        meta["chapters"] = fixed
        try:
            write_meta(bid, meta)
        except OSError:
            continue
        _remap_chapter_cache(bid, mapping)

        def mut(st, bid=bid, idx=new_idx):
            prog = st["books"].get(bid)
            if isinstance(prog, dict):
                prog["chapter"] = max(0, idx)
        save_state_locked(mut)


# ---------------------------------------------------------------- 书库操作

def book_dir(bid):
    return os.path.join(LIB, bid)


def read_meta(bid):
    with open(os.path.join(book_dir(bid), "meta.json"), "r", encoding="utf-8") as f:
        return json.load(f)


def write_meta(bid, meta):
    p = os.path.join(book_dir(bid), "meta.json")
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False)
    os.replace(tmp, p)


def cached_text(bid):
    src = os.path.join(book_dir(bid), "source.txt")
    mt = os.path.getmtime(src)
    if _text_cache["id"] == bid and _text_cache["mtime"] == mt:
        return _text_cache["text"]
    with open(src, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    _text_cache.update(id=bid, mtime=mt, text=text)
    return text


def list_books():
    st = load_state()
    out = []
    for bid in os.listdir(LIB):
        d = book_dir(bid)
        if not os.path.isdir(d):
            continue
        try:
            meta = read_meta(bid)
        except (OSError, ValueError):
            continue
        prog = st["books"].get(bid, {})
        out.append({
            "id": bid,
            "title": meta.get("title") or bid,
            "author": meta.get("author") or "",
            "chapters": len(meta.get("chapters") or []),
            "chars": meta.get("chars", 0),
            "imported": meta.get("imported", 0),
            "type": meta.get("type") or "local",
            "chapter": int(prog.get("chapter", 0)),
            "percent": float(prog.get("percent", 0.0)),
            "updated": int(prog.get("updated", 0)),
        })
    out.sort(key=lambda b: (b["updated"], b["imported"]), reverse=True)
    return out


def allowed_path(real):
    if real.startswith(LIB + os.sep):
        return False
    roots = [HOME]
    if os.path.isdir("/media/phablet"):
        roots.append("/media/phablet")
    return any(real == r or real.startswith(r + os.sep) for r in roots)


def scan_importable():
    results = []
    seen = set()

    def add_dir(d, limit):
        try:
            names = os.listdir(d)
        except OSError:
            return
        for fn in names[:limit]:
            if fn.startswith("."):
                continue
            low = fn.lower()
            if not low.endswith(".txt"):
                continue
            full = os.path.join(d, fn)
            if not os.path.isfile(full):
                continue
            real = os.path.realpath(full)
            if real in seen or not allowed_path(real):
                continue
            try:
                stt = os.stat(real)
            except OSError:
                continue
            if stt.st_size < 1024 or stt.st_size > MAX_IMPORT:
                continue
            seen.add(real)
            results.append({
                "path": real,
                "name": os.path.splitext(fn)[0],
                "size": stt.st_size,
                "mtime": int(stt.st_mtime),
            })

    for sub in ("Documents", "Downloads", "Desktop", "Books", "Novels"):
        add_dir(os.path.join(HOME, sub), 400)
    add_dir(HOME, 400)
    media = "/media/phablet"
    if os.path.isdir(media):
        try:
            for d in os.listdir(media):
                add_dir(os.path.join(media, d), 200)
        except OSError:
            pass

    results.sort(key=lambda x: x["mtime"], reverse=True)
    return results[:SCAN_LIMIT]


def import_file(path):
    real = os.path.realpath(path)
    if not allowed_path(real):
        raise ValueError("不允许导入该路径")
    if not real.lower().endswith(".txt") or not os.path.isfile(real):
        raise ValueError("不是 txt 文件")
    size = os.path.getsize(real)
    if size > MAX_IMPORT:
        raise ValueError("文件超过 80MB")
    with open(real, "rb") as f:
        raw = f.read()
    text = decode_text(raw).replace("\r\n", "\n").replace("\r", "\n")
    if not text.strip():
        raise ValueError("文件为空")

    name = os.path.splitext(os.path.basename(real))[0].strip() or "未命名"
    bid = hashlib.md5(
        (real + str(size) + str(time.time())).encode("utf-8")).hexdigest()[:14]
    d = book_dir(bid)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "source.txt"), "w", encoding="utf-8") as f:
        f.write(text)

    chapters = split_chapters(text)
    meta = {
        "id": bid,
        "title": name,
        "author": extract_author(text, name),
        "chars": len(text),
        "imported": int(time.time()),
        "source": real,
        "chapters": chapters,
    }
    write_meta(bid, meta)
    return {
        "id": bid,
        "title": meta["title"],
        "author": meta["author"],
        "chapters": len(chapters),
        "chars": len(text),
        "imported": meta["imported"],
        "chapter": 0,
        "percent": 0.0,
        "updated": 0,
    }


def delete_book(bid):
    d = book_dir(bid)
    if not os.path.isdir(d):
        raise KeyError("book not found")
    shutil.rmtree(d, ignore_errors=True)

    def mut(st):
        st["books"].pop(bid, None)
        if st["settings"].get("lastBookId") == bid:
            st["settings"]["lastBookId"] = ""
    save_state_locked(mut)


def read_toc(bid):
    meta = read_meta(bid)
    return [{"index": i, "title": ch["title"]}
            for i, ch in enumerate(meta.get("chapters") or [])]


def read_chapter(bid, idx):
    meta = read_meta(bid)
    if meta.get("type") == "online":
        return read_online_chapter(bid, meta, idx)
    chs = meta.get("chapters") or []
    if idx < 0 or idx >= len(chs):
        raise IndexError("chapter out of range")
    text = cached_text(bid)
    ch = chs[idx]
    body = text[int(ch["start"]):int(ch["end"])]
    if len(body) > MAX_CHAPTER_CHARS:
        body = body[:MAX_CHAPTER_CHARS] + "\n\n……（本章过长，已截断）"
    body = purify.purify_text(body)
    return {
        "index": idx,
        "total": len(chs),
        "title": ch["title"],
        "text": body,
        "chars": len(body),
    }


def set_progress(bid, chapter, percent):
    if not os.path.isdir(book_dir(bid)):
        raise KeyError("book not found")

    def mut(st):
        st["books"][bid] = {
            "chapter": max(0, int(chapter)),
            "percent": max(0.0, min(1.0, float(percent))),
            "updated": int(time.time()),
        }
        st["settings"]["lastBookId"] = bid
    save_state_locked(mut)


def update_settings(patch):
    def mut(st):
        for k in DEFAULT_SETTINGS:
            if k in patch:
                st["settings"][k] = patch[k]
    return save_state_locked(mut)["settings"]


# ---------------------------------------------------------------- 书源 / 网络书

_sources_lock = threading.Lock()


def load_sources():
    try:
        st = os.stat(SOURCES_FILE)
    except OSError:
        return []
    key = (st.st_mtime_ns, st.st_size)
    if _sources_cache["key"] == key:
        return list(_sources_cache["data"])
    try:
        with open(SOURCES_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return []
    if isinstance(data, dict):
        data = data.get("sources")
    if not isinstance(data, list):
        return []
    items = [s for s in data if isinstance(s, dict) and s.get("id")]
    _sources_cache["key"] = key
    _sources_cache["data"] = items
    return list(items)


def save_sources(items):
    tmp = SOURCES_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False)
    os.replace(tmp, SOURCES_FILE)


def source_public(src):
    return {
        "id": src.get("id"),
        "name": src.get("name"),
        "url": src.get("url"),
        "group": src.get("group") or "",
        "enabled": bool(src.get("enabled", True)),
        "added": src.get("added", 0),
    }


def list_sources():
    srcs = load_sources()
    srcs.sort(key=lambda s: (not s.get("enabled", True), s.get("name") or ""))
    return [source_public(s) for s in srcs]


def import_sources(raw_list):
    norm, skipped = [], 0
    for raw in raw_list:
        try:
            norm.append(book_sources.normalize_source(raw))
        except ValueError:
            skipped += 1
    if not norm:
        raise ValueError("没有可用的书源（需 legado/阅读 格式 JSON）")
    with _sources_lock:
        old = {s.get("id"): s for s in load_sources()}
        for src in norm:
            prev = old.get(src["id"])
            if prev is not None:
                src["enabled"] = bool(prev.get("enabled", True))
        merged = list(old.values())
        ids = {s["id"] for s in merged}
        for src in norm:
            if src["id"] in ids:
                for i, s in enumerate(merged):
                    if s["id"] == src["id"]:
                        merged[i] = src
                        break
            else:
                merged.append(src)
        save_sources(merged)
    return {
        "imported": len(norm),
        "skipped": skipped,
        "total": len(merged),
        "names": [s["name"] for s in norm][:20],
    }


def parse_source_payload(obj):
    """把用户导入的 JSON 拆成书源对象列表。"""
    if isinstance(obj, list):
        return obj
    if isinstance(obj, dict):
        for key in ("bookSources", "sources", "data"):
            if isinstance(obj.get(key), list):
                return obj[key]
        if obj.get("bookSourceUrl") or obj.get("bookSourceName"):
            return [obj]
    raise ValueError("JSON 里没有识别到书源")


def import_sources_from(path=None, text=None):
    if path:
        real = os.path.realpath(path)
        if not allowed_path(real):
            raise ValueError("不允许导入该路径")
        if not real.lower().endswith(".json") or not os.path.isfile(real):
            raise ValueError("不是 json 文件")
        if os.path.getsize(real) > 40 * 1024 * 1024:
            raise ValueError("书源文件过大")
        with open(real, "r", encoding="utf-8", errors="replace") as f:
            text = f.read()
    if not text:
        raise ValueError("缺少书源内容")
    text = text.strip().lstrip("\ufeff")
    try:
        obj = json.loads(text)
    except ValueError:
        raise ValueError("JSON 解析失败，请检查书源文件")
    if purify.looks_like_rules(obj):
        st = purify.import_rules(purify.extract_rule_list(obj))
        return {"imported": 0, "skipped": 0, "total": 0, "rules": st["total"],
                "usable": st["usable"], "js": st["js"]}
    return import_sources(parse_source_payload(obj))


def import_purify_rules(payload):
    """导入 legado 净化规则：path / url / text 三选一。"""
    path = (payload.get("path") or "").strip()
    url = (payload.get("url") or "").strip()
    text = payload.get("text") or ""
    if url:
        if not (url.startswith("http://") or url.startswith("https://")):
            raise ValueError("只支持 http/https 链接")
        text = book_sources.http_get(url, timeout=60, limit=10 * 1024 * 1024)
    elif path:
        real = os.path.realpath(path)
        if not allowed_path(real):
            raise ValueError("不允许导入该路径")
        with open(real, "r", encoding="utf-8", errors="replace") as f:
            text = f.read()
    if not text:
        raise ValueError("缺少净化规则内容")
    try:
        obj = json.loads(text.strip().lstrip("\ufeff"))
    except ValueError:
        raise ValueError("JSON 解析失败")
    if not purify.looks_like_rules(obj):
        raise ValueError("不是 legado 净化规则文件")
    st = purify.import_rules(purify.extract_rule_list(obj))
    return {"rules": st["total"], "usable": st["usable"], "js": st["js"]}


def import_sources_from_url(url):
    """从 http/https 链接直接拉取书源 JSON 并导入。"""
    url = (url or "").strip()
    if not url:
        raise ValueError("缺少书源链接")
    if not (url.startswith("http://") or url.startswith("https://")):
        raise ValueError("只支持 http/https 链接")
    text = book_sources.http_get(url, timeout=60, limit=30 * 1024 * 1024)
    return import_sources_from(text=text)


def scan_source_files():
    results, seen = [], set()

    def add_dir(d, limit):
        try:
            names = sorted(os.listdir(d))[:limit]
        except OSError:
            return
        for fn in names:
            low = fn.lower()
            if not low.endswith(".json"):
                continue
            full = os.path.join(d, fn)
            real = os.path.realpath(full)
            if real in seen or not os.path.isfile(real) or not allowed_path(real):
                continue
            try:
                size = os.path.getsize(real)
                with open(real, "r", encoding="utf-8", errors="replace") as f:
                    head = f.read(8192)
            except OSError:
                continue
            if size < 40 or size > 8 * 1024 * 1024:
                continue
            if ("bookSourceName" not in head and "\"sources\"" not in head
                    and "\"pattern\"" not in head and "\"replacement\"" not in head):
                continue
            seen.add(real)
            results.append({
                "path": real,
                "name": os.path.splitext(fn)[0],
                "size": size,
                "mtime": int(os.path.getmtime(real)),
                "kind": "rules" if ("bookSourceName" not in head and "\"sources\"" not in head) else "source",
            })

    for sub in ("Documents", "Downloads", "Desktop", "Books", "Novels"):
        add_dir(os.path.join(HOME, sub), 400)
    add_dir(HOME, 400)
    results.sort(key=lambda x: x["mtime"], reverse=True)
    return results[:50]


def delete_source(sid):
    with _sources_lock:
        srcs = load_sources()
        rest = [s for s in srcs if s.get("id") != sid]
        if len(rest) == len(srcs):
            raise KeyError("source not found")
        save_sources(rest)


def set_source_enabled(sid, enabled):
    with _sources_lock:
        srcs = load_sources()
        for s in srcs:
            if s.get("id") == sid:
                s["enabled"] = bool(enabled)
                save_sources(srcs)
                return source_public(s)
        raise KeyError("source not found")


def get_source(sid):
    for s in load_sources():
        if s.get("id") == sid:
            return s
    return None


def _safe_search(src, key):
    try:
        return src, book_sources.search(src, key, timeout=6, retries=0), None
    except Exception as exc:  # noqa: BLE001  单个书源失败不影响整体
        return src, [], str(exc) or exc.__class__.__name__


def search_books(key, source_id=None):
    key = (key or "").strip()
    if not key:
        raise ValueError("请输入书名或作者")
    srcs = [s for s in load_sources() if s.get("enabled", True)]
    if source_id:
        srcs = [s for s in srcs if s.get("id") == source_id]
    if not srcs:
        raise ValueError("没有启用的书源，请先在书源管理里导入并启用")
    srcs = srcs[:10]

    results, errors, seen = [], [], set()
    with ThreadPoolExecutor(max_workers=min(4, len(srcs))) as pool:
        futures = [pool.submit(_safe_search, s, key) for s in srcs]
        for fut in futures:
            src, found, err = fut.result()
            if err:
                errors.append({"sourceId": src.get("id"),
                               "sourceName": src.get("name"), "error": err})
                continue
            for item in found:
                dedup = item["bookUrl"] or (item["title"] + item["author"])
                if dedup in seen:
                    continue
                seen.add(dedup)
                results.append(item)
    return {"key": key, "results": results, "errors": errors,
            "sources": len(srcs)}


def _shelf_summary(bid):
    meta = read_meta(bid)
    st = load_state()
    prog = st["books"].get(bid, {})
    return {
        "id": bid,
        "title": meta.get("title") or bid,
        "author": meta.get("author") or "",
        "chapters": len(meta.get("chapters") or []),
        "chars": meta.get("chars", 0),
        "imported": meta.get("imported", 0),
        "type": meta.get("type") or "local",
        "chapter": int(prog.get("chapter", 0)),
        "percent": float(prog.get("percent", 0.0)),
        "updated": int(prog.get("updated", 0)),
    }


def add_online_book(payload):
    sid = (payload.get("sourceId") or "").strip()
    book_url = (payload.get("bookUrl") or "").strip()
    if not sid or not book_url:
        raise ValueError("缺少书源或书籍地址")
    src = get_source(sid)
    if src is None:
        raise ValueError("书源不存在，请重新导入")
    fallback = {
        "title": (payload.get("title") or "").strip() or "未命名",
        "author": (payload.get("author") or "").strip(),
        "intro": (payload.get("intro") or "").strip(),
        "coverUrl": (payload.get("coverUrl") or "").strip(),
    }
    info = book_sources.fetch_book_info(src, book_url, fallback)
    toc_url = info.get("tocUrl") or book_url
    chapters = book_sources.fetch_toc(src, toc_url)
    chapters = normalize_chapter_order(chapters)
    if not chapters:
        raise ValueError("没有抓到目录，换一个书源试试")

    bid = hashlib.md5((sid + book_url).encode("utf-8")).hexdigest()[:14]
    d = book_dir(bid)
    os.makedirs(d, exist_ok=True)
    old_prog = load_state()["books"].get(bid, {})
    meta = {
        "id": bid,
        "type": "online",
        "title": info.get("title") or fallback["title"],
        "author": info.get("author") or fallback["author"],
        "intro": info.get("intro") or fallback["intro"],
        "coverUrl": info.get("coverUrl") or fallback["coverUrl"],
        "chars": 0,
        "imported": int(time.time()),
        "sourceId": sid,
        "sourceName": src.get("name") or "",
        "bookUrl": book_url,
        "tocUrl": toc_url,
        "chapters": chapters,
    }
    write_meta(bid, meta)

    def mut(st):
        st["books"][bid] = {
            "chapter": int(old_prog.get("chapter", 0)),
            "percent": float(old_prog.get("percent", 0.0)),
            "updated": int(old_prog.get("updated", 0)),
        }
    save_state_locked(mut)
    return _shelf_summary(bid)


def _cache_online_chapter(bid, meta, idx):
    """抓取网络章节原始正文并写入缓存（读时再净化）。"""
    chs = meta.get("chapters") or []
    src = get_source(meta.get("sourceId") or "")
    if src is None:
        raise ValueError("书源已删除，无法加载网络章节")
    body = book_sources.fetch_content(src, chs[idx].get("url") or "")
    cache_dir = os.path.join(book_dir(bid), "ch")
    os.makedirs(cache_dir, exist_ok=True)
    cache = os.path.join(cache_dir, "%d.txt" % idx)
    tmp = cache + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(body)
    os.replace(tmp, cache)
    return body


_prefetch_lock = threading.Lock()
_prefetch_pending = set()


def prefetch_next_chapter(bid, meta, idx):
    """后台预抓下一章写入缓存，翻到下一章时直接命中，避免末页等待。"""
    nxt = idx + 1
    chs = meta.get("chapters") or []
    if nxt < 0 or nxt >= len(chs):
        return
    cache = os.path.join(book_dir(bid), "ch", "%d.txt" % nxt)
    if os.path.isfile(cache):
        try:
            with open(cache, "r", encoding="utf-8", errors="replace") as f:
                if not book_sources.content_looks_truncated(f.read()):
                    return
        except OSError:
            return
    key = (bid, nxt)
    with _prefetch_lock:
        if key in _prefetch_pending:
            return
        _prefetch_pending.add(key)

    def work():
        try:
            _cache_online_chapter(bid, meta, nxt)
        except Exception:  # noqa: BLE001 预抓失败不影响阅读
            pass
        finally:
            with _prefetch_lock:
                _prefetch_pending.discard(key)

    threading.Thread(target=work, daemon=True).start()


def read_online_chapter(bid, meta, idx):
    chs = meta.get("chapters") or []
    if idx < 0 or idx >= len(chs):
        raise IndexError("chapter out of range")
    cache_dir = os.path.join(book_dir(bid), "ch")
    cache = os.path.join(cache_dir, "%d.txt" % idx)
    body = None
    if os.path.isfile(cache):
        with open(cache, "r", encoding="utf-8", errors="replace") as f:
            body = f.read()
        # 旧缓存可能只抓了分页正文的第一页，检测到页标记就重抓
        if book_sources.content_looks_truncated(body):
            body = None
    if body is None:
        body = _cache_online_chapter(bid, meta, idx)
    prefetch_next_chapter(bid, meta, idx)
    if len(body) > MAX_CHAPTER_CHARS:
        body = body[:MAX_CHAPTER_CHARS] + "\n\n……（本章过长，已截断）"
    body = purify.purify_text(body)
    return {
        "index": idx,
        "total": len(chs),
        "title": chs[idx].get("title") or ("第 %d 章" % (idx + 1)),
        "text": body,
        "chars": len(body),
        "online": True,
    }


# ---------------------------------------------------------------- HTTP

class Handler(BaseHTTPRequestHandler):
    server_version = "Z20Novel/1.0"

    def log_message(self, fmt, *args):
        pass

    # ---- helpers
    def _send(self, code, body=b"", ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _json(self, obj, code=200):
        self._send(code, json.dumps(obj, ensure_ascii=False).encode("utf-8"))

    def _err(self, msg, code=400):
        self._json({"error": msg}, code)

    def _body(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length <= 0:
            return {}
        try:
            return json.loads(self.rfile.read(length).decode("utf-8") or "{}")
        except (ValueError, UnicodeDecodeError):
            return {}

    def _parts(self):
        path = urlsplit(self.path).path
        return [unquote(p) for p in path.strip("/").split("/") if p]

    # ---- GET
    def do_GET(self):
        parts = self._parts()
        try:
            if parts == ["api", "books"]:
                return self._json(list_books())
            if parts == ["api", "importable"]:
                return self._json(scan_importable())
            if parts == ["api", "settings"]:
                return self._json(load_state()["settings"])
            if parts == ["api", "sources"]:
                return self._json(list_sources())
            if parts == ["api", "sources", "importable"]:
                return self._json(scan_source_files())
            if parts == ["api", "purify"]:
                return self._json(purify.stats())
            if parts == ["api", "search"]:
                qs = parse_qs(urlsplit(self.path).query)
                key = (qs.get("q") or [""])[0]
                sid = (qs.get("sourceId") or [""])[0] or None
                return self._json(search_books(key, sid))
            if len(parts) == 4 and parts[0] == "api" and parts[1] == "book":
                bid = parts[2]
                if parts[3] == "toc":
                    return self._json(read_toc(bid))
            if len(parts) == 5 and parts[0] == "api" and parts[1] == "book" \
                    and parts[3] == "chapter":
                bid = parts[2]
                try:
                    idx = int(parts[4])
                except ValueError:
                    return self._err("bad chapter index")
                return self._json(read_chapter(bid, idx))
            return self._err("not found", 404)
        except FileNotFoundError:
            return self._err("book not found", 404)
        except IndexError:
            return self._err("chapter out of range", 404)
        except ValueError as exc:
            return self._err(str(exc))
        except Exception as exc:  # noqa: BLE001
            return self._err("server error: %s" % exc, 500)

    # ---- POST
    def do_POST(self):
        parts = self._parts()
        body = self._body()
        try:
            if parts == ["api", "import"]:
                path = (body.get("path") or "").strip()
                if not path:
                    return self._err("缺少文件路径")
                return self._json(import_file(path))
            if parts == ["api", "settings"]:
                return self._json(update_settings(body))
            if parts == ["api", "sources", "import"]:
                return self._json(import_sources_from(
                    (body.get("path") or "").strip() or None,
                    body.get("text") or None))
            if parts == ["api", "sources", "import_url"]:
                return self._json(import_sources_from_url(body.get("url") or ""))
            if len(parts) == 3 and parts[0] == "api" and parts[1] == "sources":
                return self._json(set_source_enabled(
                    parts[2], bool(body.get("enabled", True))))
            if parts == ["api", "purify"]:
                purify.set_enabled(bool(body.get("enabled", True)))
                return self._json(purify.stats())
            if parts == ["api", "purify", "import"]:
                return self._json(import_purify_rules(body))
            if parts == ["api", "online"]:
                return self._json(add_online_book(body))
            if len(parts) == 4 and parts[0] == "api" and parts[1] == "book" \
                    and parts[3] == "progress":
                bid = parts[2]
                set_progress(bid, body.get("chapter", 0), body.get("percent", 0.0))
                return self._json({"ok": True})
            return self._err("not found", 404)
        except ValueError as exc:
            return self._err(str(exc))
        except RuntimeError as exc:
            return self._err(str(exc), 502)
        except KeyError:
            return self._err("book not found", 404)
        except Exception as exc:  # noqa: BLE001
            return self._err("server error: %s" % exc, 500)

    # ---- DELETE
    def do_DELETE(self):
        parts = self._parts()
        try:
            if len(parts) == 3 and parts[0] == "api" and parts[1] == "book":
                delete_book(parts[2])
                return self._json({"ok": True})
            if len(parts) == 3 and parts[0] == "api" and parts[1] == "sources":
                delete_source(parts[2])
                return self._json({"ok": True})
            return self._err("not found", 404)
        except KeyError:
            return self._err("not found", 404)
        except Exception as exc:  # noqa: BLE001
            return self._err("server error: %s" % exc, 500)


def main():
    migrate_online_toc_order()
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    srv.daemon_threads = True
    srv.serve_forever()


if __name__ == "__main__":
    main()
