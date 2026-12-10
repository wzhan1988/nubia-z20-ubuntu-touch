/* ------------------------------------------------------------------
   全屏「歌词模式」的交互部分
   依赖 app.js 的全局：audio / play() / 以及 #npTitle、#npArtist、#lyricsPanel
   所有访问都做容错：任一元素缺失都不影响搜索与列表。
   ------------------------------------------------------------------ */
(function () {
  'use strict';
  if (window.__utLyrics) return;
  window.__utLyrics = true;

  var ICON_PLAY = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5v14l11-7z"/></svg>';
  var ICON_PAUSE = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M7 5h4v14H7zM13 5h4v14h-4z"/></svg>';

  // 真机上 app.js 已把播放出口换成守护进程代理；这里每次现取，
  // 避免拿到已经被替换掉的旧 <audio>。
  function A() { return window.__audio || document.getElementById('audio'); }

  var panel = document.getElementById('lyricsPanel');
  var head = panel && panel.querySelector('.lyrics-head');
  var scroll = document.getElementById('lyricsScroll');
  if (!panel || !head || !scroll) return;

  /* ---------------- 头部：标题 + 曲名 ---------------- */
  var label = head.querySelector('span');
  if (label && !label.classList.contains('utly-head-main')) {
    label.className = 'utly-head-main';
    label.innerHTML = '<b>歌词</b><em id="utlySong">未在播放</em>';
  }
  var songEl = document.getElementById('utlySong');

  function syncSong() {
    if (!songEl) return;
    var t = document.getElementById('npTitle');
    var a = document.getElementById('npArtist');
    var name = t ? (t.textContent || '').trim() : '';
    var artist = a ? (a.textContent || '').trim() : '';
    if (!name || name === '未在播放') {
      songEl.textContent = '未在播放';
      return;
    }
    songEl.textContent = artist && artist.indexOf('选择') !== 0 ? name + ' · ' + artist : name;
  }
  syncSong();
  ['npTitle', 'npArtist'].forEach(function (id) {
    var el = document.getElementById(id);
    if (el && window.MutationObserver) {
      new MutationObserver(syncSong).observe(el, {
        childList: true, characterData: true, subtree: true
      });
    }
  });

  /* ---------------- 底部控制条 ---------------- */
  var bar = document.createElement('div');
  bar.className = 'utly-bar';
  bar.innerHTML =
    '<span class="utly-time cur">0:00</span>' +
    '<div class="utly-seek"><i></i><b></b></div>' +
    '<span class="utly-time dur">0:00</span>' +
    '<button class="utly-play" aria-label="播放/暂停">' + ICON_PLAY + '</button>';
  panel.appendChild(bar);

  var elCur = bar.querySelector('.cur');
  var elDur = bar.querySelector('.dur');
  var elSeek = bar.querySelector('.utly-seek');
  var elFill = bar.querySelector('.utly-seek i');
  var elKnob = bar.querySelector('.utly-seek b');
  var elPlay = bar.querySelector('.utly-play');

  function fmt(s) {
    if (!isFinite(s) || s < 0) s = 0;
    var m = Math.floor(s / 60);
    var r = Math.floor(s % 60);
    return m + ':' + (r < 10 ? '0' : '') + r;
  }

  function syncTime() {
    var a = A();
    if (!a) return;
    var d = a.duration || 0;
    var c = a.currentTime || 0;
    elCur.textContent = fmt(c);
    elDur.textContent = d ? fmt(d) : '0:00';
    var p = d ? Math.min(1, c / d) * 100 : 0;
    elFill.style.width = p + '%';
    elKnob.style.left = p + '%';
  }

  function syncPlaying(playing) {
    elPlay.innerHTML = playing ? ICON_PAUSE : ICON_PLAY;
  }

  if (A()) {
    ['timeupdate', 'loadedmetadata', 'durationchange', 'seeked'].forEach(function (ev) {
      A().addEventListener(ev, function () {
        if (panel.classList.contains('open')) syncTime();
      });
    });
    A().addEventListener('play', function () { syncPlaying(true); });
    A().addEventListener('pause', function () { syncPlaying(false); });
  }

  elPlay.onclick = function () {
    var a = A();
    if (!a) return;
    if (!a.src) {
      // 尚未选曲：借用 app.js 的队列播放第一首
      if (typeof queue !== 'undefined' && queue.length && typeof play === 'function') play(queue[0]);
      return;
    }
    if (a.paused) a.play(); else a.pause();
  };

  /* 点击 / 拖动进度 */
  (function () {
    var dragging = false;
    function seekTo(clientX) {
      var a = A();
      if (!a || !a.duration) return;
      var rect = elSeek.getBoundingClientRect();
      var ratio = Math.min(1, Math.max(0, (clientX - rect.left) / rect.width));
      a.currentTime = ratio * a.duration;
      syncTime();
    }
    elSeek.addEventListener('pointerdown', function (e) {
      dragging = true;
      try { elSeek.setPointerCapture(e.pointerId); } catch (err) { /* 忽略 */ }
      seekTo(e.clientX);
    });
    elSeek.addEventListener('pointermove', function (e) {
      if (dragging) seekTo(e.clientX);
    });
    elSeek.addEventListener('pointerup', function () { dragging = false; });
    elSeek.addEventListener('pointercancel', function () { dragging = false; });
  })();

  /* 让首行/末行也能滚到视线中心：把上下留白设成半个可视高度 */
  function fitPadding() {
    var h = scroll.clientHeight;
    if (!h) return;
    var pad = Math.round(h / 2 - 28);
    scroll.style.paddingTop = pad + 'px';
    scroll.style.paddingBottom = pad + 'px';
  }
  fitPadding();
  window.addEventListener('resize', function () {
    fitPadding();
    if (panel.classList.contains('open')) {
      var act = scroll.querySelector('.lr.active');
      if (act) centerOn(act, false);
    }
  });

  /* 把某一行滚到视线中心（和 app.js syncLyric 的算法一致） */
  function centerOn(el, smooth) {
    if (!el || !scroll) return;
    var top = el.offsetTop - scroll.clientHeight / 2 + el.clientHeight / 2;
    scroll.scrollTo({ top: Math.max(0, top), behavior: smooth ? 'smooth' : 'auto' });
  }

  /* ---------------- 打开/关闭时接管刷新 ---------------- */
  var raf = null;
  function tick() {
    syncTime();
    raf = requestAnimationFrame(tick);
  }

  // app.js 里 #lyricsToggle 只切 open 类，这里用属性变化监听（间隔短，成本可忽略）
  var lastOpen = panel.classList.contains('open');
  setInterval(function () {
    var open = panel.classList.contains('open');
    if (open === lastOpen) return;
    lastOpen = open;
    if (open) {
      syncSong();
      syncTime();
      syncPlaying(!!(A() && !A().paused));
      // app.js 的 syncLyric 只在 timeupdate 里跑，暂停/刚打开时不会更新高亮，
      // 这里主动同步一次（syncLyric 是 app.js 的顶层函数，挂在 window 上）
      try {
        if (typeof syncLyric === 'function' && A()) syncLyric(A().currentTime || 0);
      } catch (e) { /* 忽略 */ }
      // 面板刚打开时 app.js 不会重算滚动位置，这里补一次，让当前行居中
      fitPadding();
      var act = scroll.querySelector('.lr.active');
      if (act) requestAnimationFrame(function () { centerOn(act, false); });
      if (!raf) raf = requestAnimationFrame(tick);
    } else {
      if (raf) { cancelAnimationFrame(raf); raf = null; }
    }
  }, 250);
})();
