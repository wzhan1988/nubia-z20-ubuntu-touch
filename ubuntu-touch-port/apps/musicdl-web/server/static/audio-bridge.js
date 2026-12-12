/* ------------------------------------------------------------------
   播放出口代理
   ------------------------------------------------------------------
   在 Ubuntu Touch 上，应用退到后台时整组进程会被 SIGSTOP，网页里的 <audio>
   必然断声。所以真机上把播放交给一个独立的守护进程（127.0.0.1:8810，
   systemd user service，不在应用 cgroup 里），这里用 <audio> 的同一套 API
   把它包起来，app.js / ut-player.js 都不用改调用方式。

   桌面浏览器（无 QtWebEngine）或守护进程没起来时，返回 null，
   调用方继续用原生的 <audio>，行为不变。
   ------------------------------------------------------------------ */
(function () {
  'use strict';
  if (window.__audioBridge) return;
  window.__audioBridge = true;

  var BASE = 'http://127.0.0.1:8810';
  var IN_QT = /QtWebEngine|QtWebKit/i.test(navigator.userAgent);
  var POLL_MS = 300;

  function call(path, body) {
    var opt = body
      ? { method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(body) }
      : { method: 'GET' };
    return fetch(BASE + path, opt).then(function (r) {
      return r.json().then(function (j) {
        if (!r.ok) throw new Error(j.error || ('HTTP ' + r.status));
        return j;
      });
    });
  }

  function RemotePlayer() {
    this._uri = '';
    this._token = '';
    this._pos = 0;
    this._dur = 0;
    this._state = 'stopped';
    this._vol = 0.75;
    this._meta = false;
    this._metaInfo = {};          // 展示信息（歌名/艺人/专辑/时长）：给守护进程上报 MPRIS 用
    this._ended = 0;
    this._listeners = {};
    this._timer = null;
    this._fails = 0;
    this._poll();
  }

  RemotePlayer.prototype.addEventListener = function (type, fn) {
    (this._listeners[type] = this._listeners[type] || []).push(fn);
  };
  RemotePlayer.prototype.removeEventListener = function (type, fn) {
    var arr = this._listeners[type];
    if (!arr) return;
    this._listeners[type] = arr.filter(function (f) { return f !== fn; });
  };
  RemotePlayer.prototype._emit = function (type, extra) {
    var arr = this._listeners[type];
    if (!arr) return;
    var self = this;
    arr.slice().forEach(function (fn) {
      var ev = { type: type, target: self };
      if (extra) for (var k in extra) ev[k] = extra[k];
      try { fn(ev); } catch (e) { /* 忽略 */ }
    });
  };

  Object.defineProperty(RemotePlayer.prototype, 'src', {
    get: function () { return this._uri; },
    set: function (v) {
      this._uri = v || '';
      this._meta = false;
      this._dur = 0;
      this._pos = 0;          // 换曲必须归零，否则新歌会从上一次的进度起播
      this._startAt = 0;
    }
  });
  Object.defineProperty(RemotePlayer.prototype, 'paused', {
    get: function () { return this._state !== 'playing'; }
  });
  Object.defineProperty(RemotePlayer.prototype, 'duration', {
    get: function () { return this._dur || NaN; }
  });
  Object.defineProperty(RemotePlayer.prototype, 'currentTime', {
    get: function () { return this._pos; },
    set: function (v) {
      var pos = Math.max(0, Number(v) || 0);
      this._pos = pos;
      call('/seek', { position: pos }).then(this._emit.bind(this, 'seeked'))
        .catch(function () {});
    }
  });
  Object.defineProperty(RemotePlayer.prototype, 'volume', {
    get: function () { return this._vol; },
    set: function (v) {
      this._vol = Math.min(1, Math.max(0, Number(v) || 0));
      call('/volume', { value: this._vol }).catch(function () {});
    }
  });

  RemotePlayer.prototype.play = function () {
    var self = this;
    if (!this._uri) return Promise.reject(new Error('没有音频地址'));

    // 暂停后继续：同一首已经在守护进程里挂着，必须走 /resume。
    // 以前一律 POST /play（position 默认 0），表现就是「暂停后点播放从头开始」。
    if (this._state === 'paused' && this._playedUri && this._uri === this._playedUri) {
      return call('/resume', {}).then(function () {
        self._state = 'playing';
        self._emit('play');
        return true;
      }).catch(function () {
        return self._restart();          // 守护进程那边已经不认这条流了
      });
    }
    return this._restart();
  };

  RemotePlayer.prototype._restart = function () {
    var self = this;
    var start = this._startAt || 0;
    this._startAt = 0;
    this._pos = start;
    return call('/play', { uri: this._uri, position: start,
                           headers: this._headers || {},
                           token: this._token || '',
                           meta: this._metaInfo || {} })
      .then(function () {
        self._playedUri = self._uri;
        self._state = 'playing';
        self._emit('play');
        return true;
      });
  };
  // 把整条播放列表同步给守护进程：应用被挂起时由它负责自动切下一首
  RemotePlayer.prototype.setQueue = function (items, current) {
    return call('/queue', { items: items || [], current: current || '' });
  };
  RemotePlayer.prototype.pause = function () {
    var was = this._state;
    this._state = 'paused';
    this._pausedBy = 'user';      // 手动暂停，别让界面误报「蓝牙已断开」
    // 必须显式 POST：call() 在 body 为空时会退化成 GET，守护进程只认 POST，
    // 结果就是「点了暂停还在放」。
    call('/pause', {}).catch(function () {});
    // 这里必须自己发事件：轮询只在 prev !== new 时才 emit，而 _state 刚刚
    // 已经被改成 paused，等守护进程回报 paused 时 prev 也是 paused，事件永远
    // 不触发 —— 表现就是「点了暂停，图标还是暂停键」。
    if (was === 'playing') this._emit('pause');
  };

  RemotePlayer.prototype._poll = function () {
    var self = this;
    if (this._timer) return;
    this._timer = setInterval(function () {
      call('/status').then(function (s) {
        self._fails = 0;
        var prev = self._state;
        var prevToken = self._token;
        self._pos = Number(s.position) || 0;
        self._dur = Number(s.duration) || 0;
        self._state = s.state || 'stopped';
        // 暂停原因（'bluetooth' = 蓝牙断开自动暂停）：界面据此给一句提示
        self._pausedBy = s.paused_by || '';
        if (typeof s.volume === 'number') self._vol = s.volume;
        if (s.uri) self._uri = s.uri;
        // 只在真正有播放态时认 token：守护进程已停止时残留的 token 不能覆盖
        // 应用冷启动时保存的续播曲目
        if (s.token && (self._state === 'playing' || self._state === 'paused')) {
          self._token = s.token;
          if (self._token !== prevToken) {
            self._emit('trackchange', { token: self._token,
                                        detail: { token: self._token } });
          }
        }

        if (self._dur > 0 && !self._meta) {
          self._meta = true;
          self._emit('loadedmetadata');
          self._emit('durationchange');
        }
        if (prev !== self._state) {
          if (self._state === 'playing') self._emit('play');
          else if (self._state === 'paused') self._emit('pause');
          else self._emit('pause');
        }
        if (s.ended && s.ended !== self._ended) {
          self._ended = s.ended;
          self._emit('ended');
        }
        // 守护进程报错（链接失效/解码失败）要暴露出去，否则前端只会看到「卡住不动」
        var errText = s.error || '';
        if (errText && errText !== self._lastError) {
          self._lastError = errText;
          self._emit('error', { message: errText });
        } else if (!errText) {
          self._lastError = '';
        }
        if (self._state === 'playing') self._emit('timeupdate');
      }).catch(function () {
        self._fails += 1;
        // 守护进程没起来时不要每 300ms 刷一次日志/请求
        if (self._fails > 8 && self._timer) {
          clearInterval(self._timer);
          self._timer = null;
          setTimeout(function () { self._poll.call(self); }, 5000);
        }
      });
    }, POLL_MS);
  };

  window.createPlayer = function () {
    return IN_QT ? new RemotePlayer() : null;
  };
})();
