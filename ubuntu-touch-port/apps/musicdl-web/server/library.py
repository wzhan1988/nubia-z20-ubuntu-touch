'''
Function:
    持久化「我的音乐库」：播放列表 / 下载历史 / 播放记录 / 播放状态。

    只存元数据（library.json），音频文件本身仍然躺在 MUSICDL_DOWNLOAD_DIR 下。
    封面和歌词分别落在 covers/<id>.img、lyrics/<id>.txt —— 一首歌的 LRC 常有
    2~5KB，混进 library.json 会让每次保存都变慢、也更容易写坏。

    所有写操作都是「加锁 → 改内存 → 原子写盘（tmp + os.replace）」，
    进程中途被杀也不会留下半个 JSON。
'''
import json
import os
import re
import threading
import time

DATA_DIR = os.environ.get('MUSICDL_DATA_DIR') or os.path.join(
    os.path.expanduser('~'), '.local', 'share', 'musicdl-web')
LIB_PATH = os.path.join(DATA_DIR, 'library.json')
COVER_DIR = os.path.join(DATA_DIR, 'covers')
LYRIC_DIR = os.path.join(DATA_DIR, 'lyrics')

MAX_HISTORY = 200        # 播放记录最多留这么多条
HISTORY_WINDOW = 180     # 同一首歌 3 分钟内重复触发，只更新时间不新增一条


def _size_text(n):
    try:
        n = float(n or 0)
    except (TypeError, ValueError):
        return ''
    if n <= 0:
        return ''
    if n >= 1048576:
        return '%.1fMB' % (n / 1048576)
    return '%.0fKB' % (n / 1024)


def song_key(title, artist):
    '''曲目去重键：每次搜索 token 都会变，只能按「歌名 + 艺人」判断是否同一首。'''
    def norm(v):
        return re.sub(r'\s+', ' ', str(v or '')).strip().lower()
    return norm(title) + '\x00' + norm(artist)


class Library:
    def __init__(self, path=LIB_PATH):
        self._lock = threading.RLock()
        self._path = path
        os.makedirs(DATA_DIR, exist_ok=True)
        os.makedirs(COVER_DIR, exist_ok=True)
        os.makedirs(LYRIC_DIR, exist_ok=True)
        self._data = self._load()

    # ------------------------------------------------------------------ 读写
    def _load(self):
        data = {'version': 1, 'playlist': [], 'downloads': [], 'history': [],
                'state': {'current': None, 'position': 0, 'volume': 0.75}}
        try:
            with open(self._path, encoding='utf-8') as fp:
                got = json.load(fp)
        except (OSError, ValueError):
            return data
        if not isinstance(got, dict):
            return data
        for k in ('playlist', 'downloads', 'history'):
            if isinstance(got.get(k), list):
                data[k] = [e for e in got[k] if isinstance(e, dict) and e.get('id')]
        state = got.get('state')
        if isinstance(state, dict):
            data['state'].update({k: state[k] for k in ('current', 'position', 'volume')
                                  if k in state})
        return data

    def _save_locked(self):
        tmp = self._path + '.tmp'
        try:
            with open(tmp, 'w', encoding='utf-8') as fp:
                json.dump(self._data, fp, ensure_ascii=False, indent=1)
            os.replace(tmp, self._path)
        except OSError:
            # 磁盘满/只读时不要连累正在播放的请求
            try:
                os.unlink(tmp)
            except OSError:
                pass

    # ------------------------------------------------------------------ 查询
    def get(self, track_id):
        '''播放列表优先，其次下载历史。返回内部条目（含 url / headers / path）。'''
        if not track_id:
            return None
        with self._lock:
            for bucket in ('playlist', 'downloads'):
                for e in self._data[bucket]:
                    if e.get('id') == track_id:
                        return e
        return None

    def local_path(self, track_id):
        '''这条曲目的本地文件（没有则 None）。

        不能只看 `get()` 返回的那一条：同一首歌常常「下载记录里有 path，
        播放列表里那条却没有」（先下载、之后从下载历史加入播放列表，或者列表
        条目早于下载完成）。只看一条的话会退回去播**已经过期的远端 URL**，
        表现就是「下载过的歌播不了」。所以这里按 id、再按「歌名+艺人」兜底。
        '''
        if not track_id:
            return None
        e = self.get(track_id)
        p = (e or {}).get('path')
        if p and os.path.exists(p):
            return p
        with self._lock:
            for d in self._data['downloads']:
                if d.get('id') != track_id:
                    continue
                dp = d.get('path')
                if dp and os.path.exists(dp):
                    return dp
        if e:
            hit = self.find_download(e.get('title'), e.get('artist'))
            if hit and hit.get('path') and os.path.exists(hit['path']):
                return hit['path']
        return None

    def has_local(self, track_id):
        return bool(self.local_path(track_id))

    def find_download(self, title, artist):
        '''按「歌名 + 艺人」找已经下载且文件仍在的曲目。'''
        key = song_key(title, artist)
        if not key.split('\x00')[0]:
            return None
        with self._lock:
            for e in self._data['downloads']:
                if song_key(e.get('title'), e.get('artist')) != key:
                    continue
                path = e.get('path')
                if path and os.path.exists(path):
                    return dict(e)
        return None

    # ------------------------------------------------------------------ 播放列表
    def add_playlist(self, entry):
        '''返回 True 表示新增，False 表示本来就存在（顺手补齐缺失字段）。'''
        eid = (entry or {}).get('id')
        if not eid:
            return False
        with self._lock:
            for e in self._data['playlist']:
                if e.get('id') == eid:
                    changed = False
                    for k, v in entry.items():
                        if v and not e.get(k):
                            e[k] = v
                            changed = True
                    if changed:
                        self._save_locked()
                    return False
            entry = dict(entry)
            entry.setdefault('added_at', int(time.time()))
            self._data['playlist'].append(entry)
            self._save_locked()
            return True

    def remove_playlist(self, track_id):
        with self._lock:
            before = len(self._data['playlist'])
            self._data['playlist'] = [e for e in self._data['playlist']
                                      if e.get('id') != track_id]
            if len(self._data['playlist']) != before:
                self._save_locked()
                return True
        return False

    def clear_playlist(self):
        with self._lock:
            self._data['playlist'] = []
            self._save_locked()

    def reorder_playlist(self, ids):
        with self._lock:
            by_id = {e['id']: e for e in self._data['playlist']}
            ordered = [by_id[i] for i in ids if i in by_id]
            ordered += [e for e in self._data['playlist'] if e['id'] not in set(ids)]
            self._data['playlist'] = ordered
            self._save_locked()

    def playlist_ids(self):
        with self._lock:
            return [e['id'] for e in self._data['playlist']]

    # ------------------------------------------------------------------ 下载历史
    def add_download(self, entry):
        eid = (entry or {}).get('id')
        if not eid:
            return
        with self._lock:
            entry = dict(entry)
            entry['downloaded_at'] = int(time.time())
            self._data['downloads'] = [e for e in self._data['downloads']
                                       if e.get('id') != eid]
            self._data['downloads'].insert(0, entry)
            self._save_locked()

    def remove_download(self, track_id):
        with self._lock:
            before = len(self._data['downloads'])
            self._data['downloads'] = [e for e in self._data['downloads']
                                       if e.get('id') != track_id]
            # 播放列表里这一项变成「在线可播」而不是直接消失
            for e in self._data['playlist']:
                if e.get('id') == track_id and e.get('path'):
                    e.pop('path', None)
                    e.pop('size', None)
            if len(self._data['downloads']) != before:
                self._save_locked()
                return True
        return False

    def attach_path(self, track_id, path, size=0):
        '''下载完成后把本地路径挂到播放列表/下载记录上，之后播的就是本地文件。'''
        with self._lock:
            for bucket in ('playlist', 'downloads'):
                for e in self._data[bucket]:
                    if e.get('id') == track_id:
                        e['path'] = path
                        if size:
                            e['size'] = size
            self._save_locked()

    # ------------------------------------------------------------------ 播放记录
    def record_history(self, track_id, title='', artist=''):
        if not track_id:
            return
        now = int(time.time())
        with self._lock:
            hist = self._data['history']
            if hist and hist[0].get('id') == track_id and \
                    now - int(hist[0].get('played_at') or 0) < HISTORY_WINDOW:
                hist[0]['played_at'] = now
                if title:
                    hist[0]['title'] = title
            else:
                hist.insert(0, {'id': track_id, 'title': title, 'artist': artist,
                                'played_at': now})
                del hist[MAX_HISTORY:]
            self._save_locked()

    def clear_history(self):
        with self._lock:
            self._data['history'] = []
            self._save_locked()

    # ------------------------------------------------------------------ 播放状态
    def set_state(self, **fields):
        allowed = ('current', 'position', 'volume')
        with self._lock:
            st = self._data['state']
            hit = False
            for k in allowed:
                if k in fields and fields[k] is not None:
                    st[k] = fields[k]
                    hit = True
            if hit:
                self._save_locked()

    def state(self):
        with self._lock:
            return dict(self._data['state'])

    # ------------------------------------------------------------------ 歌词 / 封面
    def save_lyric(self, track_id, text):
        if not track_id or not text:
            return
        try:
            with open(os.path.join(LYRIC_DIR, track_id + '.txt'), 'w',
                      encoding='utf-8') as fp:
                fp.write(text)
        except OSError:
            pass

    def read_lyric(self, track_id):
        try:
            with open(os.path.join(LYRIC_DIR, track_id + '.txt'),
                      encoding='utf-8') as fp:
                return fp.read()
        except OSError:
            return ''

    def cover_path(self, track_id):
        p = os.path.join(COVER_DIR, track_id + '.img')
        return p if os.path.exists(p) else None

    def save_cover(self, track_id, data):
        if not track_id or not data:
            return
        try:
            with open(os.path.join(COVER_DIR, track_id + '.img'), 'wb') as fp:
                fp.write(data)
        except OSError:
            pass

    def download_for(self, e):
        '''找这条曲目对应的下载记录（先按 id，再按歌名+艺人）。没有返回 None。'''
        e = e or {}
        eid = e.get('id')
        with self._lock:
            for d in self._data['downloads']:
                if eid and d.get('id') == eid:
                    return d
        if e.get('title'):
            return self.find_download(e.get('title'), e.get('artist'))
        return None

    # ------------------------------------------------------------------ 输出
    def public(self, e):
        '''转成前端统一使用的曲目结构（与搜索结果的 payload 同构）。'''
        e = e or {}
        eid = str(e.get('id') or '')
        # 用 local_path 而不是只看自己这条：同一首歌的另一个桶里可能才有文件
        path = self.local_path(eid) if eid else None
        dl = self.download_for(e)
        has_cover = bool(self.cover_path(eid)) or bool(e.get('cover_url'))
        has_lyric = bool(e.get('has_lyric')) or \
            bool(eid and os.path.exists(os.path.join(LYRIC_DIR, eid + '.txt')))
        size = e.get('size') or (dl or {}).get('size')
        return {
            'token': e.get('id'),
            'source': e.get('source') or '',
            'source_label': e.get('source') or '',
            'song_name': e.get('title') or '未知曲目',
            'singers': e.get('artist') or '未知艺人',
            'album': e.get('album') or '',
            'ext': e.get('ext') or '',
            'file_size': _size_text(size) or e.get('file_size') or '',
            'duration': e.get('duration') or '',
            'cover_url': has_cover,
            'has_lyric': has_lyric,
            'lossless': bool(e.get('lossless')),
            'local': bool(path),
            'path': path or '',
            'added_at': e.get('added_at') or e.get('downloaded_at') or 0,
            'size_bytes': int(size or 0),
        }

    def snapshot(self):
        with self._lock:
            playlist = [self.public(e) for e in self._data['playlist']]
            downloads = [self.public(e) for e in self._data['downloads']]
            known = set(self.playlist_ids()) | {e['id'] for e in self._data['downloads']}
            history = [dict(h, available=h.get('id') in known)
                       for h in self._data['history']]
            return {
                'playlist': playlist,
                'downloads': downloads,
                'history': history,
                'state': dict(self._data['state']),
            }
