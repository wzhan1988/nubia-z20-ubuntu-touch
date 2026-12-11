/* ------------------------------------------------------------------
   正在播放全屏视图（版式参考 FLUX 播放器）
   依赖 app.js 暴露的全局：audio / tracks / queue / currentToken / play() / analyser
   全部访问都做了容错，任何一项缺失都不会影响列表与搜索。
   ------------------------------------------------------------------ */
(function () {
  'use strict';
  if (window.__utPlayer) return;
  window.__utPlayer = true;

  var ICON_PREV = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M7 5h2v14H7zM19 5l-9 7 9 7z"/></svg>';
  var ICON_NEXT = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M15 5h2v14h-2zM5 5l9 7-9 7z"/></svg>';
  var ICON_PLAY = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5v14l11-7z"/></svg>';
  var ICON_PAUSE = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M7 5h4v14H7zM13 5h4v14h-4z"/></svg>';
  var ICON_DOWN = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M6 9l6 6 6-6"/></svg>';

  var np = document.createElement('section');
  np.id = 'ut-np';
  np.innerHTML =
    '<div class="utnp-glow"><i></i><i></i></div>' +
    '<header class="utnp-top">' +
      '<button class="utnp-close" aria-label="收起">' + ICON_DOWN + '</button>' +
      '<span class="utnp-eyebrow">正在播放</span>' +
      '<span class="utnp-spacer"></span>' +
    '</header>' +
    '<div class="utnp-art"><div class="utnp-vinyl"><div class="utnp-label">♪</div></div></div>' +
    '<div class="utnp-meta"><h1>未在播放</h1><p>选择一首歌开始</p></div>' +
    '<div class="utnp-lyrics" id="lyricsScroll"><div class="empty">暂无歌词</div></div>' +
    '<div class="utnp-seek">' +
      '<div class="utnp-track"><i></i></div>' +
      '<div class="utnp-times"><span class="utnp-cur">0:00</span><span class="utnp-dur">0:00</span></div>' +
    '</div>' +
    '<div class="utnp-controls">' +
      '<button class="utnp-btn utnp-prev" aria-label="上一首">' + ICON_PREV + '</button>' +
      '<button class="utnp-btn utnp-play" aria-label="播放/暂停">' + ICON_PLAY + '</button>' +
      '<button class="utnp-btn utnp-next" aria-label="下一首">' + ICON_NEXT + '</button>' +
    '</div>';
  document.body.appendChild(np);

  var $n = function (sel) { return np.querySelector(sel); };
  var elTitle = $n('.utnp-meta h1');
  var elArtist = $n('.utnp-meta p');
  var elLabel = $n('.utnp-label');
  var elFill = $n('.utnp-track i');
  var elKnob = $n('.utnp-track');
  var elCur = $n('.utnp-cur');
  var elDur = $n('.utnp-dur');
  var elPlay = $n('.utnp-play');

  // 真机上 app.js 会把播放出口换成守护进程代理，优先用它
  var audioEl = window.__audio || document.getElementById('audio');
  var labelToken = null;

  function fmt(s) {
    if (!isFinite(s) || s <= 0) return '0:00';
    s = Math.floor(s);
    return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
  }

  function currentTrack() {
    try {
      if (typeof tracks !== 'undefined' && tracks && currentToken) return tracks.get(currentToken);
    } catch (e) { /* 忽略 */ }
    return null;
  }

  function syncMeta() {
    var t = currentTrack();
    if (!t) return;
    elTitle.textContent = t.song_name || '未知曲目';
    elArtist.textContent = t.singers || '';
    if (labelToken !== currentToken) {
      labelToken = currentToken;
      elLabel.innerHTML = '♪';
      var img = new Image();
      img.onload = function () {
        if (labelToken !== currentToken) return;
        elLabel.innerHTML = '';
        elLabel.appendChild(img);
      };
      img.src = '/api/cover/' + currentToken;
    }
  }

  function syncPlaying(state) {
    np.classList.toggle('playing', !!state);
    elPlay.innerHTML = state ? ICON_PAUSE : ICON_PLAY;
  }

  function syncTime() {
    if (!audioEl) return;
    var d = audioEl.duration || 0;
    var c = audioEl.currentTime || 0;
    var p = d ? (c / d) * 100 : 0;
    elFill.style.width = p + '%';
    elKnob.style.setProperty('--p', p + '%');
    elCur.textContent = fmt(c);
    elDur.textContent = fmt(d);
  }

  /* ---------- 歌词 ---------- */
  // 容器在播放页内部（#lyricsScroll），歌词内容由 app.js 的 loadLyrics/syncLyric 维护
  function centerActiveLyric(smooth) {
    var scroll = document.getElementById('lyricsScroll');
    if (!scroll) return;
    var act = scroll.querySelector('.lr.active');
    if (!act) return;
    var top = act.offsetTop - scroll.clientHeight / 2 + act.clientHeight / 2;
    scroll.scrollTo({ top: Math.max(0, top), behavior: smooth ? 'smooth' : 'auto' });
  }

  /* ---------- 交互 ---------- */
  function open() {
    syncMeta();
    syncTime();
    np.classList.add('open');
    // 暂停时不会走 timeupdate，展开时主动同步并居中当前歌词行
    try {
      if (typeof syncLyric === 'function' && audioEl) syncLyric(audioEl.currentTime || 0);
    } catch (e) { /* 忽略 */ }
    requestAnimationFrame(function () { centerActiveLyric(false); });
  }
  function close() {
    np.classList.remove('open');
  }

  $n('.utnp-close').onclick = close;
  elPlay.onclick = function () {
    if (!currentToken) {
      if (typeof queue !== 'undefined' && queue.length && typeof play === 'function') play(queue[0]);
      return;
    }
    if (!audioEl) return;
    if (audioEl.paused) audioEl.play(); else audioEl.pause();
  };
  function step(dir) {
    try {
      var i = queue.indexOf(currentToken);
      var next = queue[i + dir];
      if (next && typeof play === 'function') play(next);
    } catch (e) { /* 忽略 */ }
  }
  $n('.utnp-prev').onclick = function () { step(-1); };
  $n('.utnp-next').onclick = function () { step(1); };

  /* 拖动进度 */
  (function () {
    var track = elKnob;
    var dragging = false;
    function seekTo(clientX) {
      var rect = track.getBoundingClientRect();
      var ratio = Math.min(1, Math.max(0, (clientX - rect.left) / rect.width));
      if (audioEl && audioEl.duration) audioEl.currentTime = ratio * audioEl.duration;
      elFill.style.width = (ratio * 100) + '%';
    }
    function down(e) {
      dragging = true;
      seekTo(e.touches ? e.touches[0].clientX : e.clientX);
      e.preventDefault();
    }
    track.addEventListener('mousedown', down);
    track.addEventListener('touchstart', down, { passive: false });
    window.addEventListener('mousemove', function (e) { if (dragging) seekTo(e.clientX); });
    window.addEventListener('touchmove', function (e) {
      if (dragging) seekTo(e.touches[0].clientX);
    }, { passive: true });
    window.addEventListener('mouseup', function () { dragging = false; });
    window.addEventListener('touchend', function () { dragging = false; });
  })();

  /* 下滑收起（歌词区自身要滚动，不参与收起手势） */
  (function () {
    var startY = null;
    np.addEventListener('touchstart', function (e) {
      if (e.target.closest('.utnp-lyrics')) { startY = null; return; }
      startY = e.touches[0].clientY;
    }, { passive: true });
    np.addEventListener('touchmove', function (e) {
      if (startY === null) return;
      var dy = e.touches[0].clientY - startY;
      if (dy > 0) np.style.transform = 'translateY(' + dy + 'px)';
    }, { passive: true });
    np.addEventListener('touchend', function (e) {
      if (startY === null) return;
      var dy = (e.changedTouches[0].clientY - startY);
      np.style.transform = '';
      if (dy > 90) close();
      startY = null;
    }, { passive: true });
  })();

  /* 迷你播放条：点封面/标题展开（避开按钮与进度条） */
  var mini = document.querySelector('.player');
  if (mini) {
    mini.addEventListener('click', function (e) {
      if (e.target.closest('button, .seek-track, .seek, .utnp-lyrics')) return;
      open();
    });
    var text = mini.querySelector('.np-text');
    if (text && !text.querySelector('.utnp-open-hint')) {
      var hint = document.createElement('span');
      hint.className = 'utnp-open-hint';
      hint.textContent = '⌃';
      text.appendChild(hint);
    }
  }

  /* ---------- 与播放器状态同步 ---------- */
  if (audioEl) {
    ['timeupdate', 'loadedmetadata', 'durationchange', 'seeked'].forEach(function (ev) {
      audioEl.addEventListener(ev, function () { if (np.classList.contains('open')) syncTime(); });
    });
    audioEl.addEventListener('play', function () { syncPlaying(true); syncMeta(); });
    audioEl.addEventListener('pause', function () { syncPlaying(false); });
  }
  // app.js 的 play() 会在切歌时更新 #npTitle，这里借 DOM 变化同步一次元信息
  var titleEl = document.getElementById('npTitle');
  if (titleEl && window.MutationObserver) {
    new MutationObserver(function () {
      syncMeta();
      if (np.classList.contains('open')) syncTime();
    }).observe(titleEl, { childList: true, characterData: true, subtree: true });
  }
})();
