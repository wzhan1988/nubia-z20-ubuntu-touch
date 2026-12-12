#!/usr/bin/env python3
'''
musicdl 播放守护进程。

为什么需要它：
    Ubuntu Touch 的应用退到后台时，lomiri-app-launch 会对**整个应用 cgroup**
    发 SIGSTOP —— 网页里的 <audio> 和本地 Flask 后端会一起冻住，后台必然断声。
    这个进程以 systemd user service 运行，是应用 scope 的**兄弟**而不是子进程，
    所以应用被挂起时它照样能在 PulseAudio 上出声。

职责：
    播放/暂停/seek/音量/进度，并在 EOS 时按前端同步来的播放列表自动切歌。
    远程曲目的 uri 和请求头由前端先经后端 /api/prepare 解析好再传进来，
    守护进程本身不依赖任何会被冻结的进程。

控制面：
    HTTP 127.0.0.1:8810（只监听回环，CORS 放开给 webview 用）
      GET  /status            -> {state, position, duration, volume, ended, error,
                                  uri, token, index, queue_len}
      POST /play   {uri, position, headers, token}
      POST /queue  {items:[{token,uri,headers}], current}
      POST /pause | /resume | /stop
      POST /seek   {position}
      POST /volume {value}

后台自动切歌：
    应用被 SIGSTOP 后网页脚本不再运行，无法处理 <audio> 的 ended。
    所以前端在起播时把整条播放列表（已解析好的 uri+headers）同步到 /queue，
    守护进程在 EOS 时自动播下一首；应用恢复后再按 /status 里的 token 对齐 UI。
'''
import json
import os
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import gi

gi.require_version('Gst', '1.0')
from gi.repository import GLib, GObject, Gst  # noqa: E402

PORT = int(os.environ.get('MUSICDL_PLAYER_PORT', '8810'))
CACHE = os.path.join(os.path.expanduser('~'), '.cache', 'musicdl-web')
LOG = os.path.join(CACHE, 'player.log')

Gst.init(None)

STATE = {
    'state': 'stopped',      # playing / paused / stopped
    'position': 0.0,
    'duration': 0.0,
    'volume': 0.75,
    'uri': '',
    'token': '',             # 当前曲目 token（前端恢复时据此对齐 UI）
    'index': -1,             # 当前曲目在 QUEUE 里的下标
    'queue_len': 0,
    'error': '',
    'error_streak': 0,       # 连续失败计数：整条队列都播不了时不要死循环
    'paused_by': '',         # 'bluetooth' = 蓝牙断开时自动暂停
    'ended': 0,              # 自增计数：前端用它判断「这一次」播完了
}
LOCK = threading.Lock()
PENDING_SEEK = [None]       # 单位秒；等 preroll 完成后执行
# 播放列表队列（前端在起播时整体同步过来），EOS 时由守护进程自行前进
QUEUE = []


def log(*args):
    try:
        os.makedirs(CACHE, exist_ok=True)
        with open(LOG, 'a', encoding='utf-8') as fp:
            fp.write(time.strftime('[%m-%d %H:%M:%S] ') +
                     ' '.join(str(a) for a in args) + '\n')
    except OSError:
        pass


player = Gst.ElementFactory.make('playbin', 'player')
if player is None:
    raise SystemExit('playbin 不可用（GStreamer 插件缺失）')
player.set_property('volume', STATE['volume'])
bus = player.get_bus()
bus.add_signal_watch()

# 播放远端 http(s) 时把上游要求的请求头带给 souphttpsrc。
# musicdl 的源基本只认 User-Agent（少数还要 Referer），拿不到就会被拒。
HEADERS = {}


def _on_source_setup(_playbin, source):
    """playbin 给 http 源时调用：把 HEADERS 挂到 souphttpsrc 的 extra-headers。"""
    if source.find_property('ssl-strict'):
        # 和之前 Flask 里 requests(verify=False) 对齐：个别源证书链不完整，
        # 一旦严格校验就会整首播不出来。
        try:
            source.set_property('ssl-strict', False)
        except Exception:
            pass
    if not HEADERS or not source.find_property('extra-headers'):
        return
    try:
        st = Gst.Structure.new_empty('headers')
        for k, v in HEADERS.items():
            gv = GObject.Value()
            gv.init(GObject.TYPE_STRING)
            gv.set_string(str(v))
            st.set_value(k, gv)
        source.set_property('extra-headers', st)
        log('headers ->', ','.join(HEADERS.keys()))
    except Exception as err:      # 头设置失败也让播放继续，别整首挂掉
        log('headers failed', err)


player.connect('source-setup', _on_source_setup)


def _set_state(state):
    player.set_state(state)


def _start_playback(uri, seek=0.0, headers=None):
    '''切到指定 uri 并开始播放（/play 与 EOS 自动下一首共用）。'''
    HEADERS.clear()
    if isinstance(headers, dict):
        HEADERS.update({str(k): str(v) for k, v in headers.items() if v})
    PENDING_SEEK[0] = seek if seek > 0.5 else None
    player.set_state(Gst.State.NULL)
    player.set_property('uri', uri)
    player.set_state(Gst.State.PLAYING)


def _goto_next(reason=''):
    '''按队列前进一首（EOS 与「这首歌放不出来」共用）。返回是否真的切了。'''
    with LOCK:
        if not QUEUE:
            return False
        idx = STATE.get('index', -1)
        nidx = 0 if idx < 0 else (idx + 1) % len(QUEUE)
        nxt = dict(QUEUE[nidx])
        nxt['index'] = nidx
        STATE.update(state='playing', position=0.0, duration=0.0, error='',
                     paused_by='', index=nidx, token=nxt.get('token') or '',
                     uri=nxt.get('uri') or '')
    _start_playback(nxt.get('uri') or '', 0.0, nxt.get('headers') or {})
    log('auto next ->', reason or '', nxt.get('token') or nxt.get('uri'))
    return True


def _on_message(_bus, msg):
    t = msg.type
    if t == Gst.MessageType.EOS:
        log('EOS')
        with LOCK:
            STATE['state'] = 'stopped'
            STATE['ended'] += 1
            STATE['position'] = STATE['duration']
            STATE['error_streak'] = 0      # 完整播完 = 链接没问题，重置失败计数
        if not _goto_next('eos'):
            _set_state(Gst.State.NULL)
    elif t == Gst.MessageType.ERROR:
        err, dbg = msg.parse_error()
        log('ERROR', err.message, dbg)
        pos = _query_pos() or 0.0
        with LOCK:
            # 已经播了 5 秒以上才断，说明链接本身是好的（中途网络抖），不算「坏曲目」
            if pos > 5:
                STATE['error_streak'] = 0
            STATE['error_streak'] = int(STATE.get('error_streak') or 0) + 1
            STATE['state'] = 'stopped'
            STATE['error'] = err.message
            # 整条队列都失败过一遍就停下，别在坏链接上空转刷日志
            give_up = (not QUEUE) or STATE['error_streak'] >= max(1, len(QUEUE))
        _set_state(Gst.State.NULL)
        if give_up:
            log('give up: every queued track failed')
        elif _goto_next('error'):
            pass
    elif t == Gst.MessageType.ASYNC_DONE:
        seek = PENDING_SEEK[0]
        if seek is not None:
            PENDING_SEEK[0] = None
            player.seek_simple(Gst.Format.TIME,
                               Gst.SeekFlags.FLUSH | Gst.SeekFlags.KEY_UNIT,
                               int(seek * Gst.SECOND))
            log('pending seek ->', seek)
    elif t == Gst.MessageType.STATE_CHANGED:
        old, new, _ = msg.parse_state_changed()
        if msg.src == player:
            if new == Gst.State.PLAYING:
                STATE['state'] = 'playing'
            elif new == Gst.State.PAUSED:
                STATE['state'] = 'paused'
            elif new in (Gst.State.READY, Gst.State.NULL):
                STATE['state'] = 'stopped'
    return True


bus.connect('message', _on_message)


def _query_pos():
    ok, pos = player.query_position(Gst.Format.TIME)
    return pos / Gst.SECOND if ok else None


def _query_dur():
    ok, dur = player.query_duration(Gst.Format.TIME)
    return dur / Gst.SECOND if ok else None


# ---------------------------------------------------------------------------
# 蓝牙断开 -> 自动暂停
#   戴耳机听歌时断开连接（拔耳机/关蓝牙/走远），如果没有这一步，声音会当场
#   从扬声器轰出来。系统自带的播放器是靠 media-hub 收音频策略事件做的，
#   我们绕开了那套，只能自己盯 PulseAudio 的 sink 变化。
# ---------------------------------------------------------------------------
BT_STATE = {'had': False, 'why': ''}


def _bt_sink_present():
    '''当前 PulseAudio 里是否有蓝牙 sink。pactl 不可用时按「没有」处理。'''
    try:
        out = subprocess.run(['pactl', 'list', 'short', 'sinks'],
                             capture_output=True, text=True, timeout=6).stdout
    except Exception as err:
        log('pactl sinks failed', err)
        return BT_STATE['had']
    return 'bluez' in out


def _pause_for(reason):
    try:
        player.set_state(Gst.State.PAUSED)
    except Exception:
        return
    with LOCK:
        STATE['state'] = 'paused'
        STATE['paused_by'] = reason
    log('auto pause ->', reason)


def _watch_audio_route():
    '''轮询 PulseAudio 的 sink 列表；蓝牙 sink 从「有」变「没有」时暂停播放。

    这里不用 `pactl subscribe`：管道下 stdout 是块缓冲，事件会攒着不出来，
    反而更慢更不可靠。播放中每 2 秒查一次（一次 pactl 进程，开销很小），
    空闲时降到 10 秒，断开后最多 2 秒就会停。
    '''
    BT_STATE['had'] = _bt_sink_present()
    log('bt sink at start:', BT_STATE['had'])
    while True:
        with LOCK:
            playing = STATE['state'] == 'playing'
        now = _bt_sink_present()
        with LOCK:
            was = BT_STATE['had']
            BT_STATE['had'] = now
        if now != was:
            log('bt sink ->', now)
        if was and not now and playing:
            _pause_for('bluetooth')
        time.sleep(2.0 if playing else 10.0)


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a):
        pass

    def _send(self, obj, code=200):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Headers', 'Content-Type')
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        self._send({})

    def do_GET(self):
        if self.path.startswith('/status'):
            pos = _query_pos()
            dur = _query_dur()
            with LOCK:
                if dur and dur > 0:
                    STATE['duration'] = dur
                if pos is not None:
                    STATE['position'] = pos
                snap = dict(STATE)
            snap['pid'] = os.getpid()
            snap['bt_sink'] = BT_STATE['had']
            self._send(snap)
        elif self.path.startswith('/ping'):
            self._send({'ok': True, 'pid': os.getpid()})
        else:
            self._send({'error': 'not found'}, 404)

    def do_POST(self):
        n = int(self.headers.get('Content-Length') or 0)
        try:
            data = json.loads(self.rfile.read(n) or b'{}')
        except ValueError:
            data = {}
        path = self.path.split('?')[0]

        if path == '/play':
            uri = data.get('uri') or ''
            seek = float(data.get('position') or 0)
            hdrs = data.get('headers') or {}
            token = str(data.get('token') or '')
            if not uri:
                self._send({'error': 'no uri'}, 400)
                return
            with LOCK:
                idx = -1
                for i, it in enumerate(QUEUE):
                    if token and it.get('token') == token:
                        idx = i
                        break
                if idx < 0:
                    for i, it in enumerate(QUEUE):
                        if it.get('uri') == uri:
                            idx = i
                            break
                STATE.update(state='playing', error='', position=0.0, duration=0.0,
                             uri=uri, token=token, index=idx,
                             paused_by='', error_streak=0)
            _start_playback(uri, seek, hdrs if isinstance(hdrs, dict) else {})
            log('play', uri, 'token', token, 'seek', seek)
            self._send({'ok': True, 'index': idx})

        elif path == '/queue':
            items = data.get('items') or []
            current = str(data.get('current') or '')
            clean = []
            for it in items:
                if not isinstance(it, dict):
                    continue
                uri = it.get('uri') or ''
                if not uri:
                    continue
                clean.append({
                    'token': str(it.get('token') or ''),
                    'uri': str(uri),
                    'headers': it.get('headers') if isinstance(it.get('headers'), dict) else {},
                })
            with LOCK:
                QUEUE[:] = clean
                idx = -1
                for i, it in enumerate(clean):
                    if current and it['token'] == current:
                        idx = i
                        break
                if idx < 0 and STATE.get('uri'):
                    # current 还没传上来（应用刚恢复）时按正在播的 uri 对齐
                    for i, it in enumerate(clean):
                        if it['uri'] == STATE['uri']:
                            idx = i
                            break
                STATE['queue_len'] = len(clean)
                if idx >= 0:
                    STATE['index'] = idx
                    if clean[idx]['token']:
                        STATE['token'] = clean[idx]['token']
                elif current:
                    STATE['index'] = -1
            self._send({'ok': True, 'index': idx, 'queue_len': len(clean)})

        elif path == '/pause':
            player.set_state(Gst.State.PAUSED)
            with LOCK:
                STATE['state'] = 'paused'
                STATE['paused_by'] = 'user'
            self._send({'ok': True})
        elif path == '/resume':
            player.set_state(Gst.State.PLAYING)
            with LOCK:
                STATE['state'] = 'playing'
                STATE['paused_by'] = ''
                STATE['error_streak'] = 0
            self._send({'ok': True})
        elif path == '/stop':
            player.set_state(Gst.State.NULL)
            with LOCK:
                STATE.update(state='stopped', position=0.0, uri='',
                             token='', index=-1)
                STATE['ended'] += 1
            self._send({'ok': True})
        elif path == '/seek':
            pos = float(data.get('position') or 0)
            player.seek_simple(Gst.Format.TIME,
                               Gst.SeekFlags.FLUSH | Gst.SeekFlags.KEY_UNIT,
                               int(pos * Gst.SECOND))
            with LOCK:
                STATE['position'] = pos
            self._send({'ok': True})
        elif path == '/volume':
            v = max(0.0, min(1.0, float(data.get('value') or 0)))
            player.set_property('volume', v)
            with LOCK:
                STATE['volume'] = v
            self._send({'ok': True})
        else:
            self._send({'error': 'not found'}, 404)


def main():
    server = ThreadingHTTPServer(('127.0.0.1', PORT), Handler)
    threading.Thread(target=GLib.MainLoop().run, daemon=True).start()
    threading.Thread(target=_watch_audio_route, daemon=True).start()
    log('listening on', PORT)
    server.serve_forever()


if __name__ == '__main__':
    main()
