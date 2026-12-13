'use strict';

/* =========================================================================
   声轨 · Soundtrack — iPod Classic 交互层
   业务仍在 app.js（window.MDL）：搜索 SSE / 守护进程播放 / 下载 / 歌词 / 库。
   这里只负责：视图切换、点击轮、列表选择、封面墙、主题、播放页同步。
   ========================================================================= */
(function () {
  var MDL = window.MDL;
  if (!MDL) return;

  var $ = function (s) { return document.querySelector(s); };
  var $$ = function (s) { return Array.prototype.slice.call(document.querySelectorAll(s)); };
  var clamp = function (v, a, b) { return Math.min(b, Math.max(a, v)); };
  var esc = MDL.esc;
  var audio = MDL.audio;
  var toast = MDL.toast || function (m) { alert(m); };

  var fmt = function (s) {
    if (!isFinite(s) || s < 0) return '0:00';
    s = Math.floor(s);
    return Math.floor(s / 60) + ':' + ('0' + (s % 60)).slice(-2);
  };

  function el(html) {
    var t = document.createElement('template');
    t.innerHTML = html.trim();
    return t.content.firstElementChild;
  }

  /* ------------------------------------------------------------------ */
  /* 图标                                                                */
  /* ------------------------------------------------------------------ */
  var ICONS = {
    note: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M9 18V6l10-2v12" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/><circle cx="7" cy="18" r="2.3" fill="currentColor"/><circle cx="17" cy="16" r="2.3" fill="currentColor"/></svg>',
    list: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M4 6h16M4 12h16M4 18h10" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
    grid: '<svg viewBox="0 0 24 24" width="15" height="15"><rect x="4" y="4" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.7"/><rect x="13" y="4" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.7"/><rect x="4" y="13" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.7"/><rect x="13" y="13" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.7"/></svg>',
    play: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M8 5v14l11-7z" fill="currentColor"/></svg>',
    text: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M5 7h14M5 12h14M5 17h9" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
    down: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M12 4v10m0 0l-4-4m4 4l4-4M5 19h14" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    clock: '<svg viewBox="0 0 24 24" width="15" height="15"><circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-width="1.7"/><path d="M12 7.5V12l3.2 2" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>',
    circle: '<svg viewBox="0 0 24 24" width="15" height="15"><circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-width="1.7"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor"/></svg>',
    wave: '<svg viewBox="0 0 24 24" width="15" height="15"><path d="M4 12v2M8 8v10M12 5v14M16 9v8M20 12v2" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
  };

  /* ------------------------------------------------------------------ */
  /* 常量与状态                                                          */
  /* ------------------------------------------------------------------ */
  var VIEW_TITLES = {
    menu: '声轨', music: '音乐', playlist: '播放列表', coverflow: '封面墙',
    nowplaying: '正在播放', lyrics: '歌词', downloads: '下载',
    history: '播放记录', theme: '主题', sources: '音乐源',
  };

  var MENU = [
    { id: 'music', label: '音乐', icon: ICONS.note },
    { id: 'playlist', label: '播放列表', icon: ICONS.list },
    { id: 'coverflow', label: '封面墙', icon: ICONS.grid },
    { id: 'nowplaying', label: '正在播放', icon: ICONS.play },
    { id: 'lyrics', label: '歌词', icon: ICONS.text },
    { id: 'downloads', label: '下载', icon: ICONS.down },
    { id: 'history', label: '播放记录', icon: ICONS.clock },
    { id: 'theme', label: '主题', icon: ICONS.circle },
    { id: 'sources', label: '音乐源', icon: ICONS.wave },
  ];

  var BODY_OPTS = [
    ['white', '白色', '#F4F1EC'], ['silver', '银色', '#D9DCE0'], ['black', '黑色', '#2D2D31'],
    ['mint', '薄荷', '#D8EFE1'], ['coral', '珊瑚', '#F8DED8'], ['sky', '天蓝', '#DAE6F4'],
  ];
  var WHEEL_OPTS = [
    ['white', '白色', '#FBFAF7'], ['black', '黑色', '#333336'], ['mint', '薄荷', '#C6E7D3'],
    ['orange', '橙色', '#F5CEAA'], ['pink', '粉色', '#F3CBD9'], ['blue', '蓝色', '#C7DAF0'],
  ];
  var THEME_KEY = 'soundtrack.theme.v3';

  var state = {
    view: 'menu',
    stack: ['menu'],
    sel: { menu: 0, music: 0, playlist: 0, coverflow: 0, lyrics: 0, downloads: 0, history: 0, theme: 0, sources: 0 },
    albums: [],
    cfIndex: 0,
    npId: '',
    lyricSel: -1,
    theme: loadTheme(),
  };

  /* ------------------------------------------------------------------ */
  /* 主题                                                                */
  /* ------------------------------------------------------------------ */
  function loadTheme() {
    try {
      var t = JSON.parse(localStorage.getItem(THEME_KEY) || '{}');
      return { body: t.body || 'white', wheel: t.wheel || 'white' };
    } catch (e) {
      return { body: 'white', wheel: 'white' };
    }
  }

  function applyTheme(save) {
    var t = state.theme;
    document.body.dataset.body = t.body;
    document.body.dataset.wheel = t.wheel;
    if (save !== false) {
      try { localStorage.setItem(THEME_KEY, JSON.stringify(t)); } catch (e) { /* 忽略 */ }
    }
  }

  function renderTheme() {
    var wrap = $('#themeRows');
    if (!wrap) return;
    wrap.innerHTML = '';
    var groups = [
      { key: 'body', label: '机身', opts: BODY_OPTS },
      { key: 'wheel', label: '转盘', opts: WHEEL_OPTS },
    ];
    groups.forEach(function (g, gi) {
      var row = el('<div class="theme-row ' + (gi === state.sel.theme ? 'sel' : '') + '" data-g="' + gi + '">' +
        '<div class="theme-label">' + g.label + '</div><div class="swatches"></div></div>');
      var sw = row.querySelector('.swatches');
      g.opts.forEach(function (opt) {
        var val = opt[0], name = opt[1], color = opt[2];
        var b = el('<button type="button" class="swatch' + (state.theme[g.key] === val ? ' on' : '') +
          '" title="' + name + '" style="background:' + color + '"></button>');
        b.onclick = function (e) {
          e.stopPropagation();
          state.sel.theme = gi;
          paintThemeSel();
          setTheme(g.key, val);
        };
        sw.appendChild(b);
      });
      row.onclick = function () { state.sel.theme = gi; paintThemeSel(); };
      wrap.appendChild(row);
    });
  }

  function paintThemeSel() {
    $$('#themeRows .theme-row').forEach(function (r, i) {
      r.classList.toggle('sel', i === state.sel.theme);
    });
  }

  function setTheme(key, val) {
    state.theme[key] = val;
    applyTheme(true);
    renderTheme();
  }

  function cycleThemeRow() {
    var keys = ['body', 'wheel'];
    var key = keys[state.sel.theme];
    var opts = key === 'body' ? BODY_OPTS : WHEEL_OPTS;
    var idx = -1, i;
    for (i = 0; i < opts.length; i++) if (opts[i][0] === state.theme[key]) idx = i;
    var next = (idx + 1) % opts.length;
    setTheme(key, opts[next][0]);
    toast((key === 'body' ? '机身：' : '转盘：') + opts[next][1]);
  }

  /* ------------------------------------------------------------------ */
  /* 视图切换                                                            */
  /* ------------------------------------------------------------------ */
  function switchView(name) {
    if (!VIEW_TITLES[name]) return;
    state.view = name;
    $$('.view').forEach(function (v) { v.classList.toggle('active', v.dataset.view === name); });
    $('#screen').dataset.view = name;
    $('#sbTitle').textContent = VIEW_TITLES[name];

    if (name === 'menu') renderMenu();
    else if (name === 'music') {
      paintMusic();
      if (!$('#results').children.length) {
        $('#placeholder').hidden = false;
        $('#placeholder').querySelector('h2').textContent = '从一句歌词开始';
        $('#placeholder').querySelector('p').textContent = '输入关键词，点「搜索」开始';
      }
    }
    else if (name === 'playlist') renderPlaylist();
    else if (name === 'coverflow') { buildAlbums(); renderCF(); }
    else if (name === 'nowplaying') { resizeWave(); paintNowPlaying(); }
    else if (name === 'lyrics') { prepareLyrics(); }
    else if (name === 'downloads') renderDownloadsHistory();
    else if (name === 'history') renderHistory();
    else if (name === 'theme') renderTheme();
    else if (name === 'sources') paintSources();
  }

  function openView(id) {
    if (state.view !== id) {
      state.stack.push(id);
      switchView(id);
    } else {
      switchView(id);
    }
  }

  function back() {
    if (state.stack.length > 1) {
      state.stack.pop();
      switchView(state.stack[state.stack.length - 1]);
    } else if (state.view !== 'menu') {
      state.stack = ['menu'];
      switchView('menu');
    }
  }

  /* ------------------------------------------------------------------ */
  /* 主菜单                                                              */
  /* ------------------------------------------------------------------ */
  function renderMenu() {
    var list = $('#menuList');
    if (!list) return;
    list.innerHTML = '';
    MENU.forEach(function (m, i) {
      var count = m.id === 'playlist' ? (MDL.lib.playlist || []).length
        : m.id === 'downloads' ? (MDL.lib.downloads || []).length : 0;
      var badge = count ? '<span class="badge">' + count + '</span>' : '';
      var li = el('<li class="menu-item ' + (i === state.sel.menu ? 'sel' : '') + '" data-i="' + i + '">' +
        '<span class="m-ico">' + m.icon + '</span>' +
        '<span class="m-label">' + m.label + '</span>' + badge +
        '<span class="chev">›</span></li>');
      li.onclick = function () { state.sel.menu = i; openView(m.id); };
      list.appendChild(li);
    });
  }

  function paintMenu() {
    $$('#menuList .menu-item').forEach(function (n, i) {
      n.classList.toggle('sel', i === state.sel.menu);
    });
    scrollSelected('#menuList .menu-item');
  }

  /* ------------------------------------------------------------------ */
  /* 搜索结果的选中态（结果由 app.js 推入 #results）                       */
  /* ------------------------------------------------------------------ */
  function resultRows() { return $$('#results .row'); }

  /* app.js 写入的是后端音源 id（MiguMusicClient…），列表里只留短名 */
  var SOURCE_SHORT = {
    MiguMusicClient: 'MIGU', KuwoMusicClient: 'KUWO',
    QQMusicClient: 'QQ', NeteaseMusicClient: '163',
  };
  function shortenSources() {
    $$('#results .row .r-src .tag').forEach(function (n) {
      var raw = n.textContent;
      var s = SOURCE_SHORT[raw];
      if (!s && raw.length > 7) s = raw.replace(/MusicClient$|Client$/, '').slice(0, 6);
      if (!s || s === raw) return;
      n.textContent = s;
      n.title = raw;
    });
  }

  function paintMusic() {
    var rows = resultRows();
    var i = clamp(state.sel.music, 0, Math.max(0, rows.length - 1));
    state.sel.music = i;
    rows.forEach(function (n, k) {
      n.classList.toggle('sel', k === i);
    });
    scrollSelected('#results .row');
  }

  function scrollSelected(sel) {
    var n = document.querySelector(sel + '.sel');
    if (n && n.scrollIntoView) n.scrollIntoView({ block: 'nearest' });
  }

  $('#results').addEventListener('click', function (e) {
    var row = e.target.closest('.row');
    if (!row) return;
    var idx = resultRows().indexOf(row);
    if (idx >= 0) state.sel.music = idx;
    paintMusic();
    MDL.play(row.dataset.token);
    openView('nowplaying');
  });

  new MutationObserver(function () {
    shortenSources();
    if (state.view === 'music') paintMusic();
    if (document.querySelector('#results .row')) $('#placeholder').hidden = true;
  }).observe($('#results'), { childList: true });

  /* ------------------------------------------------------------------ */
  /* 播放列表                                                            */
  /* ------------------------------------------------------------------ */
  function coverHtml(e, id) {
    if (e && e.cover_url) {
      return '<img src="/api/cover/' + encodeURIComponent(id) + '" loading="lazy" ' +
        'onerror="this.style.display=\'none\';this.nextElementSibling.style.display=\'grid\'">' +
        '<span class="ph" style="display:none">♪</span>';
    }
    return '<span class="ph">♪</span>';
  }

  function libRow(e, id, sub, act) {
    var local = e && e.local ? '<em class="li-badge">本地</em>' : '';
    return '<li class="lib-item" data-id="' + esc(id) + '">' +
      '<div class="li-cover">' + coverHtml(e, id) + '</div>' +
      '<div class="li-main"><div class="li-title">' + esc(e && e.song_name || '未知曲目') + '</div>' +
      '<div class="li-sub">' + esc(sub || '') + local + '</div></div>' +
      (act || '') + '</li>';
  }

  function renderPlaylist() {
    var list = MDL.lib.playlist || [];
    var wrap = $('#plList');
    if (!wrap) return;
    $('#plCount').textContent = list.length ? '播放列表 · ' + list.length + ' 首' : '播放列表';
    $('#plPlayAll').disabled = !list.length;
    $('#plClear').disabled = !list.length;
    if (!list.length) disarmClear();
    if (!list.length) {
      wrap.innerHTML = '<li class="lib-empty">播放列表是空的 —— 播一首歌，它就会自动出现在这里。</li>';
      return;
    }
    state.sel.playlist = clamp(state.sel.playlist, 0, list.length - 1);
    wrap.innerHTML = list.map(function (e) {
      return libRow(e, e.token, e.singers, '<button class="li-act" data-act="rm" type="button" aria-label="移出播放列表">✕</button>');
    }).join('');
    paintList('#plList', 'playlist');
  }

  $('#plList').addEventListener('click', function (e) {
    var row = e.target.closest('.lib-item');
    if (!row) return;
    if (e.target.closest('[data-act="rm"]')) {
      MDL.removeFromPlaylist(row.dataset.id);
      return;
    }
    var idx = $$('#plList .lib-item').indexOf(row);
    if (idx >= 0) state.sel.playlist = idx;
    paintList('#plList', 'playlist');
    MDL.play(row.dataset.id);
    openView('nowplaying');
  });

  $('#plPlayAll').onclick = function () {
    var ids = MDL.queueIds();
    if (!ids.length) { toast('播放列表还是空的'); return; }
    MDL.play(ids[0]);
    openView('nowplaying');
  };

  /* 清空是破坏性操作：第一次点变成「确认清空」，3 秒内再点才真的清 */
  var plClearTimer = null;
  function disarmClear() {
    clearTimeout(plClearTimer);
    plClearTimer = null;
    var b = $('#plClear');
    if (b) b.textContent = '清空';
  }
  $('#plClear').onclick = function () {
    if (!(MDL.lib.playlist || []).length) return;
    if (!plClearTimer) {
      this.textContent = '确认清空';
      toast('再点一次，清空播放列表');
      plClearTimer = setTimeout(disarmClear, 3000);
      return;
    }
    disarmClear();
    MDL.clearPlaylist();
  };

  /* ------------------------------------------------------------------ */
  /* 已下载（下载历史）                                                   */
  /* ------------------------------------------------------------------ */
  function renderDownloadsHistory() {
    var list = MDL.lib.downloads || [];
    var wrap = $('#dlHistory');
    if (!wrap) return;
    $('#dlHead').textContent = '已下载 · ' + list.length + ' 首';
    if (!list.length) {
      wrap.innerHTML = '<li class="lib-empty">还没有下载。音乐列表里点右侧 ↓ 开始下载。</li>';
      return;
    }
    state.sel.downloads = clamp(state.sel.downloads, 0, list.length - 1);
    wrap.innerHTML = list.map(function (e) {
      var sub = (e.singers || '') + (e.file_size ? ' · ' + e.file_size : '');
      return libRow(e, e.token, sub, '<button class="li-act" data-act="del" type="button" aria-label="从下载历史移除">✕</button>');
    }).join('');
    paintList('#dlHistory', 'downloads');
  }

  $('#dlHistory').addEventListener('click', function (e) {
    var row = e.target.closest('.lib-item');
    if (!row) return;
    if (e.target.closest('[data-act="del"]')) {
      MDL.removeDownload(row.dataset.id);
      return;
    }
    var idx = $$('#dlHistory .lib-item').indexOf(row);
    if (idx >= 0) state.sel.downloads = idx;
    paintList('#dlHistory', 'downloads');
    MDL.play(row.dataset.id);
    openView('nowplaying');
  });

  /* ------------------------------------------------------------------ */
  /* 播放记录                                                            */
  /* ------------------------------------------------------------------ */
  function renderHistory() {
    var list = MDL.lib.history || [];
    var wrap = $('#histList');
    if (!wrap) return;
    $('#histCount').textContent = list.length ? '播放记录 · ' + list.length + ' 条' : '播放记录';
    $('#histClear').disabled = !list.length;
    if (!list.length) {
      wrap.innerHTML = '<li class="lib-empty">还没有播放记录。</li>';
      return;
    }
    state.sel.history = clamp(state.sel.history, 0, list.length - 1);
    wrap.innerHTML = list.map(function (h) {
      var t = MDL.tracks.get(h.id) || {};
      var name = h.title || t.song_name || '未知曲目';
      var artist = h.artist || t.singers || '';
      var cls = 'lib-item' + (h.available ? '' : ' dim');
      return '<li class="' + cls + '" data-id="' + esc(h.id) + '">' +
        '<div class="li-cover">' + coverHtml(t, h.id) + '</div>' +
        '<div class="li-main"><div class="li-title">' + esc(name) + '</div>' +
        '<div class="li-sub">' + esc(artist) + (h.available ? '' : ' · 不可用') + '</div></div></li>';
    }).join('');
    paintList('#histList', 'history');
  }

  $('#histList').addEventListener('click', function (e) {
    var row = e.target.closest('.lib-item');
    if (!row || row.classList.contains('dim')) return;
    var idx = $$('#histList .lib-item').indexOf(row);
    if (idx >= 0) state.sel.history = idx;
    paintList('#histList', 'history');
    MDL.play(row.dataset.id);
    openView('nowplaying');
  });

  $('#histClear').onclick = function () {
    if (!(MDL.lib.history || []).length) return;
    MDL.clearHistory();
  };

  function paintList(sel, key) {
    $$(sel + ' .lib-item').forEach(function (n, i) {
      n.classList.toggle('sel', i === state.sel[key]);
    });
    scrollSelected(sel + ' .lib-item');
  }

  /* ------------------------------------------------------------------ */
  /* 正在播放                                                            */
  /* ------------------------------------------------------------------ */
  function currentTrack() {
    var id = MDL.currentId();
    return id ? MDL.tracks.get(id) : null;
  }

  function paintNowPlaying() {
    var t = currentTrack();
    var playing = !!t && !audio.paused;
    $('.view-np').classList.toggle('paused', !playing);
    $('#sbState').hidden = !playing;

    var id = t ? t.token : '';
    if (id !== state.npId) {
      state.npId = id;
      var bg = $('#npBg');
      if (t && t.cover_url) {
        var url = '/api/cover/' + encodeURIComponent(t.token);
        var img = new Image();
        img.onload = function () {
          bg.classList.remove('empty');
          bg.style.backgroundImage = 'url("' + url + '")';
        };
        img.onerror = function () { bg.classList.add('empty'); bg.style.backgroundImage = ''; };
        img.src = url;
      } else {
        bg.classList.add('empty');
        bg.style.backgroundImage = '';
      }
    }

    var act = $('#lyricsScroll .lr.active');
    $('#npLyric').textContent = act ? act.textContent : '';
  }

  function progressUI() {
    var d = audio.duration || 0;
    var c = audio.currentTime || 0;
    var p = d ? (c / d) * 100 : 0;
    $('#seekFill').style.width = p + '%';
    $('#seekKnob').style.left = p + '%';
    $('#curTime').textContent = fmt(c);
    $('#durTime').textContent = fmt(d);
  }

  function togglePlay() { $('#playBtn').click(); }

  function nextTrack() { $('#nextBtn').click(); }

  function prevTrack() {
    if (!currentTrack()) return;
    if (audio.currentTime > 3) {
      try { audio.currentTime = 0; } catch (e) { /* 忽略 */ }
      progressUI();
      return;
    }
    $('#prevBtn').click();
  }

  function seekBy(sec) {
    if (!isFinite(audio.duration) || !audio.duration) return;
    audio.currentTime = clamp((audio.currentTime || 0) + sec, 0, audio.duration);
    progressUI();
  }

  audio.addEventListener('play', paintNowPlaying);
  audio.addEventListener('pause', paintNowPlaying);
  audio.addEventListener('timeupdate', function () {
    paintNowPlaying();
    watchLyric();
  });
  audio.addEventListener('loadedmetadata', progressUI);

  /* 波形（守护进程代理没接 Web Audio，用稳定节奏的空闲波形） */
  var waveRAF = null;
  function resizeWave() {
    var c = $('#npWave');
    if (!c || !c.clientWidth) return;
    var dpr = Math.min(2, window.devicePixelRatio || 1);
    c.width = Math.round(c.clientWidth * dpr);
    c.height = Math.round(c.clientHeight * dpr);
  }

  function drawWave() {
    waveRAF = requestAnimationFrame(drawWave);
    if (state.view !== 'nowplaying') return;
    var c = $('#npWave');
    if (!c || !c.width) return;
    var ctx = c.getContext('2d');
    var W = c.width, H = c.height;
    ctx.clearRect(0, 0, W, H);

    var bars = 46;
    var gap = Math.max(1, W * 0.008);
    var bw = (W - gap * (bars - 1)) / bars;
    var grad = ctx.createLinearGradient(0, H, 0, 0);
    grad.addColorStop(0, 'rgba(126,224,160,.55)');
    grad.addColorStop(1, '#B9F6C9');
    ctx.fillStyle = grad;

    var t = Date.now();
    for (var i = 0; i < bars; i++) {
      var v = 0.22 + 0.20 * Math.abs(Math.sin(t / 820 + i * 0.52))
        + 0.07 * Math.abs(Math.sin(t / 260 + i * 1.7));
      var bh = Math.max(H * 0.06, v * H * 0.92);
      var x = i * (bw + gap);
      var y = (H - bh) / 2;
      var r = Math.min(bw / 2, 2);
      ctx.beginPath();
      ctx.moveTo(x + r, y);
      ctx.arcTo(x + bw, y, x + bw, y + bh, r);
      ctx.arcTo(x + bw, y + bh, x, y + bh, r);
      ctx.arcTo(x, y + bh, x, y, r);
      ctx.arcTo(x, y, x + bw, y, r);
      ctx.closePath();
      ctx.fill();
    }
  }

  /* ------------------------------------------------------------------ */
  /* 歌词（节点由 app.js 填充到 #lyricsScroll）                            */
  /* ------------------------------------------------------------------ */
  function lyricNodes() { return $$('#lyricsScroll .lr'); }

  function prepareLyrics() {
    var nodes = lyricNodes();
    if (!nodes.length) { state.lyricSel = -1; return; }
    var act = $('#lyricsScroll .lr.active');
    var base = act ? Number(act.dataset.i) : 0;
    if (state.lyricSel < 0) state.lyricSel = base;
    state.lyricSel = clamp(state.lyricSel, 0, nodes.length - 1);
    paintLyricSel();
    if (act) act.scrollIntoView({ block: 'center' });
  }

  function paintLyricSel() {
    $$('#lyricsScroll .lr').forEach(function (n, i) {
      n.classList.toggle('sel', i === state.lyricSel);
    });
    scrollSelected('#lyricsScroll .lr');
  }

  var lastActiveLyric = -1;
  function watchLyric() {
    var act = $('#lyricsScroll .lr.active');
    if (!act) return;
    var idx = Number(act.dataset.i);
    if (idx === lastActiveLyric) return;
    lastActiveLyric = idx;
    if (state.view === 'lyrics') {
      if (state.lyricSel < 0) { state.lyricSel = idx; paintLyricSel(); }
      act.scrollIntoView({ block: 'center', behavior: 'smooth' });
    }
  }

  $('#lyricsScroll').addEventListener('click', function (e) {
    var line = e.target.closest('.lr');
    if (!line) return;
    var idx = lyricNodes().indexOf(line);
    if (idx >= 0) state.lyricSel = idx;
    paintLyricSel();
  });

  new MutationObserver(function () {
    lastActiveLyric = -1;
    if (state.view === 'lyrics') prepareLyrics();
  }).observe($('#lyricsScroll'), { childList: true });

  /* ------------------------------------------------------------------ */
  /* 封面墙                                                              */
  /* ------------------------------------------------------------------ */
  function buildAlbums() {
    var map = new Map();
    MDL.tracks.forEach(function (t) {
      var key = (t.album || t.song_name || '') + '::' + (t.singers || '');
      var a = map.get(key);
      if (!a) {
        a = { album: t.album || t.song_name || '未知专辑', artist: t.singers || '', cover: '', tokens: [] };
        map.set(key, a);
      }
      a.tokens.push(t.token);
      if (!a.cover && t.cover_url) a.cover = '/api/cover/' + encodeURIComponent(t.token);
    });
    var list = [];
    map.forEach(function (v) { list.push(v); });
    list.sort(function (a, b) { return (b.cover ? 1 : 0) - (a.cover ? 1 : 0); });
    state.albums = list;
    state.cfIndex = clamp(state.cfIndex, 0, Math.max(0, list.length - 1));
  }

  function renderCF() {
    var stage = $('#cfStage');
    if (!stage) return;
    stage.innerHTML = '';
    if (!state.albums.length) {
      stage.appendChild(el('<div class="cf-empty">还没有封面<br>先在「音乐」里搜索并播放</div>'));
      $('#cfAlbum').textContent = '封面墙';
      $('#cfArtist').textContent = '搜索后，封面会在这里排开';
      return;
    }
    state.albums.forEach(function (a, i) {
      var node = el('<div class="cf-cover" data-i="' + i + '"><div class="cf-ph">♪</div><div class="cf-fade"></div></div>');
      if (a.cover) {
        var img = new Image();
        img.alt = '';
        img.onload = function () {
          var ph = node.querySelector('.cf-ph');
          if (ph) ph.remove();
          node.insertBefore(img, node.firstChild);
        };
        img.src = a.cover;
      }
      node.onclick = function () {
        if (i !== state.cfIndex) {
          state.cfIndex = i;
          layoutCF();
        } else {
          playAlbum();
        }
      };
      stage.appendChild(node);
    });
    layoutCF();
  }

  function layoutCF() {
    $$('#cfStage .cf-cover').forEach(function (node, i) {
      var off = i - state.cfIndex;
      var abs = Math.abs(off);
      var x = off * 60;
      var rot = clamp(-off * 48, -68, 68);
      var scale = Math.max(0.6, 1 - abs * 0.13);
      var z = -abs * 60;
      node.style.transform = 'translate(-50%,-50%) translateX(' + x + '%) translateZ(' + z + 'px) rotateY(' + rot + 'deg) scale(' + scale + ')';
      node.style.opacity = abs > 4 ? '0' : '1';
      node.style.zIndex = String(100 - abs);
      node.style.pointerEvents = abs > 3 ? 'none' : 'auto';
    });
    var a = state.albums[state.cfIndex];
    if (a) {
      $('#cfAlbum').textContent = a.album || '未知专辑';
      $('#cfArtist').textContent = (a.artist || '未知艺人') + ' · ' + a.tokens.length + ' 首';
    }
  }

  function playAlbum() {
    var a = state.albums[state.cfIndex];
    if (!a || !a.tokens.length) { toast('这张封面还没有曲目'); return; }
    MDL.play(a.tokens[0]);
    openView('nowplaying');
  }

  /* ------------------------------------------------------------------ */
  /* 音乐源（开关由 app.js 生成并维护）                                    */
  /* ------------------------------------------------------------------ */
  function chipNodes() { return $$('#chips .chip'); }

  function paintSources() {
    chipNodes().forEach(function (n, i) {
      n.classList.toggle('sel', i === state.sel.sources);
    });
    scrollSelected('#chips .chip');
  }

  $('#chips').addEventListener('click', function (e) {
    var c = e.target.closest('.chip');
    if (!c) return;
    var i = chipNodes().indexOf(c);
    if (i >= 0) state.sel.sources = i;
    paintSources();
  });

  new MutationObserver(function () { paintSources(); })
    .observe($('#chips'), { childList: true });

  function toggleSource() {
    var c = chipNodes()[state.sel.sources];
    if (c) c.click();
  }

  /* ------------------------------------------------------------------ */
  /* 转盘交互                                                            */
  /* ------------------------------------------------------------------ */
  var wheel = $('#wheel');
  var drag = null;

  function angleAt(e) {
    var r = wheel.getBoundingClientRect();
    return Math.atan2(e.clientY - (r.top + r.height / 2), e.clientX - (r.left + r.width / 2)) * 180 / Math.PI;
  }

  wheel.addEventListener('pointerdown', function (e) {
    if (e.target.closest('.wheel-center')) return;
    drag = { last: angleAt(e), acc: 0, total: 0, moved: false };
    drag.last = angleAt(e);
    try { wheel.setPointerCapture(e.pointerId); } catch (err) { /* 忽略 */ }
    wheel.style.cursor = 'grabbing';
    e.preventDefault();
  });

  wheel.addEventListener('pointermove', function (e) {
    if (!drag) return;
    var a = angleAt(e);
    var d = a - drag.last;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    drag.last = a;
    drag.acc += d;
    drag.total += Math.abs(d);
    if (drag.total > 10) drag.moved = true;
    var STEP = 26;
    while (Math.abs(drag.acc) >= STEP) {
      var dir = drag.acc > 0 ? 1 : -1;
      drag.acc -= dir * STEP;
      drag.moved = true;
      wheelStep(dir);
    }
  });

  wheel.addEventListener('pointerup', function (e) {
    if (!drag) return;
    var moved = drag.moved;
    drag = null;
    wheel.style.cursor = '';
    if (!moved) clickSector(angleAt(e));
  });

  wheel.addEventListener('pointercancel', function () { drag = null; wheel.style.cursor = ''; });

  wheel.addEventListener('wheel', function (e) {
    e.preventDefault();
    wheelStep(e.deltaY > 0 ? 1 : -1);
  }, { passive: false });

  function clickSector(angle) {
    var sector;
    if (angle >= -135 && angle < -45) sector = 'menu';
    else if (angle >= -45 && angle < 45) sector = 'next';
    else if (angle >= 45 && angle < 135) sector = 'play';
    else sector = 'prev';
    wheel.dataset.active = sector;
    setTimeout(function () { delete wheel.dataset.active; }, 170);
    if (sector === 'menu') back();
    else if (sector === 'next') nextTrack();
    else if (sector === 'prev') prevTrack();
    else togglePlay();
  }

  $('#wheelCenter').addEventListener('click', function (e) {
    e.stopPropagation();
    okAction();
  });

  /* ------------------------------------------------------------------ */
  /* 键位分派                                                            */
  /* ------------------------------------------------------------------ */
  function wheelStep(dir) {
    var v = state.view;
    if (v === 'menu') {
      state.sel.menu = clamp(state.sel.menu + dir, 0, MENU.length - 1);
      paintMenu();
    } else if (v === 'music') {
      var rows = resultRows();
      if (!rows.length) return;
      state.sel.music = clamp(state.sel.music + dir, 0, rows.length - 1);
      paintMusic();
    } else if (v === 'playlist') {
      var pl = $$('#plList .lib-item');
      if (!pl.length) return;
      state.sel.playlist = clamp(state.sel.playlist + dir, 0, pl.length - 1);
      paintList('#plList', 'playlist');
    } else if (v === 'coverflow') {
      if (!state.albums.length) return;
      state.cfIndex = clamp(state.cfIndex + dir, 0, state.albums.length - 1);
      layoutCF();
    } else if (v === 'nowplaying') {
      seekBy(dir * 2);
    } else if (v === 'lyrics') {
      var lines = lyricNodes();
      if (!lines.length) return;
      state.lyricSel = clamp(state.lyricSel + dir, 0, lines.length - 1);
      paintLyricSel();
    } else if (v === 'downloads') {
      var dl = $$('#dlHistory .lib-item');
      if (!dl.length) return;
      state.sel.downloads = clamp(state.sel.downloads + dir, 0, dl.length - 1);
      paintList('#dlHistory', 'downloads');
    } else if (v === 'history') {
      var hist = $$('#histList .lib-item');
      if (!hist.length) return;
      state.sel.history = clamp(state.sel.history + dir, 0, hist.length - 1);
      paintList('#histList', 'history');
    } else if (v === 'theme') {
      state.sel.theme = clamp(state.sel.theme + dir, 0, 1);
      paintThemeSel();
    } else if (v === 'sources') {
      var chips = chipNodes();
      if (!chips.length) return;
      state.sel.sources = clamp(state.sel.sources + dir, 0, chips.length - 1);
      paintSources();
    }
  }

  function okAction() {
    var v = state.view;
    if (v === 'menu') {
      openView(MENU[state.sel.menu].id);
    } else if (v === 'music') {
      var rows = resultRows();
      var row = rows[state.sel.music];
      if (!row) { toast('还没有搜索结果'); return; }
      MDL.play(row.dataset.token);
      openView('nowplaying');
    } else if (v === 'playlist') {
      var pl = $$('#plList .lib-item')[state.sel.playlist];
      if (!pl) { toast('播放列表还是空的'); return; }
      MDL.play(pl.dataset.id);
      openView('nowplaying');
    } else if (v === 'coverflow') {
      playAlbum();
    } else if (v === 'nowplaying') {
      togglePlay();
    } else if (v === 'lyrics') {
      var line = lyricNodes()[state.lyricSel];
      if (line) line.click();
      else toast('暂无歌词');
    } else if (v === 'downloads') {
      var dl = $$('#dlHistory .lib-item')[state.sel.downloads];
      if (!dl) { toast('还没有下载'); return; }
      MDL.play(dl.dataset.id);
      openView('nowplaying');
    } else if (v === 'history') {
      var h = $$('#histList .lib-item')[state.sel.history];
      if (!h || h.classList.contains('dim')) { toast('这条记录不可用'); return; }
      MDL.play(h.dataset.id);
      openView('nowplaying');
    } else if (v === 'theme') {
      cycleThemeRow();
    } else if (v === 'sources') {
      toggleSource();
    }
  }

  document.addEventListener('keydown', function (e) {
    var tag = (e.target.tagName || '').toLowerCase();
    if (tag === 'input' || tag === 'textarea') {
      if (e.key === 'Escape') e.target.blur();
      return;
    }
    if (e.key === 'ArrowUp') { e.preventDefault(); wheelStep(-1); }
    else if (e.key === 'ArrowDown') { e.preventDefault(); wheelStep(1); }
    else if (e.key === 'Enter') { e.preventDefault(); okAction(); }
    else if (e.key === 'Escape' || e.key === 'Backspace') { e.preventDefault(); back(); }
    else if (e.key === ' ') { e.preventDefault(); togglePlay(); }
    else if (e.key === 'ArrowLeft' && e.altKey) { e.preventDefault(); prevTrack(); }
    else if (e.key === 'ArrowRight' && e.altKey) { e.preventDefault(); nextTrack(); }
  });

  /* ------------------------------------------------------------------ */
  /* 给 app.js 的库变更挂钩（它会在 applyLibrary 后调用 render）           */
  /* ------------------------------------------------------------------ */
  window.__utLib = {
    render: function () {
      renderPlaylist();
      renderDownloadsHistory();
      renderHistory();
      renderMenu();
    },
    open: function (tab) { openView(tab === 'downloads' ? 'downloads' : 'playlist'); },
    close: function () {},
  };

  /* ------------------------------------------------------------------ */
  /* 启动                                                                */
  /* ------------------------------------------------------------------ */
  applyTheme(false);
  renderMenu();
  renderPlaylist();
  renderDownloadsHistory();
  renderHistory();
  renderTheme();
  paintNowPlaying();
  resizeWave();
  drawWave();
  setInterval(paintNowPlaying, 600);
  setInterval(watchLyric, 400);
  window.addEventListener('resize', resizeWave);
})();
