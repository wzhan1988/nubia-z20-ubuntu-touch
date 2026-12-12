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
                                  uri, token, index, queue_len, meta}
      POST /play   {uri, position, headers, token, meta}
      POST /queue  {items:[{token,uri,headers,meta}], current}
      POST /pause | /resume | /stop
      POST /seek   {position}
      POST /volume {value}

    D-Bus 会话总线：org.mpris.MediaPlayer2.musicdl
      UT 的状态栏（ayatana-indicator-sound）、耳机线控、蓝牙 AVRCP 都从这里读
      当前曲目与播放状态，并从这里下发播放/暂停/上下曲。
      （锁屏 greeter 没有媒体控件，所以锁屏不显示，这是系统侧的现状。）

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
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import gi

gi.require_version('Gst', '1.0')
gi.require_version('Gio', '2.0')
from gi.repository import GLib, Gio, GObject, Gst  # noqa: E402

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
    'paused_by': '',         # 'bluetooth' / 'mpris' = 外部原因暂停
    'ended': 0,              # 自增计数：前端用它判断「这一次」播完了
    # 当前曲目的展示信息（歌名/艺人/专辑/时长秒），由前端随 /play /queue 传进来。
    # 守护进程自己不去查：查就要请求后端，而后端在应用挂起时是冻住的。
    'meta': {},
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


def _clean_meta(raw):
    '''把前端传来的展示信息收敛成固定字段；值都是字符串（时长例外，用秒）。'''
    if not isinstance(raw, dict):
        return {}
    out = {}
    for k in ('title', 'artist', 'album'):
        v = raw.get(k)
        if isinstance(v, str) and v.strip():
            out[k] = v.strip()
    try:
        dur = float(raw.get('duration') or 0)
    except (TypeError, ValueError):
        dur = 0.0
    if dur > 0:
        out['duration'] = dur
    return out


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
                     uri=nxt.get('uri') or '',
                     meta=dict(nxt.get('meta') or {}))
    _start_playback(nxt.get('uri') or '', 0.0, nxt.get('headers') or {})
    _ensure_art(nxt.get('token') or '')
    log('auto next ->', reason or '', nxt.get('token') or nxt.get('uri'))
    return True


def _goto_prev():
    '''上一首：给系统状态栏 / 耳机线控的「上一首」用（播放列表首尾循环）。'''
    with LOCK:
        if not QUEUE:
            return False
        idx = STATE.get('index', -1)
        nidx = (len(QUEUE) - 1) if idx < 0 else (idx - 1) % len(QUEUE)
        prv = dict(QUEUE[nidx])
        prv['index'] = nidx
        STATE.update(state='playing', position=0.0, duration=0.0, error='',
                     paused_by='', index=nidx, token=prv.get('token') or '',
                     uri=prv.get('uri') or '',
                     meta=dict(prv.get('meta') or {}))
    _start_playback(prv.get('uri') or '', 0.0, prv.get('headers') or {})
    _ensure_art(prv.get('token') or '')
    log('prev ->', prv.get('token') or prv.get('uri'))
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


# ---------------------------------------------------------------------------
# MPRIS：让系统状态栏 / 耳机线控 / 蓝牙 AVRCP 认得这个播放器
#   UT 顶部的声音指示器（ayatana-indicator-sound）读会话总线上的
#   org.mpris.MediaPlayer2.*：没有注册时系统完全不知道有播放器，面板里只有一条
#   音量滑杆；注册后会出现封面、歌名、上一首/播放-暂停/下一首。
#   耳机线控与蓝牙 AVRCP 的按键也是先落到 MPRIS，再由播放器执行。
#   锁屏 greeter 没有媒体控件（/usr/share/lomiri/Greeter 里没有任何 MPRIS 引用），
#   所以锁屏不显示 —— 那是系统侧的现状，与注册与否无关。
#
#   所有失败都只记日志：MPRIS 是锦上添花，不能因为它把放音搞挂。
# ---------------------------------------------------------------------------
MPRIS_PATH = '/org/mpris/MediaPlayer2'
MPRIS_NAME = 'org.mpris.MediaPlayer2.musicdl'
TRACK_ROOT = '/com/example/musicdl/track/'
ART_DIR = os.path.join(CACHE, 'mpris-art')
MPRIS = {'conn': None, 'art': '', 'art_for': ''}

MPRIS_XML = '''
<node>
  <interface name="org.mpris.MediaPlayer2">
    <method name="Raise"/>
    <method name="Quit"/>
    <property name="CanQuit" type="b" access="read"/>
    <property name="CanRaise" type="b" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
    <property name="Identity" type="s" access="read"/>
    <property name="DesktopEntry" type="s" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/>
    <property name="SupportedMimeTypes" type="as" access="read"/>
  </interface>
  <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Next"/>
    <method name="Previous"/>
    <method name="Pause"/>
    <method name="PlayPause"/>
    <method name="Stop"/>
    <method name="Play"/>
    <method name="Seek">
      <arg direction="in" name="Offset" type="x"/>
    </method>
    <method name="SetPosition">
      <arg direction="in" name="TrackId" type="o"/>
      <arg direction="in" name="Position" type="x"/>
    </method>
    <method name="OpenUri">
      <arg direction="in" name="Uri" type="s"/>
    </method>
    <signal name="Seeked">
      <arg name="Position" type="x"/>
    </signal>
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="LoopStatus" type="s" access="readwrite"/>
    <property name="Rate" type="d" access="readwrite"/>
    <property name="Shuffle" type="b" access="readwrite"/>
    <property name="Metadata" type="a{sv}" access="read"/>
    <property name="Volume" type="d" access="readwrite"/>
    <property name="Position" type="x" access="read"/>
    <property name="MinimumRate" type="d" access="read"/>
    <property name="MaximumRate" type="d" access="read"/>
    <property name="CanGoNext" type="b" access="read"/>
    <property name="CanGoPrevious" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/>
    <property name="CanPause" type="b" access="read"/>
    <property name="CanSeek" type="b" access="read"/>
    <property name="CanControl" type="b" access="read"/>
  </interface>
  <interface name="org.freedesktop.DBus.Properties">
    <method name="Get">
      <arg direction="in" name="interface_name" type="s"/>
      <arg direction="in" name="property_name" type="s"/>
      <arg direction="out" name="value" type="v"/>
    </method>
    <method name="GetAll">
      <arg direction="in" name="interface_name" type="s"/>
      <arg direction="out" name="properties" type="a{sv}"/>
    </method>
    <method name="Set">
      <arg direction="in" name="interface_name" type="s"/>
      <arg direction="in" name="property_name" type="s"/>
      <arg direction="in" name="value" type="v"/>
    </method>
  </interface>
</node>
'''


def _track_path(key):
    safe = ''.join(c for c in str(key or '') if c.isalnum()) or '0'
    return TRACK_ROOT + safe


def _ensure_art(token):
    '''把封面缓存成文件，供 MPRIS 的 mpris:artUrl 用。

    系统只认本地路径/file://；已有缓存直接复用。取封面要走应用的后端，
    所以只能在应用活着（前台）时成功 —— 后台自动切歌时取不到就退化成无封面，
    不影响播放。
    '''
    token = str(token or '')
    if not token:
        return
    path = os.path.join(ART_DIR, token + '.img')
    if os.path.exists(path) and os.path.getsize(path) > 0:
        with LOCK:
            MPRIS['art'] = path
            MPRIS['art_for'] = token
        return

    def _run():
        try:
            os.makedirs(ART_DIR, exist_ok=True)
            base = os.environ.get('MUSICDL_BACKEND', 'http://127.0.0.1:8808')
            with urllib.request.urlopen(base + '/api/cover/' + token, timeout=10) as resp:
                data = resp.read()
            if len(data) < 128:
                raise ValueError('cover too small: %d' % len(data))
            tmp = path + '.part'
            with open(tmp, 'wb') as fp:
                fp.write(data)
            os.replace(tmp, path)
            with LOCK:
                if STATE.get('token') == token:
                    MPRIS['art'] = path
                    MPRIS['art_for'] = token
            log('art ->', token, len(data))
        except Exception as err:
            log('art failed', token, err)

    threading.Thread(target=_run, daemon=True).start()


def _status_text():
    with LOCK:
        st = STATE.get('state')
    return {'playing': 'Playing', 'paused': 'Paused'}.get(st, 'Stopped')


def _metadata():
    with LOCK:
        meta = dict(STATE.get('meta') or {})
        token = STATE.get('token') or ''
        uri = STATE.get('uri') or ''
        dur = float(STATE.get('duration') or 0) or float(meta.get('duration') or 0)
        art = MPRIS.get('art') or ''
        art_for = MPRIS.get('art_for') or ''
    md = {
        'mpris:trackid': GLib.Variant('o', _track_path(token or uri)),
        'mpris:length': GLib.Variant('x', int(max(0.0, dur) * 1000000)),
        'xesam:title': GLib.Variant('s', meta.get('title') or '未知曲目'),
    }
    if meta.get('artist'):
        md['xesam:artist'] = GLib.Variant('as', [meta['artist']])
    if meta.get('album'):
        md['xesam:album'] = GLib.Variant('s', meta['album'])
    if art and art_for and art_for == token and os.path.exists(art):
        md['mpris:artUrl'] = GLib.Variant('s', 'file://' + art)
    return md


def _player_props():
    with LOCK:
        st = STATE.get('state')
        vol = float(STATE.get('volume') or 0.0)
        uri = STATE.get('uri') or ''
        dur = float(STATE.get('duration') or 0)
        n = len(QUEUE)
    return {
        'PlaybackStatus': GLib.Variant('s',
                                      {'playing': 'Playing', 'paused': 'Paused'}.get(st, 'Stopped')),
        'LoopStatus': GLib.Variant('s', 'Playlist'),
        'Rate': GLib.Variant('d', 1.0),
        'Shuffle': GLib.Variant('b', False),
        'Metadata': GLib.Variant('a{sv}', _metadata()),
        'Volume': GLib.Variant('d', min(1.0, max(0.0, vol))),
        'MinimumRate': GLib.Variant('d', 1.0),
        'MaximumRate': GLib.Variant('d', 1.0),
        'CanGoNext': GLib.Variant('b', n > 1),
        'CanGoPrevious': GLib.Variant('b', n > 1),
        'CanPlay': GLib.Variant('b', bool(uri)),
        'CanPause': GLib.Variant('b', bool(uri)),
        'CanSeek': GLib.Variant('b', dur > 0),
        'CanControl': GLib.Variant('b', True),
    }


def _root_props():
    return {
        'CanQuit': GLib.Variant('b', False),
        'CanRaise': GLib.Variant('b', False),
        'HasTrackList': GLib.Variant('b', False),
        'Identity': GLib.Variant('s', '声轨'),
        'DesktopEntry': GLib.Variant('s', 'com.example.musicdl_musicdl'),
        'SupportedUriSchemes': GLib.Variant('as', ['file', 'http', 'https']),
        'SupportedMimeTypes': GLib.Variant('as',
                                           ['audio/mpeg', 'audio/flac', 'audio/mp4',
                                            'audio/x-wav', 'audio/ogg']),
    }


def _props_for(iface):
    if iface == 'org.mpris.MediaPlayer2.Player':
        return _player_props()
    if iface == 'org.mpris.MediaPlayer2':
        return _root_props()
    return {}


def _position_us():
    pos = _query_pos()
    if pos is None:
        with LOCK:
            pos = float(STATE.get('position') or 0.0)
    return int(max(0.0, pos) * 1000000)


def _emit_seeked(pos_sec):
    conn = MPRIS.get('conn')
    if not conn:
        return
    try:
        conn.emit_signal(None, MPRIS_PATH, 'org.mpris.MediaPlayer2.Player',
                         'Seeked', GLib.Variant('(x)', (int(pos_sec * 1000000),)))
    except Exception as err:
        log('mpris seeked failed', err)


def _mpris_play():
    '''系统侧点「播放」：暂停中就在原处继续，停着就从头起当前曲目。'''
    with LOCK:
        st = STATE.get('state')
        uri = STATE.get('uri') or ''
        headers = dict(HEADERS)
    if not uri:
        return
    if st == 'paused':
        player.set_state(Gst.State.PLAYING)
        with LOCK:
            STATE['state'] = 'playing'
            STATE['paused_by'] = ''
        log('mpris resume')
    elif st == 'stopped':
        _start_playback(uri, 0.0, headers)
        with LOCK:
            STATE.update(state='playing', position=0.0, paused_by='')
        log('mpris play from start')


def _mpris_stop():
    player.set_state(Gst.State.NULL)
    with LOCK:
        STATE.update(state='stopped', position=0.0, paused_by='')
        STATE['ended'] += 1
    log('mpris stop')


def _seek_to(pos_sec):
    pos_sec = max(0.0, float(pos_sec))
    player.seek_simple(Gst.Format.TIME,
                       Gst.SeekFlags.FLUSH | Gst.SeekFlags.KEY_UNIT,
                       int(pos_sec * Gst.SECOND))
    with LOCK:
        STATE['position'] = pos_sec
    _emit_seeked(pos_sec)


def _set_volume(value):
    v = min(1.0, max(0.0, float(value)))
    player.set_property('volume', v)
    with LOCK:
        STATE['volume'] = v


def _on_mpris_call(_conn, _sender, _path, iface, method, params, inv):
    try:
        if iface == 'org.freedesktop.DBus.Properties':
            if method == 'Get':
                want_iface, name = params.unpack()
                props = _props_for(want_iface)
                if name == 'Position' and want_iface == 'org.mpris.MediaPlayer2.Player':
                    val = GLib.Variant('x', _position_us())
                elif name in props:
                    val = props[name]
                else:
                    inv.return_value(None)
                    return
                inv.return_value(GLib.Variant('(v)', (val,)))
            elif method == 'GetAll':
                (want_iface,) = params.unpack()
                out = dict(_props_for(want_iface))
                if want_iface == 'org.mpris.MediaPlayer2.Player':
                    out['Position'] = GLib.Variant('x', _position_us())
                inv.return_value(GLib.Variant('(a{sv})', (out,)))
            elif method == 'Set':
                want_iface, name, value = params.unpack()
                if want_iface == 'org.mpris.MediaPlayer2.Player' and name == 'Volume':
                    _set_volume(value)
                inv.return_value(None)
            else:
                inv.return_value(None)
            return

        if iface == 'org.mpris.MediaPlayer2':
            # Quit/Raise 不真做：Quit 只停播放，进程留着（systemd 会拉起，杀它没意义）
            if method == 'Quit':
                _mpris_stop()
            inv.return_value(None)
            return

        if iface == 'org.mpris.MediaPlayer2.Player':
            if method == 'Play':
                _mpris_play()
            elif method == 'Pause':
                if _status_text() == 'Playing':
                    _pause_for('mpris')
            elif method == 'PlayPause':
                if _status_text() == 'Playing':
                    _pause_for('mpris')
                else:
                    _mpris_play()
            elif method == 'Stop':
                _mpris_stop()
            elif method == 'Next':
                _goto_next('mpris')
            elif method == 'Previous':
                _goto_prev()
            elif method == 'Seek':
                (offset_us,) = params.unpack()
                cur = _position_us() / 1000000.0
                _seek_to(cur + offset_us / 1000000.0)
            elif method == 'SetPosition':
                _track_id, pos_us = params.unpack()
                _seek_to(pos_us / 1000000.0)
            elif method == 'OpenUri':
                (uri,) = params.unpack()
                if uri:
                    with LOCK:
                        STATE.update(state='playing', position=0.0, paused_by='',
                                     uri=uri, token='', index=-1, meta={})
                    _start_playback(uri, 0.0, {})
            inv.return_value(None)
            return

        inv.return_value(None)
    except Exception as err:
        log('mpris call failed', iface, method, err)
        try:
            inv.return_value(None)
        except Exception:
            pass


def _mpris_watch():
    '''状态变化 -> PropertiesChanged。

    轮询而不是在每个改动点手写 emit：守护进程的状态有六七处入口（HTTP、EOS、
    蓝牙暂停、系统按键……），漏一处就会出现「状态栏显示还在放，实际已停」。
    '''
    last = {}
    while True:
        time.sleep(0.5)
        conn = MPRIS.get('conn')
        if not conn:
            continue
        try:
            cur = _player_props()
            changed = {k: v for k, v in cur.items() if last.get(k) != v}
            if changed:
                last.update(changed)
                conn.emit_signal(
                    None, MPRIS_PATH, 'org.freedesktop.DBus.Properties',
                    'PropertiesChanged',
                    GLib.Variant('(sa{sv}as)',
                                 ('org.mpris.MediaPlayer2.Player', changed, [])))
        except Exception as err:
            log('mpris emit failed', err)


def _mpris_init():
    '''在 GLib 主循环所在线程里调用（总线对象要靠这个循环派发）。'''
    try:
        conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    except Exception as err:
        log('mpris: no session bus', err)
        return
    try:
        node = Gio.DBusNodeInfo.new_for_xml(MPRIS_XML)
        for iface in node.interfaces:
            conn.register_object(MPRIS_PATH, iface, _on_mpris_call, None, None)
        Gio.bus_own_name_on_connection(conn, MPRIS_NAME,
                                       Gio.BusNameOwnerFlags.NONE, None, None)
        MPRIS['conn'] = conn
        log('mpris registered', MPRIS_NAME)
        threading.Thread(target=_mpris_watch, daemon=True).start()
    except Exception as err:
        log('mpris init failed', err)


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
            meta = _clean_meta(data.get('meta'))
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
                if idx >= 0 and meta:
                    QUEUE[idx]['meta'] = dict(meta)      # 写回队列，切走再回来还认
                STATE.update(state='playing', error='', position=0.0, duration=0.0,
                             uri=uri, token=token, index=idx,
                             paused_by='', error_streak=0, meta=meta)
            _start_playback(uri, seek, hdrs if isinstance(hdrs, dict) else {})
            _ensure_art(token)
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
                    'meta': _clean_meta(it.get('meta')),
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
                    if clean[idx].get('meta'):
                        STATE['meta'] = dict(clean[idx]['meta'])
                elif current:
                    STATE['index'] = -1
                cur_token = STATE.get('token') or ''
            _ensure_art(cur_token)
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
                             token='', index=-1, meta={})
                STATE['ended'] += 1
            self._send({'ok': True})
        elif path == '/seek':
            _seek_to(float(data.get('position') or 0))
            self._send({'ok': True})
        elif path == '/volume':
            _set_volume(float(data.get('value') or 0))
            self._send({'ok': True})
        else:
            self._send({'error': 'not found'}, 404)


def main():
    server = ThreadingHTTPServer(('127.0.0.1', PORT), Handler)

    def _glib():
        # MPRIS 的对象注册与调用派发都要落在这个循环所用的主上下文里，
        # 所以放在循环线程内部、run 之前做，而不是在别的线程里注册。
        GLib.MainContext.default().push_thread_default()
        _mpris_init()
        GLib.MainLoop().run()

    threading.Thread(target=_glib, daemon=True).start()
    threading.Thread(target=_watch_audio_route, daemon=True).start()
    log('listening on', PORT)
    server.serve_forever()


if __name__ == '__main__':
    main()
