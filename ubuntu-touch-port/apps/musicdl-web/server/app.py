'''
Function:
    A modern web-based music search / download / player powered by musicdl.

    The hard, slow part of musicdl is search: for every track it resolves the real
    audio URL (network round-trips), which is why a naive blocking call feels frozen.
    This server never blocks on that. It drives musicdl's per-result `_search` itself,
    watches the shared result list grow, and streams every track to the browser the
    instant it is resolved (Server-Sent Events). A per-source watchdog abandons any
    source that hangs, so one stuck platform can never freeze the whole UI.

Author:
    Built on top of CharlesPikachu/musicdl.
'''
import os
import re
import time
import uuid
import json
import queue
import threading
import requests
from pathlib import Path
from flask import (Flask, request, Response, jsonify, send_from_directory,
                   send_file, stream_with_context)

from musicdl import musicdl

from library import Library, song_key


# ---------------------------------------------------------------------------
# configuration
# ---------------------------------------------------------------------------
HERE = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(HERE, 'static')
DOWNLOAD_DIR = os.environ.get('MUSICDL_DOWNLOAD_DIR') or os.path.join(HERE, 'downloads')
os.makedirs(DOWNLOAD_DIR, exist_ok=True)

# musicdl 每个音源都会在工作目录下建 musicdl_outputs，必须是可写目录：
# click 包目录只读（属主 clickpkg），所以显式指到 ~/.cache 下。
WORK_DIR = os.environ.get('MUSICDL_WORK_DIR') or os.path.join(
    os.path.expanduser('~'), '.cache', 'musicdl-web', 'outputs')
os.makedirs(WORK_DIR, exist_ok=True)

# All sources we expose. Only Migu is enabled by default (per requirement);
# the others are one toggle away in the UI.
SUPPORTED_SOURCES = {
    'MiguMusicClient':    {'label': '咪咕音乐', 'short': 'Migu',    'default': True},
    'NeteaseMusicClient': {'label': '网易云音乐', 'short': 'Netease', 'default': False},
    'KuwoMusicClient':    {'label': '酷我音乐', 'short': 'Kuwo',    'default': True},
    'QQMusicClient':      {'label': 'QQ音乐',   'short': 'QQ',      'default': False},
}
SOURCE_ORDER = ['MiguMusicClient', 'NeteaseMusicClient', 'KuwoMusicClient', 'QQMusicClient']

SEARCH_SIZE_PER_SOURCE = 8       # how many tracks to try to resolve per source
# 每首歌解析要连续发多次请求（搜索页 -> listen-url -> 试听链接验证 -> 歌词），
# 设备走移动 IPv6 到音源时单次请求可达 5s+，8 首在 35s 内只能解析出 1~2 首，
# 表现为"零星搜到"。所以单源上限不能太紧。
PER_SOURCE_TIMEOUT = 30          # 单源硬上限：再慢的源也不让整次搜索等这么久
# 提前收尾：已经出了结果、且连续这么多秒没有新结果，就不等剩下的慢源了。
# 实测网易云经常挂到 90s 也回不来，而咪咕/酷我在 8~10s 就结束；没有这两个
# 参数时用户要干等 90 秒才看到「共 N 首」。
SEARCH_QUIET_STOP = 6.0          # 距最后一个新结果的静默时长
SEARCH_MIN_BEFORE_STOP = 15.0    # 至少搜这么久才允许提前收尾（避免秒退）
RESULT_EXT_TO_MIME = {
    'mp3': 'audio/mpeg', 'flac': 'audio/flac', 'wav': 'audio/wav',
    'm4a': 'audio/mp4', 'aac': 'audio/aac', 'ape': 'audio/x-ape', 'ogg': 'audio/ogg',
}


# ---------------------------------------------------------------------------
# musicdl client manager (one MusicClient, lazily built, holds all sources)
# ---------------------------------------------------------------------------
class ClientManager:
    def __init__(self):
        self._lock = threading.Lock()
        self._mc = None

    def _build(self):
        cfg = {s: {'search_size_per_source': SEARCH_SIZE_PER_SOURCE, 'disable_print': True,
                   'work_dir': WORK_DIR}
               for s in SUPPORTED_SOURCES}
        return musicdl.MusicClient(music_sources=list(SUPPORTED_SOURCES.keys()),
                                   init_music_clients_cfg=cfg)

    def client(self, source):
        with self._lock:
            if self._mc is None:
                self._mc = self._build()
        return self._mc.music_clients[source]


MANAGER = ClientManager()


# ---------------------------------------------------------------------------
# in-memory registry: token -> resolved track (so play/download need no re-search)
# ---------------------------------------------------------------------------
class TrackRegistry:
    def __init__(self):
        self._lock = threading.Lock()
        self._tracks = {}

    def add(self, song_info, source):
        token = uuid.uuid4().hex[:16]
        client = MANAGER.client(source)
        headers = dict(getattr(client, 'default_download_headers', {}) or {})
        headers.update(dict(getattr(song_info, 'default_download_headers', {}) or {}))
        cookies = dict(getattr(client, 'default_download_cookies', {}) or {})
        cookies.update(dict(getattr(song_info, 'default_download_cookies', {}) or {}))
        with self._lock:
            self._tracks[token] = {
                'song_info': song_info,
                'source': source,
                'headers': headers,
                'cookies': cookies,
            }
        return token

    def get(self, token):
        with self._lock:
            return self._tracks.get(token)


REGISTRY = TrackRegistry()
LIB = Library()

# 最近一次单源搜索的异常（用于前端/调试显式暴露，不再静默吞掉）
LAST_SEARCH_ERROR = []


class _NullProgress:
    '''A no-op stand-in for rich.Progress so we can call musicdl's `_search`
    without rendering anything to a terminal.'''
    def add_task(self, *a, **k): return 0
    def update(self, *a, **k): pass
    def advance(self, *a, **k): pass
    def __getattr__(self, _): return lambda *a, **k: None


def _track_payload(song_info, token):
    '''Serialize a SongInfo into the minimal JSON the frontend needs.'''
    def s(v):
        return '' if v is None else str(v)
    ext = s(song_info.ext).lower().lstrip('.')
    return {
        'token': token,
        'source': SUPPORTED_SOURCES.get(s(song_info.source), {}).get('short', s(song_info.source)),
        'source_label': SUPPORTED_SOURCES.get(s(song_info.source), {}).get('label', s(song_info.source)),
        'song_name': s(song_info.song_name) or '未知曲目',
        'singers': s(song_info.singers) or '未知艺人',
        'album': s(song_info.album),
        'ext': ext,
        'file_size': s(song_info.file_size),
        'duration': s(song_info.duration),
        'cover_url': s(song_info.cover_url),
        'has_lyric': bool(getattr(song_info, 'lyric', None)),
        'lossless': ext in {'flac', 'wav', 'ape', 'alac'},
        'downloaded': LIB.find_download(s(song_info.song_name), s(song_info.singers)) is not None,
        'local': False,
        'path': '',
    }


def _entry_from_registry(token, entry):
    '''把内存 registry 里的一次搜索结果，转成可以落盘保存的完整条目。

    保存 download_url / headers 是为了「重启后播放列表还能播」——musicdl 的
    token 只活在进程内存里，光存 token 的话下次冷启动就是一堆死链。
    '''
    song = entry['song_info']
    source = entry['source']
    ext = str(getattr(song, 'ext', '') or '').lstrip('.').lower()
    return {
        'id': token,
        'title': str(getattr(song, 'song_name', '') or '') or '未知曲目',
        'artist': str(getattr(song, 'singers', '') or '') or '未知艺人',
        'album': str(getattr(song, 'album', '') or ''),
        'source': SUPPORTED_SOURCES.get(source, {}).get('short', source),
        'ext': ext,
        'duration': str(getattr(song, 'duration', '') or ''),
        'file_size': str(getattr(song, 'file_size', '') or ''),
        'lossless': ext in {'flac', 'wav', 'ape', 'alac'},
        'url': getattr(song, 'download_url', None),
        'headers': entry.get('headers') or {},
        'cover_url': str(getattr(song, 'cover_url', '') or ''),
        'has_lyric': bool(getattr(song, 'lyric', None)),
        'added_at': int(time.time()),
    }


# ---------------------------------------------------------------------------
# streaming search: drive musicdl per result, emit each track as it resolves
# ---------------------------------------------------------------------------
def search_stream(keyword, sources):
    '''Generator yielding SSE messages. Every source runs concurrently; each
    resolved track is pushed the moment musicdl appends it to its result list.'''
    out = queue.Queue()
    seen_identifiers = set()
    seen_lock = threading.Lock()
    active = {'n': 0}

    def emit(event, data):
        out.put(f'event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n')

    def run_source(source, stop=None):
        try:
            client = MANAGER.client(source)
            progress = _NullProgress()
            try:
                search_urls = client._constructsearchurls(keyword=keyword, rule={}, request_overrides={})
            except Exception as err:
                emit('source_error', {'source': source, 'message': str(err)})
                return
            buckets = [[] for _ in search_urls]
            threads = []
            for i, url in enumerate(search_urls):
                t = threading.Thread(
                    target=_safe_search,
                    args=(client, keyword, url, buckets[i], progress),
                    daemon=True,
                )
                t.start()
                threads.append(t)

            started = time.time()
            deadline = started + PER_SOURCE_TIMEOUT
            last_result_at = started
            cursors = [0] * len(buckets)
            count = 0
            early = False
            while True:
                drained = _drain(buckets, cursors, source, seen_identifiers, seen_lock, emit)
                if drained:
                    count += drained
                    last_result_at = time.time()
                alive = any(t.is_alive() for t in threads)
                if not alive:
                    break
                now = time.time()
                if now > deadline:
                    break
                if stop is not None and stop.is_set():
                    early = True      # 全场已经静默够了，这个源不再等
                    break
                if (count > 0
                        and now - started >= SEARCH_MIN_BEFORE_STOP
                        and now - last_result_at >= SEARCH_QUIET_STOP):
                    # 结果已经出了一批，剩下的页面迟迟不回：先收，别让用户干等
                    early = True
                    break
                time.sleep(0.12)
            # final flush of anything that landed at the very end
            count += _drain(buckets, cursors, source, seen_identifiers, seen_lock, emit)
            timed_out = any(t.is_alive() for t in threads)
            emit('source_done', {'source': source, 'count': count, 'timed_out': timed_out,
                                 'early': early, 'elapsed': round(time.time() - started, 1),
                                 'errors': LAST_SEARCH_ERROR[-2:]})
        except Exception as err:
            emit('source_error', {'source': source, 'message': str(err)})
        finally:
            with seen_lock:
                active['n'] -= 1
                if active['n'] == 0:
                    out.put(None)  # sentinel: all sources finished

    valid = [s for s in SOURCE_ORDER if s in sources]
    if not valid:
        yield 'event: done\ndata: {"count": 0}\n\n'
        return

    active['n'] = len(valid)
    # 全局提前收尾标志：只要有结果、且整场静默 SEARCH_QUIET_STOP 秒，就不再等慢源。
    # （按单源判断不够：网易云偶尔 25s 才回 1 条，自己永远凑不满静默时长，
    #   最终还是要靠 30s 硬上限，用户白等。）
    stop = threading.Event()
    started = time.time()
    last_result_at = started
    total = 0
    for source in valid:
        emit('source_start', {'source': source,
                              'label': SUPPORTED_SOURCES[source]['label']})
        threading.Thread(target=run_source, args=(source, stop), daemon=True).start()

    while True:
        try:
            msg = out.get(timeout=0.4)
        except queue.Empty:
            if (not stop.is_set() and total > 0
                    and time.time() - started >= SEARCH_MIN_BEFORE_STOP
                    and time.time() - last_result_at >= SEARCH_QUIET_STOP):
                stop.set()
            continue
        if msg is None:
            break
        if msg.startswith('event: result'):
            total += 1
            last_result_at = time.time()
        yield msg
    yield f'event: done\ndata: {{"count": {total}}}\n\n'


def _safe_search(client, keyword, url, bucket, progress):
    try:
        # musicdl 的 _search 在不同版本间签名有差异（旧版有 progress_id，2.14 起没有），
        # 这里按实际签名构造参数，避免 TypeError 被静默吞掉导致 0 结果。
        import inspect as _inspect
        params = _inspect.signature(client._search).parameters
        kwargs = {'keyword': keyword, 'search_url': url,
                  'request_overrides': {}, 'song_infos': bucket, 'progress': progress}
        if 'progress_id' in params:
            kwargs['progress_id'] = 0
        client._search(**kwargs)
    except Exception as err:
        LAST_SEARCH_ERROR.append(f'{type(err).__name__}: {err}')


def _drain(buckets, cursors, source, seen, lock, emit):
    '''Emit every newly-appeared track across all page buckets; dedup by id.'''
    emitted = 0
    for i, bucket in enumerate(buckets):
        while cursors[i] < len(bucket):
            song_info = bucket[cursors[i]]
            cursors[i] += 1
            try:
                ident = str(getattr(song_info, 'identifier', None))
                with lock:
                    if ident in seen:
                        continue
                    seen.add(ident)
                token = REGISTRY.add(song_info, source)
                emit('result', _track_payload(song_info, token))
                emitted += 1
            except Exception:
                continue
    return emitted


# ---------------------------------------------------------------------------
# downloads: chunked, with live progress, using the musicdl-resolved URL
# ---------------------------------------------------------------------------
DOWNLOADS = {}
DL_LOCK = threading.Lock()
# 正在下载的曲目（歌名+艺人 -> download_id），防止重复点按并发下载同一首
ACTIVE_DL = {}
ACTIVE_LOCK = threading.Lock()


def _safe_name(name):
    name = re.sub(r'[\\/:*?"<>|]', '_', name or 'track').strip()
    return name[:120] or 'track'


def run_download(download_id, token, key=None):
    try:
        _run_download(download_id, token)
    finally:
        with ACTIVE_LOCK:
            if ACTIVE_DL.get(key) == download_id:
                ACTIVE_DL.pop(key, None)


def _run_download(download_id, token):
    entry = REGISTRY.get(token)
    if not entry:
        _set_dl(download_id, status='error', message='曲目已过期，请重新搜索')
        return
    song = entry['song_info']
    url = getattr(song, 'download_url', None)
    if not isinstance(url, str) or not url.startswith('http'):
        _set_dl(download_id, status='error', message='该曲目没有可用的下载地址')
        return

    source = entry['source']
    sub = os.path.join(DOWNLOAD_DIR, SUPPORTED_SOURCES.get(source, {}).get('short', source))
    os.makedirs(sub, exist_ok=True)
    ext = (str(song.ext) or 'mp3').lstrip('.')
    fname = f"{_safe_name(str(song.song_name))} - {_safe_name(str(song.singers))}.{ext}"
    path = os.path.join(sub, fname)

    try:
        with requests.get(url, headers=entry['headers'], cookies=entry['cookies'],
                          stream=True, timeout=(10, 30), verify=False) as resp:
            resp.raise_for_status()
            total = int(float(resp.headers.get('Content-Length', 0) or 0))
            if total <= 0:
                total = int(getattr(song, 'file_size_bytes', 0) or 0)
            _set_dl(download_id, status='downloading', total=total, downloaded=0,
                    name=fname, path=path)
            done = 0
            last = time.time()
            last_bytes = 0
            tmp = path + '.part'
            with open(tmp, 'wb') as fp:
                for chunk in resp.iter_content(chunk_size=256 * 1024):
                    if not chunk:
                        continue
                    fp.write(chunk)
                    done += len(chunk)
                    now = time.time()
                    if now - last >= 0.25:
                        speed = (done - last_bytes) / (now - last)
                        _set_dl(download_id, downloaded=done, total=total, speed=speed)
                        last, last_bytes = now, done
            os.replace(tmp, path)
            _set_dl(download_id, status='done', downloaded=done,
                    total=total or done, speed=0, name=fname, path=path)
            # 落进「下载历史」：以后不用再搜索，直接用本地文件播放
            try:
                lib_entry = _entry_from_registry(token, entry)
                lib_entry['path'] = path
                lib_entry['size'] = done
                LIB.add_download(lib_entry)
                LIB.attach_path(token, path, done)
                lyric = getattr(song, 'lyric', None)
                if lyric:
                    LIB.save_lyric(token, str(lyric))
            except Exception:
                pass
            _short_dir = os.path.dirname(path).replace(os.path.expanduser('~'), '~')
            _notify('下载完成', '%s 已保存到 %s' % (fname, _short_dir))
    except Exception as err:
        _set_dl(download_id, status='error', message=str(err))


def _notify(title, body):
    '''发一条 Lomiri 系统通知：应用切到后台或锁屏时，下载结果也能看到。
       环境里没有 notifications 服务时静默失败。'''
    try:
        import subprocess
        env = dict(os.environ)
        rt = env.get('XDG_RUNTIME_DIR') or '/run/user/%d' % os.getuid()
        env.setdefault('DBUS_SESSION_BUS_ADDRESS', 'unix:path=%s/bus' % rt)
        subprocess.Popen([
            'gdbus', 'call', '--session',
            '--dest', 'org.freedesktop.Notifications',
            '--object-path', '/org/freedesktop/Notifications',
            '--method', 'org.freedesktop.Notifications.Notify',
            'musicdl', '0', '', title, body, '[]', '{}', '5000',
        ], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass


def _set_dl(download_id, **fields):
    with DL_LOCK:
        rec = DOWNLOADS.setdefault(download_id, {})
        rec.update(fields)
        rec['updated'] = time.time()


def _get_dl(download_id):
    with DL_LOCK:
        return dict(DOWNLOADS.get(download_id, {}))


# ---------------------------------------------------------------------------
# Flask app + routes
# ---------------------------------------------------------------------------
app = Flask(__name__, static_folder=None)
requests.packages.urllib3.disable_warnings()


@app.route('/')
def index():
    resp = send_from_directory(STATIC_DIR, 'index.html')
    resp.headers['Cache-Control'] = 'no-cache'
    return resp


@app.route('/static/<path:fname>')
def static_files(fname):
    resp = send_from_directory(STATIC_DIR, fname)
    # QtWebEngine 5.15 会按启发式规则长期缓存静态文件且不重新校验，
    # 改 CSS/JS 后不生效；no-cache 强制每次带 ETag 重新验证（304 很便宜）。
    resp.headers['Cache-Control'] = 'no-cache'
    return resp


@app.route('/api/sources')
def api_sources():
    return jsonify([
        {'id': sid, 'label': SUPPORTED_SOURCES[sid]['label'],
         'short': SUPPORTED_SOURCES[sid]['short'], 'default': SUPPORTED_SOURCES[sid]['default']}
        for sid in SOURCE_ORDER
    ])


@app.route('/api/search')
def api_search():
    keyword = (request.args.get('q') or '').strip()
    raw_sources = (request.args.get('sources') or '').strip()
    sources = [s for s in raw_sources.split(',') if s in SUPPORTED_SOURCES]
    if not sources:
        sources = [s for s in SOURCE_ORDER if SUPPORTED_SOURCES[s]['default']]
    if not keyword:
        return jsonify({'error': '请输入搜索关键词'}), 400

    @stream_with_context
    def generate():
        yield 'retry: 10000\n\n'
        for msg in search_stream(keyword, sources):
            yield msg

    return Response(generate(), mimetype='text/event-stream',
                    headers={'Cache-Control': 'no-cache', 'X-Accel-Buffering': 'no'})


def _image_mime(head):
    if head[:3] == b'\xff\xd8\xff':
        return 'image/jpeg'
    if head[:4] == b'\x89PNG':
        return 'image/png'
    if head[:4] == b'GIF8':
        return 'image/gif'
    if head[:4] == b'RIFF' and head[8:12] == b'WEBP':
        return 'image/webp'
    return 'image/jpeg'


def _resolve_audio(token):
    '''token -> (url, headers, cookies, ext)，找不到返回 None。'''
    entry = REGISTRY.get(token)
    if entry:
        song = entry['song_info']
        return (getattr(song, 'download_url', None),
                dict(entry['headers']), entry['cookies'],
                (str(song.ext) or 'mp3').lstrip('.').lower())
    saved = LIB.get(token)
    if saved:
        return (saved.get('url'), dict(saved.get('headers') or {}), {},
                (saved.get('ext') or 'mp3').lstrip('.').lower())
    return None


# ---------------------------------------------------------------------------
# 播放准备：给守护进程一个可直接播放的地址
#   本地已下载 -> file://
#   否则       -> 上游 http(s) + 需要的请求头，由守护进程自己拉流
#   不在这里做缓存：实测 10MB 要下 40~60s，用户点歌等不起；而且守护进程本来就
#   不会被挂起，它自己边拉边播既即时又能后台续播。
# ---------------------------------------------------------------------------
def _prepared_item(token):
    '''解析曲目的播放地址（本地文件或远端 URL + 请求头），不可用时返回 None。'''
    local = LIB.local_path(token)
    if local:
        return {'uri': Path(local).as_uri(), 'headers': {},
                'local': True, 'remote': False}

    src = _resolve_audio(token)
    if not src:
        return None
    url, headers, _cookies, _ext = src
    if not isinstance(url, str) or not url.startswith('http'):
        return None

    # 只透传字符串头，cookie 不走（musicdl 这些源目前都用 UA 就够）
    keep = {k: str(v) for k, v in (headers or {}).items()
            if isinstance(k, str) and isinstance(v, (str, int))
            and k.lower() in ('user-agent', 'referer', 'origin', 'cookie')}
    return {'uri': url, 'headers': keep, 'local': False, 'remote': True}


@app.route('/api/prepare/<token>')
def api_prepare(token):
    item = _prepared_item(token)
    if not item:
        return jsonify({'state': 'error', 'message': '曲目已过期，请重新搜索'}), 404
    return jsonify(dict(item, state='ok'))


@app.route('/api/prepare_batch', methods=['POST'])
def api_prepare_batch():
    '''一次性解析整条播放列表，供播放守护进程在后台自动切歌。'''
    data = request.get_json(force=True, silent=True) or {}
    tokens = data.get('tokens') or []
    items = []
    seen = set()
    for token in tokens:
        token = str(token or '')
        if not token or token in seen:
            continue
        seen.add(token)
        item = _prepared_item(token)
        if item:
            item['token'] = token
            items.append(item)
    return jsonify({'items': items})


@app.route('/api/stream/<token>')
def api_stream(token):
    '''Proxy the upstream audio with Range support so <audio> can seek.
       已下载到本地的曲目直接读文件，不走网络、断网也能播。'''
    local = LIB.local_path(token)
    if local:
        resp = send_file(local, conditional=True)
        resp.headers['Cache-Control'] = 'no-cache'
        return resp

    src = _resolve_audio(token)
    if not src:
        return 'expired', 404
    url, upstream_headers, cookies, ext = src
    if not isinstance(url, str) or not url.startswith('http'):
        return 'no audio url', 404

    range_header = request.headers.get('Range')
    if range_header:
        upstream_headers['Range'] = range_header

    try:
        up = requests.get(url, headers=upstream_headers, cookies=cookies,
                          stream=True, timeout=(10, 30), verify=False)
    except Exception as err:
        return f'upstream error: {err}', 502

    resp_headers = {
        'Content-Type': RESULT_EXT_TO_MIME.get(ext, 'application/octet-stream'),
        'Accept-Ranges': 'bytes',
        'Cache-Control': 'no-cache',
    }
    for h in ('Content-Length', 'Content-Range'):
        if h in up.headers:
            resp_headers[h] = up.headers[h]

    def generate():
        try:
            for chunk in up.iter_content(chunk_size=64 * 1024):
                if chunk:
                    yield chunk
        finally:
            up.close()

    return Response(stream_with_context(generate()), status=up.status_code,
                    headers=resp_headers)


@app.route('/api/cover/<token>')
def api_cover(token):
    '''Proxy cover art (some hosts block hotlinking / need referer).
       已有的本地封面直接读；抓下来的封面顺手存一份，重启后列表不至于全是空封面。'''
    cached = LIB.cover_path(token)
    if cached:
        try:
            with open(cached, 'rb') as fp:
                head = fp.read(16)
            return send_file(cached, mimetype=_image_mime(head), max_age=86400)
        except OSError:
            pass

    entry = REGISTRY.get(token)
    if entry:
        url = getattr(entry['song_info'], 'cover_url', None)
        ua = entry['headers'].get('User-Agent', 'Mozilla/5.0')
        persist = LIB.get(token) is not None
    else:
        saved = LIB.get(token)
        if not saved:
            return '', 404
        url = saved.get('cover_url')
        ua = (saved.get('headers') or {}).get('User-Agent', 'Mozilla/5.0')
        persist = True

    if not isinstance(url, str) or not url.startswith('http'):
        return '', 404
    try:
        up = requests.get(url, headers={'User-Agent': ua}, timeout=(10, 20), verify=False)
        ctype = up.headers.get('Content-Type', 'image/jpeg')
        if up.status_code == 200 and persist:
            LIB.save_cover(token, up.content)
        return Response(up.content, status=up.status_code,
                        headers={'Content-Type': ctype,
                                 'Cache-Control': 'public, max-age=86400'})
    except Exception:
        return '', 502


@app.route('/api/lyric/<token>')
def api_lyric(token):
    entry = REGISTRY.get(token)
    if entry:
        text = getattr(entry['song_info'], 'lyric', '') or ''
        if text:
            return jsonify({'lyric': str(text)})
    return jsonify({'lyric': LIB.read_lyric(token)})


# ---------------------------------------------------------------------------
# 我的音乐库：播放列表 / 下载历史 / 播放记录 / 播放状态
# ---------------------------------------------------------------------------
@app.route('/api/library')
def api_library():
    return jsonify(LIB.snapshot())


@app.route('/api/playlist/add', methods=['POST'])
def api_playlist_add():
    data = request.get_json(force=True, silent=True) or {}
    token = data.get('token') or data.get('id')
    if not token:
        return jsonify({'error': '缺少曲目'}), 400
    entry = REGISTRY.get(token)
    if entry:
        added = LIB.add_playlist(_entry_from_registry(token, entry))
        lyric = getattr(entry['song_info'], 'lyric', None)
        if lyric:
            LIB.save_lyric(token, str(lyric))
    else:
        # 不在内存 registry 里：可能是「下载历史」里的条目（重启后 token 已失效）。
        # 以前这里直接返回 added=False，结果从下载历史点「加入播放列表」什么也不做。
        saved = LIB.get(token)
        if not saved:
            return jsonify({'error': '曲目已过期，请重新搜索'}), 404
        added = LIB.add_playlist(dict(saved))
        local = LIB.local_path(token)
        if local:
            # 把本地路径一起写进播放列表，列表里直接显示「本地」且能离线播
            LIB.attach_path(token, local, saved.get('size') or 0)
    return jsonify({'added': added, 'library': LIB.snapshot()})


@app.route('/api/playlist/remove', methods=['POST'])
def api_playlist_remove():
    data = request.get_json(force=True, silent=True) or {}
    LIB.remove_playlist(data.get('token') or data.get('id'))
    return jsonify({'library': LIB.snapshot()})


@app.route('/api/playlist/clear', methods=['POST'])
def api_playlist_clear():
    LIB.clear_playlist()
    return jsonify({'library': LIB.snapshot()})


@app.route('/api/playlist/order', methods=['POST'])
def api_playlist_order():
    data = request.get_json(force=True, silent=True) or {}
    ids = data.get('ids') or []
    if isinstance(ids, list):
        LIB.reorder_playlist([str(i) for i in ids])
    return jsonify({'library': LIB.snapshot()})


@app.route('/api/downloads/remove', methods=['POST'])
def api_downloads_remove():
    data = request.get_json(force=True, silent=True) or {}
    token = data.get('token') or data.get('id')
    entry = LIB.get(token)
    path = (entry or {}).get('path')
    LIB.remove_download(token)
    if data.get('delete_file') and path:
        try:
            os.unlink(path)
        except OSError:
            pass
    return jsonify({'library': LIB.snapshot()})


@app.route('/api/history/record', methods=['POST'])
def api_history_record():
    data = request.get_json(force=True, silent=True) or {}
    token = data.get('token') or data.get('id')
    if not token:
        return jsonify({'error': '缺少曲目'}), 400
    entry = LIB.get(token) or {}
    LIB.record_history(token, entry.get('title', ''), entry.get('artist', ''))
    return jsonify({'ok': True})


@app.route('/api/history/clear', methods=['POST'])
def api_history_clear():
    LIB.clear_history()
    return jsonify({'library': LIB.snapshot()})


@app.route('/api/state', methods=['POST'])
def api_state():
    data = request.get_json(force=True, silent=True) or {}
    fields = {}
    if 'current' in data:
        fields['current'] = data.get('current')
    if 'position' in data:
        try:
            fields['position'] = max(0.0, float(data.get('position') or 0))
        except (TypeError, ValueError):
            pass
    if 'volume' in data:
        try:
            fields['volume'] = min(1.0, max(0.0, float(data.get('volume'))))
        except (TypeError, ValueError):
            pass
    LIB.set_state(**fields)
    return jsonify({'ok': True})


@app.route('/api/download', methods=['POST'])
def api_download():
    data = request.get_json(force=True, silent=True) or {}
    token = data.get('token')
    entry = REGISTRY.get(token)
    if not entry:
        return jsonify({'error': '曲目已过期，请重新搜索'}), 404

    song = entry['song_info']
    s_name = str(song.song_name)
    s_singers = str(song.singers)

    # 已经下载过（文件还在）就不重复下载，前端据此提示「已下载」
    existing = LIB.find_download(s_name, s_singers)
    if existing:
        return jsonify({'already': 'downloaded', 'download_id': None,
                        'name': existing.get('title') or s_name,
                        'path': existing.get('path') or ''})

    key = song_key(s_name, s_singers)
    with ACTIVE_LOCK:
        running = ACTIVE_DL.get(key)
        if running:
            return jsonify({'already': 'downloading', 'download_id': running,
                            'name': s_name})
        download_id = uuid.uuid4().hex[:16]
        ACTIVE_DL[key] = download_id

    _set_dl(download_id, status='starting', downloaded=0, total=0, name=s_name)
    threading.Thread(target=run_download, args=(download_id, token, key), daemon=True).start()
    return jsonify({'download_id': download_id})


@app.route('/api/download/<download_id>/progress')
def api_download_progress(download_id):
    @stream_with_context
    def generate():
        yield 'retry: 10000\n\n'
        while True:
            rec = _get_dl(download_id)
            if not rec:
                yield 'event: error\ndata: {"message":"unknown download"}\n\n'
                return
            yield f'event: progress\ndata: {json.dumps(rec, ensure_ascii=False)}\n\n'
            if rec.get('status') in ('done', 'error'):
                return
            time.sleep(0.3)

    return Response(generate(), mimetype='text/event-stream',
                    headers={'Cache-Control': 'no-cache', 'X-Accel-Buffering': 'no'})


@app.route('/api/file/<download_id>')
def api_file(download_id):
    rec = _get_dl(download_id)
    if not rec or rec.get('status') != 'done' or not rec.get('path'):
        return 'not ready', 404
    path = rec['path']
    return send_from_directory(os.path.dirname(path), os.path.basename(path), as_attachment=True)


if __name__ == '__main__':
    port = int(os.environ.get('PORT', 8808))
    print(f'\n  🎵  Music player running at  http://127.0.0.1:{port}\n  downloads -> {DOWNLOAD_DIR}', flush=True)
    app.run(host='127.0.0.1', port=port, threaded=True, debug=False)
