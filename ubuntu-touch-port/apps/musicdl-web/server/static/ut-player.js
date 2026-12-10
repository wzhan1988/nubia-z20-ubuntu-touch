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
      '<button class="utnp-lyric" aria-label="歌词">词</button>' +
    '</header>' +
    '<div class="utnp-art"><div class="utnp-vinyl"><div class="utnp-label">♪</div></div></div>' +
    '<div class="utnp-meta"><h1>未在播放</h1><p>选择一首歌开始</p></div>' +
    '<canvas class="utnp-viz"></canvas>' +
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
  var canvas = $n('.utnp-viz');
  var ctx2d = canvas.getContext('2d');

  // 真机上 app.js 会把播放出口换成守护进程代理，优先用它
  var audioEl = window.__audio || document.getElementById('audio');
  var raf = null;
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

  /* ---------- 频谱 ---------- */
  function drawViz() {
    raf = requestAnimationFrame(drawViz);
    var dpr = window.devicePixelRatio || 1;
    var w = canvas.clientWidth || 300;
    var h = canvas.clientHeight || 52;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    ctx2d.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx2d.clearRect(0, 0, w, h);

    var bars = 44;
    var gap = 3;
    var bw = (w - gap * (bars - 1)) / bars;
    var data = null;
    try {
      if (typeof analyser !== 'undefined' && analyser && audioEl && !audioEl.paused && vizData) {
        analyser.getByteFrequencyData(vizData);
        data = vizData;
      }
    } catch (e) { data = null; }

    var cs = getComputedStyle(document.documentElement);
    var c1 = (cs.getPropertyValue('--amber') || '').trim() || '#7c5cff';
    var c2 = (cs.getPropertyValue('--coral') || '').trim() || '#22d3ee';
    var grad = ctx2d.createLinearGradient(0, h, 0, 0);
    grad.addColorStop(0, c1);
    grad.addColorStop(1, c2);
    ctx2d.fillStyle = grad;

    for (var i = 0; i < bars; i++) {
      var v;
      if (data) {
        var idx = Math.floor(Math.pow(i / bars, 1.5) * (data.length * 0.7));
        v = data[idx] / 255;
      } else {
        v = 0.06 + 0.03 * Math.sin(i * 0.7);
      }
      var bh = Math.max(3, v * h);
      var x = i * (bw + gap);
      var r = Math.min(bw / 2, 2.5);
      ctx2d.beginPath();
      ctx2d.moveTo(x, h - bh + r);
      ctx2d.arcTo(x, h - bh, x + r, h - bh, r);
      ctx2d.lineTo(x + bw - r, h - bh);
      ctx2d.arcTo(x + bw, h - bh, x + bw, h - bh + r, r);
      ctx2d.lineTo(x + bw, h);
      ctx2d.lineTo(x, h);
      ctx2d.closePath();
      ctx2d.fill();
    }
  }

  /* ---------- 交互 ---------- */
  function open() {
    syncMeta();
    syncTime();
    np.classList.add('open');
    if (!raf) raf = requestAnimationFrame(drawViz);
  }
  function close() {
    np.classList.remove('open');
    if (raf) { cancelAnimationFrame(raf); raf = null; }
  }

  $n('.utnp-close').onclick = close;
  $n('.utnp-lyric').onclick = function () {
    var btn = document.getElementById('lyricsToggle');
    if (btn) btn.click();
  };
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

  /* 下滑收起 */
  (function () {
    var startY = null;
    np.addEventListener('touchstart', function (e) { startY = e.touches[0].clientY; }, { passive: true });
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
      if (e.target.closest('button, .seek-track, .seek, .np-lyric-btn')) return;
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
