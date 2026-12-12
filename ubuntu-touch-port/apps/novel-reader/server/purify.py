#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""正文净化。

两层规则：
1. 内置通用规则（纯 Python re）：去零宽字符/网址/站点水印、清理广告行、
   统一省略号与破折号、全角字母数字转半角、拆分超长段落。
2. 导入的 legado「净化规则」：尽力而为。`@js` 规则跳过；PCRE 专有写法
   （\\h、变长后行断言等）无法在 Python re 上编译的也跳过，只应用能编译的。

规则存 ~/.local/share/com.example.novel/replace_rules.json
"""
import hashlib
import json
import os
import re
import threading

DATA_ROOT = os.environ.get("NOVEL_DATA") or os.path.join(
    os.path.expanduser("~"), ".local", "share", "com.example.novel")
RULES_FILE = os.path.join(DATA_ROOT, "replace_rules.json")

_lock = threading.Lock()
_cache = {"mtime": -1.0, "state": None, "compiled": None}

DEFAULT_STATE = {"enabled": True, "items": []}

# ---------------------------------------------------------------- 内置规则

_ZERO_WIDTH = re.compile(r"[\u200b-\u200f\u202a-\u202e\u2060\ufeff\u00ad\u2028\u2029]")
_URL = re.compile(r"(?i)(?:https?://|www\.)[\w\-./?%&=#:@~+]{4,}")
_DOMAIN = re.compile(
    r"(?i)\b[a-z0-9][a-z0-9\-]{1,30}\.(?:com|net|org|cc|cn|tw|info|xyz|club|vip|top|me|la|io|co)"
    r"\b(?:/[^\s，。；！？、）】」』]*)?")
_SITE = re.compile(
    r"(?:笔趣阁|顶点小说|燃文小说网|无弹窗|全文字小?说|手机阅读|手机用户请|"
    r"请记住本站|请牢记本站|首发域名|更新最快|最新章节网|免费阅读|"
    r"[\u4e00-\u9fff]{1,6}(?:中文网|小说网|文学网|阅读网|书城|书屋|书院))")
_PAGE_TIP = re.compile(r"[（(]本章未完[^）)]{0,24}[）)]")
_PAGE_MARK = re.compile(r"第\s*[（(]?\s*\d+\s*/\s*\d+\s*[）)]?\s*页")
_PAGE_ONLY = re.compile(r"^\s*[（(]?\s*\d+\s*/\s*\d+\s*[）)]?\s*$")
_TAG = re.compile(r"</?[a-zA-Z][^>\n]{0,40}>")
_ELLIPSIS = re.compile(r"[.．·•]{2,}|…{2,}")
_DASH = re.compile(r"(?<![0-9])[-—–]{2,}(?![0-9])")
_FULLWIDTH = re.compile(r"[０-９Ａ-Ｚａ-ｚ]")

# 整行广告/求票/站点声明：命中且整行较短时直接丢弃
_AD_LINE = re.compile(
    r"(?i)^\s*(?:ps\d*\s*[：:]?|作者有话要?说|作者的话|求推荐票?|求月票|求订阅|求打赏|"
    r"加入书签|本章未完|本章尚未结束|手机用户请|请记住本站|请牢记本站|百度搜索|"
    r"笔趣阁|顶点小说|燃文|www\.|https?://|【?[上下]一章】?)")
_HAS_WORD = re.compile(r"[\u4e00-\u9fffA-Za-z0-9]")


def _fw_char(m):
    return chr(ord(m.group(0)) - 0xFEE0)


def _split_long_line(line, limit=260, target=220):
    if len(line) <= limit:
        return [line]
    out, start = [], 0
    n = len(line)
    while n - start > limit:
        lo, hi = start + target, min(n, start + limit)
        cut = -1
        for mark in ("。", "！", "？", "…", "；"):
            pos = line.rfind(mark, lo, hi)
            if pos > cut:
                cut = pos
        if cut <= start:
            cut = hi - 1
        out.append(line[start:cut + 1])
        start = cut + 1
        while start < n and line[start] in "”’」』）】 ":
            start += 1
    if start < n:
        out.append(line[start:])
    return out


def _builtin_clean(text):
    text = _ZERO_WIDTH.sub("", text)
    text = _TAG.sub("", text)
    text = _URL.sub("", text)
    text = _DOMAIN.sub("", text)
    text = _SITE.sub("", text)
    text = _PAGE_TIP.sub("", text)
    text = _PAGE_MARK.sub("", text)
    text = _ELLIPSIS.sub("……", text)
    text = _DASH.sub("——", text)
    text = _FULLWIDTH.sub(_fw_char, text)

    lines = []
    for raw in text.split("\n"):
        s = raw.strip()
        if not s:
            continue
        if _PAGE_ONLY.match(s):
            continue
        if len(s) <= 70 and _AD_LINE.match(s):
            continue
        if not _HAS_WORD.search(s):
            continue
        lines.extend(_split_long_line(s))
    return "\n".join(lines)


# ---------------------------------------------------------------- 导入规则

def _translate_pattern(p):
    """把 PCRE 风格规则尽量翻译成 Python re 能编译的形式。

    - \\h / \\H 转成普通字符类；
    - 把散落的内联标志 (?i)(?m) 等收集成全局 flags（Python 要求标志在开头）。
    """
    p = p.replace(r"\h", r"[ \t]").replace(r"\H", r"[^ \t\n]")
    flags = 0
    if "(?-)" in p:
        return p, 0
    for m in re.finditer(r"\(\?([imsx]+)\)", p):
        for ch in m.group(1):
            flags |= {"i": re.I, "m": re.M, "s": re.S, "x": re.X}[ch]
    p = re.sub(r"\(\?[imsx]+\)", "", p)
    return p, flags


def _compilable(item):
    rep = item.get("replacement") or ""
    if "@js" in rep:
        return None
    pat = item.get("pattern") or ""
    if not pat:
        return None
    pat, flags = _translate_pattern(pat)
    try:
        rx = re.compile(pat, flags)
    except (re.error, DeprecationWarning, FutureWarning):
        return None
    repl = re.sub(r"\$(\d)", r"\\g<\1>", rep)
    return (item.get("name") or "规则", rx, repl)


def load_state():
    with _lock:
        try:
            mtime = os.path.getmtime(RULES_FILE)
        except OSError:
            mtime = -1.0
        if _cache["state"] is not None and _cache["mtime"] == mtime:
            return _cache["state"]
        st = json.loads(json.dumps(DEFAULT_STATE))
        if mtime >= 0:
            try:
                with open(RULES_FILE, "r", encoding="utf-8") as f:
                    data = json.load(f)
                if isinstance(data, dict):
                    st["enabled"] = bool(data.get("enabled", True))
                    items = data.get("items")
                    if isinstance(items, list):
                        st["items"] = [i for i in items if isinstance(i, dict)]
            except (OSError, ValueError):
                pass
        _cache["state"] = st
        _cache["mtime"] = mtime
        _cache["compiled"] = None
        return st


def save_state(st):
    os.makedirs(DATA_ROOT, exist_ok=True)
    tmp = RULES_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(st, f, ensure_ascii=False)
    os.replace(tmp, RULES_FILE)
    _cache["state"] = None
    _cache["mtime"] = -1.0


def compiled_rules(st):
    if _cache["compiled"] is None:
        out = []
        for it in st.get("items") or []:
            if not it.get("enabled", True) or not it.get("scopeContent", True):
                continue
            c = _compilable(it)
            if c:
                out.append(c)
        _cache["compiled"] = out
    return _cache["compiled"]


def set_enabled(enabled):
    st = load_state()
    st["enabled"] = bool(enabled)
    save_state(st)
    return st["enabled"]


def looks_like_rules(obj):
    def is_rule_list(v):
        return (isinstance(v, list) and len(v) > 0
                and isinstance(v[0], dict) and "pattern" in v[0] and "replacement" in v[0])

    if is_rule_list(obj):
        return True
    if isinstance(obj, dict):
        for key in ("replaceRules", "rules", "data", "items"):
            if is_rule_list(obj.get(key)):
                return True
    return False


def extract_rule_list(obj):
    if isinstance(obj, list):
        return obj
    if isinstance(obj, dict):
        for key in ("replaceRules", "rules", "data", "items"):
            if isinstance(obj.get(key), list):
                return obj[key]
    return []


def import_rules(raw_items):
    st = load_state()
    old = {i.get("id"): i for i in st.get("items") or []}
    added = 0
    for it in raw_items:
        if not isinstance(it, dict):
            continue
        pat = it.get("pattern")
        if not isinstance(pat, str) or not pat:
            continue
        name = (it.get("name") or "未命名").strip()[:60]
        rid = hashlib.md5((name + pat).encode("utf-8")).hexdigest()[:10]
        rec = {
            "id": rid,
            "name": name,
            "pattern": pat,
            "replacement": it.get("replacement") or "",
            "isRegex": bool(it.get("isRegex", True)),
            "scopeContent": bool(it.get("scopeContent", True)),
            "scopeTitle": bool(it.get("scopeTitle", False)),
            "enabled": bool(it.get("isEnabled", it.get("enabled", True))),
        }
        if rid not in old:
            added += 1
        old[rid] = rec
    st["items"] = list(old.values())
    save_state(st)
    return stats()


def stats():
    st = load_state()
    items = st.get("items") or []
    usable = sum(1 for i in items if i.get("enabled", True) and i.get("scopeContent", True)
                 and _compilable(i))
    js = sum(1 for i in items if "@js" in (i.get("replacement") or ""))
    return {
        "enabled": bool(st.get("enabled", True)),
        "total": len(items),
        "usable": usable,
        "js": js,
        "unsupported": len(items) - usable - js,
    }


# ---------------------------------------------------------------- 应用

def purify_text(text):
    st = load_state()
    if not st.get("enabled", True) or not text:
        return text
    text = _builtin_clean(text)
    for _name, rx, repl in compiled_rules(st):
        try:
            text = rx.sub(repl, text)
        except (re.error, IndexError):
            continue
    return text
