/* ------------------------------------------------------------------
   我的音乐库抽屉：播放列表 / 已下载 / 播放记录
   依赖 app.js 暴露的 window.MDL（tracks / lib / play / addToPlaylist ...）
   全部包在 IIFE 里，避免和 app.js 的顶层 const 重名。
   ------------------------------------------------------------------ */
(function () {
  'use strict';
  if (window.__utLib) return;

  var MDL = window.MDL;
  var drawer = document.getElementById('libDrawer');
  if (!drawer || !MDL) return;

  var $id = function (id) { return document.getElementById(id); };
  var plList = $id('plList');
  var dlList = $id('dlList');
  var dlHist = $id('dlHist');
  var dlHistHead = $id('dlHistHead');
  var histList = $id('histList');
  var plCount = $id('plCount');
  var histCount = $id('histCount');
  var tabs = $id('libTabs');
  var curTab = 'playlist';

  var esc = MDL.esc;

  var ICON_PLAY = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5v14l11-7z"/></svg>';
  var ICON_ADD = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>';
  var ICON_DEL = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg>';
  var ICON_EQ = '<span class="li-eq"><i></i><i></i><i></i></span>';

  /* ---------------- 工具 ---------------- */
  function cover(e) {
    if (e.cover_url) {
      return '<img src="/api/cover/' + e.token + '" loading="lazy" ' +
        'onerror="this.style.display=\'none\';this.nextElementSibling.style.display=\'grid\'">' +
        '<span class="ph" style="display:none">♪</span>';
    }
    return '<span class="ph">♪</span>';
  }

  function ago(ts) {
    if (!ts) return '';
    var d = Date.now() / 1000 - ts;
    if (d < 90) return '刚刚';
    if (d < 3600) return Math.round(d / 60) + ' 分钟前';
    if (d < 86400) return Math.round(d / 3600) + ' 小时前';
    if (d < 172800) return '昨天';
    var dt = new Date(ts * 1000);
    return (dt.getMonth() + 1) + '月' + dt.getDate() + '日';
  }

  function empty(text) {
    return '<li class="lib-empty">' + esc(text) + '</li>';
  }

  /* ---------------- 播放列表 ---------------- */
  function renderPlaylist() {
    var list = MDL.lib.playlist || [];
    var cur = MDL.currentId();
    plCount.textContent = list.length ? list.length + ' 首' : '';
    $id('plPlayAll').disabled = !list.length;
    $id('plClear').disabled = !list.length;

    if (!list.length) {
      plList.innerHTML = empty('播放列表是空的 —— 播一首歌，它就会自动出现在这里。');
      return;
    }
    var html = '';
    list.forEach(function (e, i) {
      var playing = e.token === cur;
      html += '<li class="lib-item' + (playing ? ' playing' : '') + '" data-id="' + e.token + '">' +
        '<span class="li-num">' + (playing ? ICON_EQ : (i + 1)) + '</span>' +
        '<div class="li-cover">' + cover(e) + '</div>' +
        '<div class="li-main">' +
          '<div class="li-title">' + esc(e.song_name) + '</div>' +
          '<div class="li-sub">' + esc(e.singers) +
            (e.local ? '<em class="li-badge">本地</em>' : '') +
          '</div>' +
        '</div>' +
        '<button class="li-act li-rm" data-act="rm" aria-label="移出播放列表">' + ICON_DEL + '</button>' +
      '</li>';
    });
    plList.innerHTML = html;
  }

  plList.addEventListener('click', function (ev) {
    var row = ev.target.closest('.lib-item');
    if (!row) return;
    var id = row.dataset.id;
    if (ev.target.closest('[data-act="rm"]')) {
      MDL.removeFromPlaylist(id);
      return;
    }
    MDL.play(id);
  });

  $id('plPlayAll').onclick = function () {
    var ids = MDL.queueIds();
    if (ids.length) MDL.play(ids[0]);
  };
  $id('plClear').onclick = function () {
    if (!(MDL.lib.playlist || []).length) return;
    MDL.clearPlaylist();
  };

  /* ---------------- 已下载（含下载历史） ---------------- */
  function renderDownloads() {
    var list = MDL.lib.downloads || [];
    var cur = MDL.currentId();
    dlHistHead.hidden = !list.length;
    $id('dlHistHead').textContent = '下载历史 · ' + list.length + ' 首';
    if (!list.length) {
      dlHist.innerHTML = empty('还没有下载。列表里点「下载」会把文件存到本地，并记在这里。');
      return;
    }
    var html = '';
    list.forEach(function (e) {
      var playing = e.token === cur;
      html += '<li class="lib-item' + (playing ? ' playing' : '') + '" data-id="' + e.token + '">' +
        '<div class="li-cover">' + cover(e) + '</div>' +
        '<div class="li-main">' +
          '<div class="li-title">' + esc(e.song_name) + '</div>' +
          '<div class="li-sub">' + esc(e.singers) +
            (e.file_size ? ' · ' + esc(e.file_size) : '') +
            (e.local ? '<em class="li-badge">本地</em>' : '<em class="li-badge warn">文件缺失</em>') +
          '</div>' +
        '</div>' +
        '<button class="li-act" data-act="add" aria-label="加入播放列表">' + ICON_ADD + '</button>' +
        '<button class="li-act" data-act="del" aria-label="从下载历史移除">' + ICON_DEL + '</button>' +
      '</li>';
    });
    dlHist.innerHTML = html;
  }

  dlHist.addEventListener('click', function (ev) {
    var row = ev.target.closest('.lib-item');
    if (!row) return;
    var id = row.dataset.id;
    if (ev.target.closest('[data-act="del"]')) { MDL.removeDownload(id); return; }
    if (ev.target.closest('[data-act="add"]')) { MDL.addToPlaylist(id, false); return; }
    MDL.play(id);            // 有本地文件时 /api/stream 直接读取磁盘，离线可播
  });

  /* ---------------- 播放记录 ---------------- */
  function renderHistory() {
    var list = MDL.lib.history || [];
    histCount.textContent = list.length ? list.length + ' 条' : '';
    $id('histClear').disabled = !list.length;
    if (!list.length) {
      histList.innerHTML = empty('还没有播放记录。');
      return;
    }
    var html = '';
    list.forEach(function (h) {
      var t = MDL.tracks.get(h.id) || {};
      var name = h.title || t.song_name || '未知曲目';
      var artist = h.artist || t.singers || '';
      var cv = t.token ? cover(t) : '<span class="ph">♪</span>';
      html += '<li class="lib-item' + (h.available ? '' : ' dim') + '" data-id="' + h.id + '">' +
        '<div class="li-cover">' + cv + '</div>' +
        '<div class="li-main">' +
          '<div class="li-title">' + esc(name) + '</div>' +
          '<div class="li-sub">' + esc(artist) + ' · ' + ago(h.played_at) + '</div>' +
        '</div>' +
        (h.available
          ? '<button class="li-act" data-act="add" aria-label="加入播放列表">' + ICON_ADD + '</button>'
          : '<span class="li-act dim-tag">不可用</span>') +
      '</li>';
    });
    histList.innerHTML = html;
  }

  histList.addEventListener('click', function (ev) {
    var row = ev.target.closest('.lib-item');
    if (!row || row.classList.contains('dim')) return;
    var id = row.dataset.id;
    if (ev.target.closest('[data-act="add"]')) { MDL.addToPlaylist(id, false); return; }
    MDL.play(id);
  });

  $id('histClear').onclick = function () {
    if (!(MDL.lib.history || []).length) return;
    MDL.clearHistory();
  };

  /* ---------------- 标签页 / 开关 ---------------- */
  function activate(tab) {
    curTab = tab;
    Array.prototype.forEach.call(tabs.querySelectorAll('.lib-tab'), function (b) {
      b.classList.toggle('on', b.dataset.tab === tab);
    });
    Array.prototype.forEach.call(drawer.querySelectorAll('.lib-pane'), function (p) {
      p.classList.toggle('on', p.dataset.pane === tab);
    });
    render();
  }

  tabs.addEventListener('click', function (ev) {
    var b = ev.target.closest('.lib-tab');
    if (b) activate(b.dataset.tab);
  });

  function render() {
    // 抽屉没打开时不必重排列表，播放中每次切换曲目都能省一次 DOM 重建
    if (!drawer.classList.contains('open')) return;
    renderPlaylist();
    renderDownloads();
    renderHistory();
  }

  function open(tab) {
    drawer.classList.add('open');
    if (tab) activate(tab); else render();
    var lp = document.getElementById('lyricsPanel');
    if (lp) lp.classList.remove('open');
    var lt = document.getElementById('lyricsToggle');
    if (lt) lt.classList.remove('on');
  }

  function close() {
    drawer.classList.remove('open');
  }

  $id('libClose').onclick = close;

  // 点抽屉外的空白处也关掉。用 pointerdown 记下「这次触摸是不是从抽屉里开始的」：
  // 点列表项会触发重排，click 时目标节点已被替换，contains(target) 会误判成「点了外面」。
  var pressInside = false;
  document.addEventListener('pointerdown', function (ev) {
    pressInside = drawer.contains(ev.target);
  }, true);
  document.addEventListener('click', function (ev) {
    if (!drawer.classList.contains('open')) return;
    if (pressInside) return;
    if (ev.target.closest('.dl-fab')) return;
    close();
  });

  window.__utLib = { open: open, close: close, render: render, tab: function () { return curTab; } };

  // 首次进入就渲染一次，抽屉没打开时也是热的
  render();
  activate('playlist');
})();
