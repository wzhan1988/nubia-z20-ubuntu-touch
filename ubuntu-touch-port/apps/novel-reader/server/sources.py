#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""书源：简化版 legado（阅读 3.0）规则解析，纯标准库实现。

支持的规则子集：
  class.xxx / id.xxx / tag.xxx 组成的 @ 链，或 "@css:.a .b"、纯 CSS 选择器
  @text @ownText @html @all @href @src @content @attr.xxx 提取
  rule##正则##替换（替换可留空表示删除）
  searchUrl 中的 {{key}} / {{page}}，以及 url 后的 ,{"method":"POST",...} 选项
不支持：@js:、@XPath、@json: 等需要脚本或额外解析器的规则。
"""
import gzip
import hashlib
import json
import re
import socket
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from html.parser import HTMLParser

UA = ("Mozilla/5.0 (Linux; Android 13; NX627J) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36")
MAX_BYTES = 3 * 1024 * 1024
DEFAULT_TIMEOUT = 12
MAX_SEARCH_RESULTS = 30

VOID_TAGS = {
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link",
    "meta", "param", "source", "track", "wbr",
}
SKIP_TEXT_TAGS = {"script", "style", "noscript", "template"}
BLOCK_TAGS = {"p", "div", "br", "li", "tr", "h1", "h2", "h3", "h4", "h5",
              "h6", "section", "article", "header", "footer", "dd", "dt",
              "blockquote", "pre", "ul", "ol", "table"}

_SSL_CTX = ssl.create_default_context()
_SSL_CTX.check_hostname = False
_SSL_CTX.verify_mode = ssl.CERT_NONE


class Node(object):
    __slots__ = ("tag", "attrs", "children", "parent", "text")

    def __init__(self, tag, attrs=None, parent=None, text=None):
        self.tag = tag
        self.attrs = attrs or {}
        self.children = []
        self.parent = parent
        self.text = text

    @property
    def classes(self):
        return (self.attrs.get("class") or "").split()

    def __repr__(self):
        return "<Node %s %r>" % (self.tag, self.attrs)


class _TreeBuilder(HTMLParser):
    def __init__(self):
        HTMLParser.__init__(self, convert_charrefs=True)
        self.root = Node("#document")
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = Node(tag, dict(attrs), self.stack[-1])
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        node = Node(tag, dict(attrs), self.stack[-1])
        self.stack[-1].children.append(node)

    def handle_endtag(self, tag):
        for i in range(len(self.stack) - 1, 0, -1):
            if self.stack[i].tag == tag:
                del self.stack[i:]
                return

    def handle_data(self, data):
        if not data:
            return
        node = Node(None, None, self.stack[-1], data)
        self.stack[-1].children.append(node)


def parse_html(html):
    builder = _TreeBuilder()
    try:
        builder.feed(html or "")
        builder.close()
    except Exception:  # noqa: BLE001  HTMLParser 对畸形 HTML 偶尔会抛异常
        pass
    return builder.root


def _element_children(node):
    return [c for c in node.children if c.tag is not None]


def _descendants(node):
    out = []
    stack = list(reversed(_element_children(node)))
    while stack:
        cur = stack.pop()
        out.append(cur)
        stack.extend(reversed(_element_children(cur)))
    return out


def _text_of(node):
    parts = []

    def walk(n):
        if n.tag is None:
            parts.append(n.text or "")
            return
        if n.tag in SKIP_TEXT_TAGS:
            return
        if n.tag == "br":
            parts.append("\n")
            return
        block = n.tag in BLOCK_TAGS
        if block:
            parts.append("\n")
        for c in n.children:
            walk(c)
        if block:
            parts.append("\n")

    walk(node)
    return _norm_text("".join(parts))


def _own_text_of(node):
    parts = [c.text or "" for c in node.children if c.tag is None]
    return _norm_text("".join(parts))


def _norm_text(text):
    """压缩空白但保留段落换行。"""
    text = (text or "").replace("\r", "\n").replace("\u00a0", " ")
    text = text.replace("\u3000", " ")
    text = re.sub(r"[ \t]+", " ", text)
    text = re.sub(r" *\n *", "\n", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def _inner_html(node):
    out = []

    def walk(n):
        for c in n.children:
            if c.tag is None:
                out.append(_escape(c.text or ""))
            elif c.tag in SKIP_TEXT_TAGS:
                continue
            else:
                attrs = "".join(
                    ' %s="%s"' % (k, _escape(v or "")) for k, v in c.attrs.items())
                if c.tag in VOID_TAGS:
                    out.append("<%s%s>" % (c.tag, attrs))
                else:
                    out.append("<%s%s>" % (c.tag, attrs))
                    walk(c)
                    out.append("</%s>" % c.tag)

    walk(node)
    return "".join(out)


def _escape(s):
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


# ---------------------------------------------------------------- CSS 子集

def _split_selector(selector):
    """按顶层逗号拆选择器组。"""
    groups, cur, depth, quote = [], [], 0, ""
    for ch in selector:
        if quote:
            cur.append(ch)
            if ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
            cur.append(ch)
        elif ch in "[(":
            depth += 1
            cur.append(ch)
        elif ch in "])":
            depth = max(0, depth - 1)
            cur.append(ch)
        elif ch == "," and depth == 0:
            groups.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    if cur:
        groups.append("".join(cur).strip())
    return [g for g in groups if g]


def _tokenize(selector):
    """拆成 [(combinator, simple_selector)]，combinator 为 ' ' 或 '>'。"""
    tokens, buf, depth, quote = [], [], 0, ""
    pending_comb = None

    def flush():
        nonlocal buf, pending_comb
        simple = "".join(buf).strip()
        if simple:
            tokens.append((pending_comb or " ", simple))
            pending_comb = None
        buf = []

    for ch in selector:
        if quote:
            buf.append(ch)
            if ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
            buf.append(ch)
        elif ch in "[(":
            depth += 1
            buf.append(ch)
        elif ch in "])":
            depth = max(0, depth - 1)
            buf.append(ch)
        elif depth == 0 and ch in " \t\n>+~":
            flush()
            if ch in ">+~":
                pending_comb = ch
        else:
            buf.append(ch)
    flush()
    return tokens


def _parse_simple(simple):
    """解析单个简单选择器，返回 (tag, id, classes, attrs, pseudos)。"""
    m = re.match(r"^([a-zA-Z][\w-]*|\*)", simple)
    tag = m.group(1).lower() if m else "*"
    rest = simple[m.end():] if m else simple
    ident = None
    classes = []
    attrs = []
    pseudos = []
    i = 0
    while i < len(rest):
        ch = rest[i]
        if ch == "#":
            j = i + 1
            while j < len(rest) and (rest[j].isalnum() or rest[j] in "-_"):
                j += 1
            ident = rest[i + 1:j]
            i = j
        elif ch == ".":
            j = i + 1
            while j < len(rest) and (rest[j].isalnum() or rest[j] in "-_"):
                j += 1
            classes.append(rest[i + 1:j])
            i = j
        elif ch == "[":
            j = rest.find("]", i)
            if j < 0:
                break
            body = rest[i + 1:j]
            am = re.match(r"^([\w:-]+)\s*(?:([~^$*|]?=)\s*[\"']?([^\"']*)[\"']?)?$", body)
            if am:
                attrs.append((am.group(1).lower(), am.group(2), am.group(3)))
            i = j + 1
        elif ch == ":":
            j = i + 1
            while j < len(rest) and rest[j] in ":":
                j += 1
            k = j
            while k < len(rest) and (rest[k].isalnum() or rest[k] in "-_"):
                k += 1
            name = rest[j:k]
            arg = None
            if k < len(rest) and rest[k] == "(":
                e = rest.find(")", k)
                if e < 0:
                    break
                arg = rest[k + 1:e]
                k = e + 1
            pseudos.append((name.lower(), arg))
            i = k
        else:
            i += 1
    return tag, ident, classes, attrs, pseudos


def _match_simple(node, simple):
    if node is None or node.tag is None:
        return False
    tag, ident, classes, attrs, pseudos = _parse_simple(simple)
    if tag != "*" and node.tag.lower() != tag:
        return False
    if ident and node.attrs.get("id") != ident:
        return False
    node_classes = node.classes
    for cls in classes:
        if cls not in node_classes:
            return False
    for name, op, val in attrs:
        have = node.attrs.get(name)
        if have is None:
            return False
        if op is None:
            continue
        if op == "=" and have != val:
            return False
        if op == "^=" and not have.startswith(val):
            return False
        if op == "$=" and not have.endswith(val):
            return False
        if op == "*=" and val not in have:
            return False
        if op == "~=" and val not in have.split():
            return False
    for name, arg in pseudos:
        if name in ("first-child", "last-child", "nth-child", "nth-of-type"):
            siblings = _element_children(node.parent) if node.parent else [node]
            try:
                idx = siblings.index(node)
            except ValueError:
                return False
            if name == "first-child" and idx != 0:
                return False
            if name == "last-child" and idx != len(siblings) - 1:
                return False
            if name == "nth-child" and arg:
                if not _nth_match(arg, idx + 1):
                    return False
        elif name == "eq" and arg is not None:
            continue  # 逐个过滤时无法判断序号，交给上层处理
    return True


def _nth_match(expr, pos):
    expr = (expr or "").strip().lower().replace(" ", "")
    if expr in ("odd",):
        return pos % 2 == 1
    if expr in ("even",):
        return pos % 2 == 0
    if expr in ("n", "1n"):
        return True
    m = re.match(r"^(-?\d*)n([+-]\d+)?$", expr)
    if m:
        a = m.group(1)
        a = -1 if a == "-" else (1 if a in ("", "+") else int(a))
        b = int(m.group(2) or 0)
        if a == 0:
            return pos == b
        k = (pos - b) / float(a)
        return k >= 0 and abs(k - round(k)) < 1e-9
    try:
        return pos == int(expr)
    except ValueError:
        return True


def _select(nodes, selector):
    groups = _split_selector(selector)
    if not groups:
        return []
    out, seen = [], set()
    for node in nodes:
        for group in groups:
            current = [node]
            for comb, simple in _tokenize(group):
                nxt = []
                for cur in current:
                    if comb == ">":
                        candidates = _element_children(cur)
                    elif comb == "+":
                        siblings = _element_children(cur.parent) if cur.parent else []
                        try:
                            idx = siblings.index(cur)
                        except ValueError:
                            continue
                        candidates = siblings[idx + 1:idx + 2]
                    elif comb == "~":
                        siblings = _element_children(cur.parent) if cur.parent else []
                        try:
                            idx = siblings.index(cur)
                        except ValueError:
                            continue
                        candidates = siblings[idx + 1:]
                    else:
                        candidates = _descendants(cur)
                    for cand in candidates:
                        if _match_simple(cand, simple):
                            nxt.append(cand)
                current = nxt
                if not current:
                    break
            for hit in current:
                key = id(hit)
                if key not in seen:
                    seen.add(key)
                    out.append(hit)
    return out


# ---------------------------------------------------------------- 规则执行

EXTRACT_OPS = {"text", "owntext", "html", "all", "href", "src", "content",
               "title", "alt", "value", "textnodes"}


def _to_css(step):
    s = step.strip()
    low = s.lower()
    if low.startswith("class."):
        return "." + s[6:].strip()
    if low.startswith("id."):
        return "#" + s[3:].strip()
    if low.startswith("tag."):
        return s[4:].strip()
    if low.startswith("@css:"):
        return s[5:].strip()
    return s


def _is_op(step):
    s = step.strip()
    low = s.lower()
    return low in EXTRACT_OPS or low.startswith("attr.") or low.startswith("attr=")


def _split_step(step):
    """把 legado 的下标写法（a.0 / class.x.1 / dd.2:3）拆成 (CSS, 下标切片)。"""
    css = _to_css(step)
    m = re.match(r"^(.*)\.(-?\d+):(-?\d+)$", css)
    if m and m.group(1):
        return m.group(1), (int(m.group(2)), int(m.group(3)))
    m = re.match(r"^(.*)\.(-?\d+)$", css)
    if m and m.group(1):
        return m.group(1), int(m.group(2))
    return css, None


def _select_step(nodes, step):
    """按上下文节点逐个执行选择器，支持 `.下标` / `.起:止` 取第 N 个结果。"""
    css, idx = _split_step(step)
    out, seen = [], set()
    for node in nodes:
        hits = _select([node], css)
        if isinstance(idx, tuple):
            hits = hits[idx[0]:idx[1] + 1]
        elif isinstance(idx, int):
            hits = hits[idx:idx + 1] if idx >= 0 else hits[idx:]
        for hit in hits:
            key = id(hit)
            if key not in seen:
                seen.add(key)
                out.append(hit)
    return out


def _extract(node, op):
    low = op.strip().lower()
    if low == "text":
        return _text_of(node)
    if low == "owntext":
        return _own_text_of(node)
    if low == "html":
        return _html_to_text(_inner_html(node))
    if low == "all":
        return _text_of(node)
    if low == "textnodes":
        return _text_of(node)
    if low in ("href", "src", "content", "title", "alt", "value"):
        return (node.attrs.get(low) or "").strip()
    if op.lower().startswith("attr."):
        return (node.attrs.get(op[5:].strip().lower()) or "").strip()
    if op.lower().startswith("attr="):
        return (node.attrs.get(op[5:].strip().lower()) or "").strip()
    return _text_of(node)


def _html_to_text(html):
    html = re.sub(r"(?is)<(script|style).*?</\1>", "", html or "")
    html = re.sub(r"(?i)<br\s*/?>", "\n", html)
    html = re.sub(r"(?i)</(p|div|h[1-6]|li|tr)>", "\n", html)
    html = re.sub(r"<[^>]+>", "", html)
    html = html.replace("&nbsp;", " ").replace("&amp;", "&")
    html = html.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", '"')
    return html


def _post_process(value, rule):
    """处理 rule##正则##替换（替换里 $1..$9 转成 Python 的反向引用）。"""
    if "##" not in rule:
        return value
    parts = rule.split("##")
    if len(parts) < 2 or not parts[1]:
        return value
    try:
        pattern = re.compile(parts[1], re.S)
    except re.error:
        return value
    repl = parts[2] if len(parts) > 2 else ""
    repl = re.sub(r"\$(\d)", r"\\\1", repl)
    return pattern.sub(repl, value)


def apply_rule(nodes, rule):
    """执行规则，返回 [Node] 或 [str]。"""
    if not rule:
        return []
    original = rule.strip()
    # ##正则##替换 只影响取值，不参与 @ 规则拆分
    parse_rule = original.split("##", 1)[0]
    if parse_rule.startswith("@css:"):
        parse_rule = parse_rule[5:]
    parts = [p for p in parse_rule.split("@") if p != ""]
    if not parts:
        return []

    current = list(nodes)
    i = 0
    while i < len(parts) and not _is_op(parts[i]):
        current = _select_step(current, parts[i])
        i += 1
        if not current:
            return []

    ops = [p for p in parts[i:] if p]
    if not ops:
        return current

    out = []
    for node in current:
        value = _extract(node, ops[0])
        out.append(_post_process(value, original))
    return [v for v in out if v]


# ---------------------------------------------------------------- HTTP

def _decode(raw, charset):
    encs = []
    if charset:
        encs.append(charset)
    encs.extend(["utf-8", "gb18030"])
    for enc in encs:
        try:
            return raw.decode(enc)
        except (LookupError, UnicodeDecodeError):
            continue
    return raw.decode("utf-8", "replace")


def http_get(url, source=None, data=None, timeout=None, limit=None, retries=1):
    source = source or {}
    timeout = timeout or source.get("timeout") or DEFAULT_TIMEOUT
    headers = {
        "User-Agent": source.get("ua") or UA,
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.6",
        "Accept-Encoding": "gzip",
    }
    if data is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded"

    last_error = None
    for attempt in range(retries + 1):
        req = urllib.request.Request(url, data=data, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout, context=_SSL_CTX) as resp:
                raw = resp.read(limit or MAX_BYTES)
                charset = resp.headers.get_content_charset()
                if "gzip" in (resp.headers.get("Content-Encoding") or "").lower():
                    try:
                        raw = gzip.decompress(raw)
                    except OSError:
                        pass
            return _decode(raw, charset or source.get("charset"))
        except urllib.error.HTTPError as exc:
            raise RuntimeError("HTTP %s" % exc.code)
        except urllib.error.URLError as exc:
            reason = exc.reason
            timed_out = isinstance(reason, (TimeoutError, socket.timeout)) \
                or "timed out" in str(reason)
            if timed_out and attempt < retries:
                last_error = reason
                continue
            raise RuntimeError("网络不可达: %s" % (reason,))
        except (TimeoutError, socket.timeout) as exc:
            if attempt < retries:
                last_error = exc
                continue
            raise RuntimeError("请求超时")
        except Exception as exc:  # noqa: BLE001
            raise RuntimeError("请求失败: %s" % (exc,))
    raise RuntimeError("请求失败: %s" % (last_error,))


def build_url(template, key, page=1, base=""):
    url = (template or "").strip()
    if not url:
        raise RuntimeError("书源缺少搜索地址")
    # 去掉 ,{"method":...} 选项，只保留纯 url 部分
    body = None
    method = "GET"
    m = re.search(r",\s*(\{.*\})\s*$", url)
    if m:
        try:
            opts = json.loads(m.group(1))
        except ValueError:
            opts = {}
        url = url[:m.start()].strip()
        method = (opts.get("method") or "GET").upper()
        raw_body = opts.get("body") or ""
        body = raw_body.replace("{{key}}", key).replace("{{page}}", str(page))
        body = body.encode("utf-8")
        if method == "GET":
            method = "POST"
    key_q = urllib.parse.quote(key.encode("utf-8"), safe="")
    url = url.replace("{{key}}", key_q).replace("{{page}}", str(page))
    if base and not re.match(r"^https?://", url, re.I):
        url = urllib.parse.urljoin(base, url)
    if not re.match(r"^https?://", url, re.I):
        raise RuntimeError("搜索地址不是 http(s)")
    return url, method, body


def _resolve(base, url):
    url = (url or "").strip()
    if not url:
        return ""
    return urllib.parse.urljoin(base, url)


def _first(values):
    for v in values:
        if isinstance(v, str) and v.strip():
            return v.strip()
        if isinstance(v, Node):
            t = _text_of(v)
            if t:
                return t
    return ""


def _field(node, rule):
    if not rule:
        return ""
    return _first(apply_rule([node], rule))


# ---------------------------------------------------------------- 书源规范化

def normalize_source(raw):
    if not isinstance(raw, dict):
        raise ValueError("书源不是对象")
    url = (raw.get("bookSourceUrl") or raw.get("sourceUrl") or "").strip()
    name = (raw.get("bookSourceName") or raw.get("name") or "").strip()
    if not url or not name:
        raise ValueError("书源缺少名称或地址")

    def rules(obj_name, legacy_map):
        node = raw.get(obj_name)
        out = {}
        if isinstance(node, dict):
            out.update({k: v for k, v in node.items() if isinstance(v, str)})
        for new_key, old_key in legacy_map.items():
            if new_key not in out and isinstance(raw.get(old_key), str):
                val = raw.get(old_key)
                if val:
                    out[new_key] = val
        return out

    search = rules("ruleSearch", {
        "bookList": "ruleSearchList",
        "name": "ruleSearchName",
        "author": "ruleSearchAuthor",
        "kind": "ruleSearchKind",
        "lastChapter": "ruleSearchLastChapter",
        "intro": "ruleSearchIntroduce",
        "coverUrl": "ruleSearchCoverUrl",
        "bookUrl": "ruleSearchNoteUrl",
    })
    book_info = rules("ruleBookInfo", {
        "name": "ruleBookName",
        "author": "ruleBookAuthor",
        "intro": "ruleIntroduce",
        "coverUrl": "ruleCoverUrl",
        "tocUrl": "ruleChapterUrl",
    })
    toc = rules("ruleToc", {
        "chapterList": "ruleChapterList",
        "chapterName": "ruleChapterName",
        "chapterUrl": "ruleContentUrl",
        "nextTocUrl": "ruleChapterUrlNext",
    })
    content = rules("ruleContent", {})
    if isinstance(raw.get("ruleContent"), str) and raw["ruleContent"]:
        content.setdefault("content", raw["ruleContent"])

    sid = hashlib.md5(url.encode("utf-8")).hexdigest()[:12]

    return {
        "id": sid,
        "name": name,
        "url": url,
        "group": (raw.get("bookSourceGroup") or "").strip(),
        "enabled": bool(raw.get("enabled", True)),
        "charset": (raw.get("charset") or raw.get("bookSourceCharset") or "").strip(),
        "searchUrl": (raw.get("searchUrl") or "").strip(),
        "ruleSearch": search,
        "ruleBookInfo": book_info,
        "ruleToc": toc,
        "ruleContent": content,
        "added": int(time.time()),
    }


# ---------------------------------------------------------------- 业务操作

def search(source, key, timeout=None, retries=1):
    if not source.get("enabled", True):
        return []
    rule = source.get("ruleSearch") or {}
    if not rule.get("bookList"):
        raise RuntimeError("书源缺少搜索列表规则")
    url, method, body = build_url(source.get("searchUrl"), key,
                                  base=source.get("url") or "")
    html = http_get(url, source, data=body if method == "POST" else None,
                    timeout=timeout, retries=retries)
    doc = parse_html(html)
    nodes = apply_rule([doc], rule["bookList"])
    results = []
    for node in nodes:
        if not isinstance(node, Node):
            continue
        title = _field(node, rule.get("name"))
        if not title:
            continue
        book_url = _field(node, rule.get("bookUrl"))
        if not book_url and node.tag == "a":
            book_url = node.attrs.get("href") or ""
        book_url = _resolve(source["url"], book_url)
        author = _field(node, rule.get("author"))
        if author.startswith("作者"):
            author = re.sub(r"^作者[:：\s]*", "", author)
        price = _field(node, rule.get("kind"))
        last = _field(node, rule.get("lastChapter"))
        intro = _field(node, rule.get("intro"))
        if len(intro) > 120:
            intro = intro[:120] + "…"
        results.append({
            "title": title,
            "author": author,
            "kind": price,
            "lastChapter": last,
            "intro": intro,
            "coverUrl": _resolve(source["url"], _field(node, rule.get("coverUrl"))),
            "bookUrl": book_url,
            "sourceId": source["id"],
            "sourceName": source["name"],
        })
        if len(results) >= MAX_SEARCH_RESULTS:
            break
    return results


def fetch_book_info(source, book_url, fallback=None):
    fallback = fallback or {}
    info = {"title": fallback.get("title", ""), "author": fallback.get("author", ""),
            "intro": fallback.get("intro", ""), "coverUrl": fallback.get("coverUrl", ""),
            "tocUrl": book_url}
    rule = source.get("ruleBookInfo") or {}
    if not rule:
        return info
    try:
        html = http_get(book_url, source)
    except RuntimeError:
        return info
    doc = parse_html(html)
    for key in ("name", "author", "intro", "coverUrl", "tocUrl"):
        val = _field(doc, rule.get(key))
        if not val:
            continue
        if key == "name":
            info["title"] = val
        elif key == "tocUrl":
            info["tocUrl"] = _resolve(book_url, val)
        elif key == "coverUrl":
            info["coverUrl"] = _resolve(book_url, val)
        else:
            info[key] = val
    if info["author"].startswith("作者"):
        info["author"] = re.sub(r"^作者[:：\s]*", "", info["author"])
    return info


def fetch_toc(source, toc_url):
    rule = source.get("ruleToc") or {}
    list_rule = rule.get("chapterList")
    if not list_rule:
        raise RuntimeError("书源缺少目录规则")
    html = http_get(toc_url, source)
    doc = parse_html(html)
    nodes = apply_rule([doc], list_rule)
    chapters = []
    for node in nodes:
        if not isinstance(node, Node):
            continue
        title = _field(node, rule.get("chapterName"))
        url = _field(node, rule.get("chapterUrl"))
        if not title or not url:
            continue
        chapters.append({"title": title, "url": _resolve(toc_url, url)})
    if not chapters:
        raise RuntimeError("没有解析到章节，书源规则可能已失效")
    return chapters


_PAGE_INFO_RE = re.compile(r"第\s*[（(]?\s*(\d+)\s*/\s*(\d+)\s*[）)]?\s*页")
_PAGE_STANDALONE_RE = re.compile(r"(?:^|>)\s*[（(]\s*(\d+)\s*/\s*(\d+)\s*[）)]\s*(?:<|$)")


def page_info(html):
    """识别「第(1/3)页」这类分页标记，返回 (当前页, 总页数)，没有则 (0, 0)。"""
    m = _PAGE_INFO_RE.search(html)
    if not m:
        m = _PAGE_STANDALONE_RE.search(html)
    if not m:
        return 0, 0
    return int(m.group(1)), int(m.group(2))


def content_looks_truncated(text):
    """缓存正文末尾若还是「第(1/3)页」，说明只抓了第一页，需要重抓。"""
    m = _PAGE_INFO_RE.search(text)
    return bool(m and int(m.group(1)) < int(m.group(2)))


def _find_next_page(html, page_no):
    """优先找「下一页」链接；否则找带页号的链接（有些站把下一页写成「下一章」）。"""
    next_text_hit, page_hit = "", ""
    for m in re.finditer(r"<a\b[^>]*?href=[\"']([^\"']+)[\"'][^>]*>(.*?)</a>",
                         html, re.I | re.S):
        href = m.group(1).strip()
        if not href or href.startswith(("#", "javascript:")) or href == "javascript:;":
            continue
        text = re.sub(r"<[^>]+>", "", m.group(2)).strip()
        if any(k in text for k in ("下一页", "下页", "下一頁")) and not next_text_hit:
            next_text_hit = href
        if not page_hit and re.search(r"_%d(?:\.html?|/)$" % (page_no + 1), href):
            page_hit = href
    return next_text_hit or page_hit


def _synth_next_page(url, page_no):
    """按 URL 规律拼下一页：_2/、_2.html、page=2。"""
    sp = urllib.parse.urlsplit(url)
    path, qs = sp.path, sp.query
    nxt = page_no + 1
    if re.search(r"_\d+(\.html?|/)$", path):
        path = re.sub(r"_\d+(\.html?|/)$", r"_%d\1" % nxt, path)
    elif path.endswith("/"):
        path = path[:-1] + "_%d/" % nxt
    elif re.search(r"\.html?$", path):
        path = re.sub(r"\.(html?)$", r"_%d.\1" % nxt, path)
    elif re.search(r"(?:^|&)page=\d+", qs):
        qs = re.sub(r"(^|&)page=\d+", r"\g<1>page=%d" % nxt, qs)
    else:
        return ""
    return urllib.parse.urlunsplit((sp.scheme, sp.netloc, path, qs, ""))


def fetch_content(source, chapter_url):
    rule = source.get("ruleContent") or {}
    content_rule = rule.get("content")
    if not content_rule:
        raise RuntimeError("书源缺少正文规则")
    next_rule = rule.get("nextContentUrl") or ""
    parts, visited, url = [], set(), chapter_url
    total_pages, expect, follows = 0, 1, 0
    for _ in range(12):
        if not url or url in visited:
            break
        visited.add(url)
        html = http_get(url, source)
        cur, total = page_info(html)
        if total > 1:
            # 已进入分页模式：页号必须连续，避免把「下一章」拼进来
            if cur != expect:
                break
            total_pages = total
        doc = parse_html(html)
        values = apply_rule([doc], content_rule)
        for v in values:
            if isinstance(v, str):
                parts.append(v)
            elif isinstance(v, Node):
                parts.append(_text_of(v))

        if total_pages:
            if cur >= total_pages:
                break
            nxt = _find_next_page(html, cur) or _synth_next_page(url, cur)
        else:
            if not next_rule or follows >= 5:
                break
            nxt = _first(apply_rule([doc], next_rule))
            follows += 1
        if not nxt:
            break
        url = _resolve(url, nxt)
        expect = cur + 1
        if not total_pages:
            expect = 0
    text = "\n".join(parts)
    if not text.strip():
        raise RuntimeError("没有解析到正文")
    return clean_content(text)


def clean_content(text):
    text = _html_to_text(text)
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    text = text.replace("\u3000", " ")
    text = _PAGE_INFO_RE.sub("", text)
    lines = []
    for line in text.split("\n"):
        line = re.sub(r"[ \t\u00a0]+", " ", line).strip()
        if line in ("上一章", "下一章", "章节目录", "返回目录", "加入书签"):
            continue
        lines.append(line)
    text = "\n".join(lines)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()
