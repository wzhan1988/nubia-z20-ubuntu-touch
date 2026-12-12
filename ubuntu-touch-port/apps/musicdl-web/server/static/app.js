'use strict';

/* ------------------------------------------------------------------ */
/* state + refs                                                        */
/* ------------------------------------------------------------------ */
const $ = (s) => document.querySelector(s);
// 真机上播放走独立守护进程（见 audio-bridge.js）：应用退后台会被 SIGSTOP，
// 只有守护进程能继续出声。桌面浏览器里 createPlayer() 返回 null，用原生 <audio>。
const audio = (window.createPlayer && window.createPlayer()) || $('#audio');
const REMOTE_PLAYER = audio !== $('#audio');
window.__audio = audio;
const tracks = new Map();          // id -> track payload
let queue = [];                    // 播放顺序 = 播放列表 id 顺序
let currentToken = null;
let searchES = null;
let searchTimer = null;
let sources = [];

// 服务端「我的音乐库」的本地镜像
const lib = { playlist: [], downloads: [], history: [], state: {} };
let plIds = new Set();
let resume = null;                 // {id, position}：上次退出时没播完的曲目
let pendingAudioToken = null;      // 应用恢复时守护进程已切歌，等库加载后再对齐 UI
let queueSyncSig = '';             // 已同步给守护进程的队列指纹
let queueSyncSeq = 0;

/* ------------------------------------------------------------------ */
/* sources / chips                                                     */
/* ------------------------------------------------------------------ */
async function loadSources() {
  sources = await fetch('/api/sources').then(r => r.json());
  const wrap = $('#chips');
  wrap.innerHTML = '';
  sources.forEach(src => {
    const chip = document.createElement('button');
    chip.type = 'button';
    chip.className = 'chip' + (src.default ? ' on' : '');
    chip.dataset.id = src.id;
    chip.innerHTML = `<span class="dot"></span>${src.label}`;
    chip.onclick = () => {
      chip.classList.toggle('on');
      if (!document.querySelectorAll('.chip.on').length) chip.classList.add('on');
    };
    wrap.appendChild(chip);
  });
}
function activeSources() {
  return [...document.querySelectorAll('.chip.on')].map(c => c.dataset.id);
}

/* ------------------------------------------------------------------ */
/* search (real-time SSE stream)                                       */
/* ------------------------------------------------------------------ */
$('#searchForm').addEventListener('submit', (e) => { e.preventDefault(); runSearch(); });

function runSearch() {
  const q = $('#searchInput').value.trim();
  if (!q) return;
  if (searchES) { searchES.close(); searchES = null; }

  // 搜索结果不再是独立队列：队列始终跟播放列表走，搜索只负责把歌找出来
  const keep = currentToken ? tracks.get(currentToken) : null;
  tracks.clear();
  if (keep) tracks.set(keep.token, keep);
  lib.playlist.forEach(e => tracks.set(e.token, Object.assign({}, e, { inList: true })));
  lib.downloads.forEach(e => { if (!tracks.has(e.token)) tracks.set(e.token, e); });
  $('#results').innerHTML = '';
  $('#placeholder').hidden = true;
  $('#resultsHead').hidden = false;
  $('#searchBtn').disabled = true;

  const srcs = activeSources();
  const pending = new Set(srcs);
  let count = 0;
  let finished = false;
  setStatus(true, '搜索中…');

  // 搜索期间显示「已出几首 / 还在等几个源 / 已用几秒」，慢源不会让人以为卡死
  const startedAt = Date.now();
  clearInterval(searchTimer);
  searchTimer = setInterval(() => {
    if (!searchES) return;
    const secs = Math.round((Date.now() - startedAt) / 1000);
    const wait = pending.size ? ` · 等待 ${pending.size} 个音源（${secs}s）` : ` · ${secs}s`;
    setStatus(true, `已找到 ${count} 首${wait}`);
  }, 500);

  const url = `/api/search?q=${encodeURIComponent(q)}&sources=${srcs.join(',')}`;
  const es = new EventSource(url);
  searchES = es;

  es.addEventListener('result', (ev) => {
    const t = JSON.parse(ev.data);
    t.inList = plIds.has(t.token);
    tracks.set(t.token, t);
    addRow(t);
    count++;
  });
  es.addEventListener('source_start', () => {});
  es.addEventListener('source_done', (ev) => {
    const d = JSON.parse(ev.data);
    pending.delete(d.source);
  });
  es.addEventListener('source_error', (ev) => {
    const d = JSON.parse(ev.data);
    pending.delete(d.source);
  });
  es.addEventListener('done', () => {
    finished = true;
    clearInterval(searchTimer);
    es.close(); searchES = null;
    $('#searchBtn').disabled = false;
    if (count === 0) {
      $('#resultsHead').hidden = true;
      $('#placeholder').hidden = false;
      $('#placeholder').querySelector('h2').textContent = '没有找到结果';
      $('#placeholder').querySelector('p').textContent = '换个关键词，或在上方启用更多音乐源。';
      setStatus(false, '');
    } else {
      const secs = Math.round((Date.now() - startedAt) / 1000);
      setStatus(false, `共 ${count} 首 · ${secs}s`);
    }
  });
  es.onerror = () => {
    if (finished) return;
    clearInterval(searchTimer);
    es.close(); searchES = null;
    $('#searchBtn').disabled = false;
    setStatus(false, count ? `共 ${count} 首` : '');
    if (count === 0) toast('搜索连接中断，请重试');
  };
}

function setStatus(busy, text) {
  const el = $('#searchStatus');
  el.innerHTML = (busy ? '<span class="spin"></span>' : '') + (text || '');
}

/* ------------------------------------------------------------------ */
/* result rows                                                         */
/* ------------------------------------------------------------------ */
function addRow(t) {
  const li = document.createElement('li');
  li.className = 'row';
  li.dataset.token = t.token;
  const cover = t.cover_url
    ? `<img src="/api/cover/${t.token}" loading="lazy" onerror="this.style.display='none';this.nextElementSibling.style.display='grid'"><span class="ph" style="display:none">♪</span>`
    : `<span class="ph">♪</span>`;
  const dl = !!(t.downloaded || downloadedEntry(t));
  li.innerHTML = `
    <div class="r-cover">
      ${cover}
      <span class="eq"><i></i><i></i><i></i></span>
    </div>
    <div class="r-title">
      <div class="name">${esc(t.song_name)}</div>
      <div class="artist">${esc(t.singers)}</div>
    </div>
    <div class="r-album">${esc(t.album) || '—'}</div>
    <div class="r-dur">${esc(t.duration) || '—'}</div>
    <div class="r-size ${t.lossless ? 'lossless' : ''}">${esc(t.file_size) || '—'}</div>
    <div class="r-src"><span class="tag">${esc(t.source)}</span></div>
    <div class="r-act">
      <button class="a-play" title="播放">${ICON_PLAY}</button>
      <button class="a-add${t.inList ? ' on' : ''}" title="${t.inList ? '已在播放列表' : '加入播放列表'}">${ICON_ADD}</button>
      <button class="a-dl${dl ? ' on' : ''}" title="${dl ? '已下载' : '下载'}">${ICON_DL}</button>
    </div>`;
  li.querySelector('.a-play').onclick = (e) => { e.stopPropagation(); play(t.token); };
  li.querySelector('.a-add').onclick = (e) => {
    e.stopPropagation();
    if (plIds.has(t.token)) { openLibrary('playlist'); return; }
    addToPlaylist(t.token, false);
  };
  li.querySelector('.a-dl').onclick = (e) => {
    e.stopPropagation();
    if (t.downloaded || downloadedEntry(t)) { toast('已下载', t.song_name); return; }
    startDownload(t.token, e.currentTarget);
  };
  li.ondblclick = () => play(t.token);
  $('#results').appendChild(li);
}

const ICON_PLAY = `<svg viewBox="0 0 24 24" width="16" height="16"><path d="M8 5v14l11-7z" fill="currentColor"/></svg>`;
const ICON_DL = `<svg viewBox="0 0 24 24" width="16" height="16"><path d="M12 3v10m0 0l-4-4m4 4l4-4M5 19h14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
const ICON_ADD = `<svg viewBox="0 0 24 24" width="16" height="16"><path d="M12 5v14M5 12h14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>`;
const ICON_LIST = `<svg viewBox="0 0 24 24" width="22" height="22"><path d="M4 6h16M4 12h16M4 18h10" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>`;
const esc = (s) => (s || '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// 曲目展示信息：MPRIS 元数据（状态栏/线控看到的歌名、艺人、封面、时长）
function trackMeta(t) {
  if (!t) return {};
  return {
    title: t.song_name || '',
    artist: t.singers || '',
    album: t.album || '',
    duration: durSeconds(t.duration),
  };
}
function durSeconds(v) {
  if (typeof v === 'number' && v > 0) return v;
  const m = /(\d+):(\d+)(?::(\d+))?/.exec(v || '');
  if (!m) return 0;
  return m[3] ? (+m[1]) * 3600 + (+m[2]) * 60 + (+m[3]) : (+m[1]) * 60 + (+m[2]);
}

/* ------------------------------------------------------------------ */
/* library mirror                                                      */
/* ------------------------------------------------------------------ */
function songKey(name, artist) {
  const norm = (v) => String(v || '').replace(/\s+/g, ' ').trim().toLowerCase();
  return norm(name) + '\u0000' + norm(artist);
}

// 搜索结果的 token 每次都会变，判断「是否已下载」只能按歌名 + 艺人匹配下载历史
function downloadedEntry(t) {
  if (!t) return null;
  if (t.local) return t;
  const key = songKey(t.song_name, t.singers);
  return lib.downloads.find(e => songKey(e.song_name, e.singers) === key) || null;
}

function applyLibrary(snap) {
  if (!snap) return;
  lib.playlist = snap.playlist || [];
  lib.downloads = snap.downloads || [];
  lib.history = snap.history || [];
  lib.state = snap.state || {};
  plIds = new Set(lib.playlist.map(e => e.token));
  queue = lib.playlist.map(e => e.token);

  lib.playlist.concat(lib.downloads).forEach(e => {
    const prev = tracks.get(e.token) || {};
    tracks.set(e.token, Object.assign({}, prev, e, { inList: plIds.has(e.token) }));
  });

  markRows();
  if (window.__utLib && window.__utLib.render) window.__utLib.render();

  // 应用恢复时守护进程可能已经自动切歌，库/曲目加载完后对齐 UI
  if (REMOTE_PLAYER && pendingAudioToken && tracks.has(pendingAudioToken)) {
    const id = pendingAudioToken;
    pendingAudioToken = null;
    applyAudioToken(id);
  }
  syncDaemonQueue();
}

async function fetchLibrary() {
  try {
    const snap = await fetch('/api/library').then(r => r.json());
    applyLibrary(snap);
    return snap;
  } catch { return null; }
}

async function addToPlaylist(id, silent) {
  if (plIds.has(id)) return true;
  try {
    const r = await fetch('/api/playlist/add', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token: id })
    }).then(res => res.json());
    if (r.error) { if (!silent) toast(r.error); return false; }
    applyLibrary(r.library);
    if (r.added && !silent) toast('已加入播放列表', (tracks.get(id) || {}).song_name || '');
    return true;
  } catch {
    if (!silent) toast('加入播放列表失败');
    return false;
  }
}

async function removeFromPlaylist(id) {
  const r = await fetch('/api/playlist/remove', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: id })
  }).then(res => res.json());
  applyLibrary(r.library);
}

async function clearPlaylist() {
  const r = await fetch('/api/playlist/clear', { method: 'POST' }).then(res => res.json());
  applyLibrary(r.library);
  toast('播放列表已清空');
}

async function clearHistory() {
  const r = await fetch('/api/history/clear', { method: 'POST' }).then(res => res.json());
  applyLibrary(r.library);
}

async function removeDownload(id) {
  // 只从「下载历史」里去掉记录，本地文件保留 —— 一个点击就删文件太容易误伤，
  // 想彻底清理直接去文件管理器删。
  const r = await fetch('/api/downloads/remove', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: id })
  }).then(res => res.json());
  applyLibrary(r.library);
  toast('已从下载历史移除', '本地文件保留');
}

function markRows() {
  document.querySelectorAll('.row').forEach(r => {
    const t = tracks.get(r.dataset.token);
    if (!t) return;
    const addBtn = r.querySelector('.a-add');
    if (addBtn) {
      const has = plIds.has(r.dataset.token);
      addBtn.classList.toggle('on', has);
      addBtn.title = has ? '已在播放列表' : '加入播放列表';
    }
    const dlBtn = r.querySelector('.a-dl');
    if (dlBtn) {
      const dl = !!(t.downloaded || downloadedEntry(t));
      dlBtn.classList.toggle('on', dl);
      dlBtn.title = dl ? '已下载' : '下载';
    }
  });
}

/* ------------------------------------------------------------------ */
/* playback + Web Audio visualizer                                     */
/* ------------------------------------------------------------------ */
let audioCtx = null, analyser = null, srcNode = null, vizData = null, vizRAF = null;

function ensureAudioGraph() {
  // 频谱要 Web Audio 接 <audio> 的 MediaElementSource；守护进程代理不是
  // HTMLMediaElement，接不上就直接放弃（Suru 主题本来也把频谱隐藏了）。
  if (audioCtx || REMOTE_PLAYER) return;
  try {
    const AC = window.AudioContext || window.webkitAudioContext;
    audioCtx = new AC();
    srcNode = audioCtx.createMediaElementSource(audio);
    analyser = audioCtx.createAnalyser();
    analyser.fftSize = 128;
    analyser.smoothingTimeConstant = 0.8;
    srcNode.connect(analyser);
    analyser.connect(audioCtx.destination);
    vizData = new Uint8Array(analyser.frequencyBinCount);
    drawViz();
  } catch (e) {
    audioCtx = null; analyser = null;
  }
}

function setNowPlaying(t) {
  $('#player').dataset.empty = 'false';
  $('#npTitle').textContent = t.song_name || '未知曲目';
  $('#npArtist').textContent = t.singers || '';
  const cv = $('#npCover');
  cv.innerHTML = `<div class="np-cover-fallback">♪</div>`;
  if (t.cover_url) {
    const img = new Image();
    img.onload = () => { cv.innerHTML = ''; cv.appendChild(img); };
    img.src = `/api/cover/${t.token}`;
  }
  document.querySelectorAll('.row.playing').forEach(r => r.classList.remove('playing'));
  const row = document.querySelector(`.row[data-token="${t.token}"]`);
  if (row) row.classList.add('playing');
  if (window.__utLib && window.__utLib.render) window.__utLib.render();
}

/* ------------------------------------------------------------------ */
/* 播放：真机要先把远端曲目落成本地文件，再交给守护进程                    */
/* ------------------------------------------------------------------ */
let playSeq = 0;
// 这次会话里已知播不出来的曲目，以及连续失败次数（整列表都坏时不要空转）
const badTokens = new Set();
let failStreak = 0;
const MAX_FAIL_STREAK = 8;
let errSkipTimer = null;

// 一首歌放不出来时自动跳到下一首；整条列表都不行才停下来提示
function skipAfterFailure(failedId, reason) {
  if (failedId) badTokens.add(failedId);
  failStreak += 1;
  const alive = queue.filter(id => !badTokens.has(id));
  if (!alive.length || failStreak > MAX_FAIL_STREAK) {
    failStreak = 0;
    syncPlayIcon(false);
    toast('播放失败：' + (reason || '音频不可用'), '这个列表里的歌都播不了');
    return;
  }
  const n = queue.length;
  const i = failedId ? queue.indexOf(failedId) : -1;
  for (let k = 1; k <= n; k++) {
    const cand = queue[(Math.max(i, 0) + k) % n];
    if (cand && !badTokens.has(cand)) {
      toast('这首播不了，已跳到下一首', (tracks.get(cand) || {}).song_name || '');
      play(cand);
      return;
    }
  }
  syncPlayIcon(false);
}

async function prepareUri(token) {
  const r = await fetch(`/api/prepare/${encodeURIComponent(token)}`).then(res => res.json());
  if (r.state !== 'ok') throw new Error(r.message || '音频地址不可用');
  return r;
}

// 把整条播放列表一次性解析好同步给守护进程：锁屏/退后台后由它自动切下一首
async function syncDaemonQueue() {
  if (!REMOTE_PLAYER || !audio.setQueue) return;
  // 正在播放时以守护进程实际 token 为准（应用刚恢复、currentToken 还是旧值）
  let cur = currentToken || '';
  if (REMOTE_PLAYER && audio._token && !audio.paused) cur = audio._token;
  const ids = queue.slice();
  if (cur && ids.indexOf(cur) < 0) ids.unshift(cur);
  if (!ids.length) {
    // 播放列表被清空时要显式告诉守护进程，否则它还会按旧队列继续切歌
    if (queueSyncSig !== '|') {
      try { await audio.setQueue([], ''); queueSyncSig = '|'; } catch (e) { /* 忽略 */ }
    }
    return;
  }
  const sig = cur + '|' + ids.join(',');
  if (sig === queueSyncSig) return;
  const seq = ++queueSyncSeq;
  let items = [];
  try {
    const r = await fetch('/api/prepare_batch', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ tokens: ids })
    }).then(res => res.json());
    if (seq !== queueSyncSeq) return;
    items = (r.items || []).map(it => ({
      token: it.token, uri: it.uri, headers: it.headers || {},
      meta: trackMeta(tracks.get(it.token))   // 后台切歌时状态栏也能显示正确曲目
    }));
  } catch (e) {
    return;
  }
  if (!items.length) return;
  try {
    await audio.setQueue(items, cur);
    if (seq === queueSyncSeq) queueSyncSig = sig;
  } catch (e) { /* 守护进程没起来时忽略，下次播放会再试 */ }
}

async function play(token, opts) {
  const t = tracks.get(token);
  if (!t) return;
  const seq = ++playSeq;
  const seek = (opts && opts.seek) || 0;

  // 切歌先把上一首停掉：否则「准备好新地址」这段时间里，旧歌还在响，
  // 标题却已经换成了新歌，用户会以为点错了。
  // 放在更新 UI 之前：pause 会同步触发图标切回「播放」，之后再 syncPlayIcon(true)
  // 才不会被它拨回去。
  try { audio.pause(); } catch (e) { /* 忽略 */ }

  currentToken = token;
  resume = null;
  setNowPlaying(t);
  syncPlayIcon(true);
  loadLyrics(token);

  // 点开就唱的歌，自动进播放列表（这是「搜索后播放」的默认行为）
  if (!plIds.has(token)) addToPlaylist(token, false);

  if (!REMOTE_PLAYER) {
    audio.src = `/api/stream/${token}`;
    if (seek > 0.5) {
      audio.addEventListener('loadedmetadata', function once() {
        audio.removeEventListener('loadedmetadata', once);
        try { audio.currentTime = seek; } catch (e) { /* 忽略 */ }
      });
    }
    audio.play().catch(() => skipAfterFailure(token, '浏览器拒绝播放'));
    return;
  }

  try {
    const r = await prepareUri(token);
    if (seq !== playSeq) return;           // 用户已经点了别的歌
    audio.src = r.uri;
    audio._headers = r.headers || null;    // 代理专用：远端流要带 UA/Referer
    audio._startAt = seek;                 // 代理专用：第一次 play 的起播位置
    audio._token = token;                  // 代理专用：告诉守护进程当前曲目
    audio._metaInfo = trackMeta(t);         // 代理专用：状态栏/线控显示的曲目信息
    await audio.play();
    syncDaemonQueue();                     // 锁屏后由守护进程按队列自动切歌
  } catch (err) {
    if (err && err.message === 'cancelled') return;
    if (seq !== playSeq) return;
    syncPlayIcon(false);
    skipAfterFailure(token, (err && err.message) || '守护进程未启动');
  }
}

function step(dir) {
  if (!queue.length) return;
  const i = queue.indexOf(currentToken);
  if (i < 0) { play(queue[dir > 0 ? 0 : queue.length - 1]); return; }
  const n = queue.length;
  const j = (i + dir + n) % n;
  if (j === i && !audio.ended) return;
  play(queue[j]);
}

$('#playBtn').onclick = () => {
  if (!currentToken) {
    if (queue.length) play(queue[0]); // 从列表第一首开始
    else toast('播放列表还是空的');
    return;
  }
  if (!audio.src) {                       // 冷启动恢复态：还没挂音频
    const t = tracks.get(currentToken);
    if (t) setNowPlaying(t);              // 去掉「· 继续播放 0:11」这类临时后缀
    play(currentToken, { seek: resume ? resume.position : 0 });
    return;
  }
  if (audio.paused) {
    if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume();
    audio.play().catch(() => toast('无法播放该曲目'));
  } else {
    audio.pause();
  }
};
$('#prevBtn').onclick = () => step(-1);
$('#nextBtn').onclick = () => step(1);
audio.addEventListener('ended', () => {
  // 真机由守护进程按已同步的队列自动切歌；网页端再切一次会跳两首
  if (REMOTE_PLAYER) return;
  if (!queue.length) return;
  if (queue.length === 1) { play(queue[0]); return; }
  step(1);
});
audio.addEventListener('play', () => {
  syncPlayIcon(true);
  // 真的响起来了：清零失败计数，把它从「坏曲目」里放出来
  failStreak = 0;
  if (currentToken) badTokens.delete(currentToken);
  saveState(true);
  if (currentToken) recordHistory(currentToken);
});
audio.addEventListener('pause', () => {
  syncPlayIcon(false);
  saveState(true);
  if (REMOTE_PLAYER && audio._pausedBy === 'bluetooth') toast('蓝牙已断开，播放已暂停');
});

// 播放失败：网页端（原生 <audio>）自己跳；真机上守护进程会按它同步过去的队列
// 自动跳下一首（并通过 trackchange 通知我们），所以这里只做兜底，避免跳两首。
audio.addEventListener('error', (e) => {
  const msg = (e && e.message) || '音频不可用';
  if (!REMOTE_PLAYER) { skipAfterFailure(currentToken, msg); return; }
  const failed = currentToken;
  clearTimeout(errSkipTimer);
  errSkipTimer = setTimeout(() => {
    if (currentToken === failed && audio.paused) skipAfterFailure(failed, msg);
  }, 3000);
  toast('这首播不出来，正在跳下一首', msg);
});

// 守护进程在锁屏/后台自动切歌后，恢复时按它上报的 token 更新界面
audio.addEventListener('trackchange', (e) => {
  const id = (e && e.detail && e.detail.token) || (e && e.token) || '';
  if (!id) return;
  clearTimeout(errSkipTimer);   // 守护进程已经自己跳过去了，别让兜底再跳一次
  if (tracks.has(id)) applyAudioToken(id);
  else pendingAudioToken = id;   // 库还没加载完，等 applyLibrary 再对齐
});

function applyAudioToken(id) {
  if (!id || id === currentToken) return;
  const t = tracks.get(id);
  if (!t) return;
  currentToken = id;
  resume = null;
  setNowPlaying(t);
  syncPlayIcon(!audio.paused);
  loadLyrics(id);
  recordHistory(id);
  saveState(true);
  syncDaemonQueue();
}

function syncPlayIcon(playing) {
  // ut.css 里有 [hidden]{display:none!important}，行内 display 盖不住，必须切 hidden 属性。
  // 注意 <svg> 是 SVGElement，没有 HTMLElement 的 hidden 反射属性，
  // 只能 setAttribute/removeAttribute，否则它只是被挂了个 JS 属性、图形永远不显示。
  const show = (el, on) => {
    if (!el) return;
    if (on) el.removeAttribute('hidden'); else el.setAttribute('hidden', '');
  };
  show($('.ic-play'), !playing);
  show($('.ic-pause'), playing);
}

/* time + seek */
audio.addEventListener('loadedmetadata', () => { $('#durTime').textContent = fmt(audio.duration); });
let lastStateAt = 0;
audio.addEventListener('timeupdate', () => {
  const d = audio.duration || 0, c = audio.currentTime || 0;
  $('#curTime').textContent = fmt(c);
  const p = d ? (c / d) * 100 : 0;
  $('#seekFill').style.width = p + '%';
  $('#seekKnob').style.left = p + '%';
  syncLyric(c);
  if (currentToken && Date.now() - lastStateAt > 5000) {
    lastStateAt = Date.now();
    saveState(false);
  }
});
function fmt(s) { if (!isFinite(s)) return '0:00'; s = Math.floor(s); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; }

dragControl($('#seekTrack'), (ratio) => { if (audio.duration) audio.currentTime = ratio * audio.duration; });
const volFill = $('#volFill');
audio.volume = 0.75;
dragControl($('#volTrack'), (ratio) => { audio.volume = ratio; volFill.style.width = (ratio * 100) + '%'; saveState(false); });

function dragControl(track, onSet) {
  const handle = (e) => {
    const rect = track.getBoundingClientRect();
    const x = (e.touches ? e.touches[0].clientX : e.clientX) - rect.left;
    onSet(Math.min(1, Math.max(0, x / rect.width)));
  };
  let dragging = false;
  const down = (e) => { dragging = true; handle(e); e.preventDefault(); };
  track.addEventListener('mousedown', down);
  track.addEventListener('touchstart', down, { passive: false });
  window.addEventListener('mousemove', (e) => dragging && handle(e));
  window.addEventListener('touchmove', (e) => dragging && handle(e), { passive: false });
  window.addEventListener('mouseup', () => dragging = false);
  window.addEventListener('touchend', () => dragging = false);
}

/* ------------------------------------------------------------------ */
/* 持久化播放状态：当前曲目 / 进度 / 音量                                 */
/* ------------------------------------------------------------------ */
function saveState(force) {
  if (!currentToken) return;
  const body = JSON.stringify({
    current: currentToken,
    position: audio.currentTime || 0,
    volume: audio.volume
  });
  if (force && navigator.sendBeacon) {
    try {
      navigator.sendBeacon('/api/state',
        new Blob([body], { type: 'application/json' }));
      return;
    } catch (e) { /* 落回 fetch */ }
  }
  fetch('/api/state', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body, keepalive: true
  }).catch(() => {});
}

function recordHistory(id) {
  fetch('/api/history/record', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: id })
  }).then(r => r.json()).then(() => fetchLibrary()).catch(() => {});
}

/* visualizer */
function drawViz() {
  const canvas = $('#viz'), ctx = canvas.getContext('2d');
  const dpr = window.devicePixelRatio || 1;
  const W = canvas.width = 220 * dpr, H = canvas.height = 44 * dpr;
  const render = () => {
    vizRAF = requestAnimationFrame(render);
    ctx.clearRect(0, 0, W, H);
    const bars = 40;
    let data;
    if (analyser && !audio.paused) { analyser.getByteFrequencyData(vizData); data = vizData; }
    const grad = ctx.createLinearGradient(0, 0, W, 0);
    grad.addColorStop(0, '#FFB46B'); grad.addColorStop(1, '#FF6B9D');
    ctx.fillStyle = grad;
    const gap = 2 * dpr, bw = (W - gap * (bars - 1)) / bars;
    for (let i = 0; i < bars; i++) {
      let v;
      if (data) { v = (data[Math.floor(i * data.length / bars)] / 255); }
      else { v = 0.06 + 0.04 * Math.abs(Math.sin(Date.now() / 600 + i)); }
      const bh = Math.max(2 * dpr, v * H);
      const x = i * (bw + gap), y = (H - bh) / 2;
      const r = Math.min(bw / 2, 2 * dpr);
      roundRect(ctx, x, y, bw, bh, r); ctx.fill();
    }
  };
  render();
}
function roundRect(ctx, x, y, w, h, r) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

/* ------------------------------------------------------------------ */
/* lyrics (synced LRC)                                                 */
/* ------------------------------------------------------------------ */
let lyricLines = [];   // {t, text}
let lyricActive = -1;

async function loadLyrics(token) {
  lyricLines = []; lyricActive = -1;
  const scroll = $('#lyricsScroll');
  if (!scroll) return;
  scroll.innerHTML = '<div class="empty">加载歌词…</div>';
  try {
    const { lyric } = await fetch(`/api/lyric/${token}`).then(r => r.json());
    lyricLines = parseLRC(lyric);
    if (!lyricLines.length) { scroll.innerHTML = '<div class="empty">暂无歌词</div>'; return; }
    scroll.innerHTML = '';
    lyricLines.forEach((l, i) => {
      const d = document.createElement('div');
      d.className = 'lr'; d.dataset.i = i; d.textContent = l.text;
      d.onclick = () => { if (audio.duration) audio.currentTime = l.t; };
      scroll.appendChild(d);
    });
  } catch { scroll.innerHTML = '<div class="empty">暂无歌词</div>'; }
}
function parseLRC(text) {
  if (!text) return [];
  const out = [];
  for (const line of text.split('\n')) {
    const times = [...line.matchAll(/\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]/g)];
    const content = line.replace(/\[[^\]]*\]/g, '').trim();
    if (!content) continue;
    for (const m of times) {
      const t = (+m[1]) * 60 + (+m[2]) + (m[3] ? (+('0.' + m[3])) : 0);
      out.push({ t, text: content });
    }
  }
  return out.sort((a, b) => a.t - b.t);
}
function syncLyric(c) {
  if (!lyricLines.length) return;
  let idx = -1;
  for (let i = 0; i < lyricLines.length; i++) { if (lyricLines[i].t <= c + 0.2) idx = i; else break; }
  if (idx === lyricActive) return;
  lyricActive = idx;
  const scroll = $('#lyricsScroll');
  if (!scroll) return;
  scroll.querySelectorAll('.lr.active').forEach(e => e.classList.remove('active'));
  const el = scroll.querySelector(`.lr[data-i="${idx}"]`);
  if (el) {
    el.classList.add('active');
    // 歌词已整合进播放页：播放页展开时才需要跟随滚动
    const npView = document.getElementById('ut-np');
    if (npView && npView.classList.contains('open')) {
      const top = el.offsetTop - scroll.clientHeight / 2 + el.clientHeight / 2;
      scroll.scrollTo({ top, behavior: 'smooth' });
    }
  }
}

/* ------------------------------------------------------------------ */
/* downloads                                                           */
/* ------------------------------------------------------------------ */
let dlCount = 0;
const fab = document.createElement('button');
fab.className = 'dl-fab';
fab.title = '我的音乐库';
fab.innerHTML = `${ICON_LIST}<span class="badge">0</span>`;
fab.onclick = () => openLibrary();
document.body.appendChild(fab);

async function startDownload(token, btn) {
  const t = tracks.get(token);
  if (!t) return;
  if (t.downloaded || downloadedEntry(t)) {
    if (btn) { btn.classList.add('on'); btn.title = '已下载'; }
    toast('已下载', t.song_name);
    return;
  }
  if (btn) btn.classList.add('busy');
  try {
    const res = await fetch('/api/download', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token })
    }).then(r => r.json());
    if (res.error) { toast(res.error); if (btn) btn.classList.remove('busy'); return; }
    if (res.already === 'downloaded') {
      t.downloaded = true;
      if (btn) { btn.classList.remove('busy'); btn.classList.add('on'); btn.title = '已下载'; }
      toast('已下载', t.song_name);
      fetchLibrary();
      return;
    }
    if (res.already === 'downloading') {
      if (btn) btn.classList.remove('busy');
      toast('正在下载中', t.song_name);
      return;
    }
    const item = addDlItem(t);
    trackDownload(res.download_id, item, btn, t);
  } catch {
    toast('下载启动失败'); if (btn) btn.classList.remove('busy');
  }
}

function addDlItem(t) {
  const list = $('#dlList');
  const li = document.createElement('li');
  li.className = 'dl-item';
  li.innerHTML = `
    <div class="dl-name">${esc(t.song_name)} · ${esc(t.singers)}</div>
    <div class="dl-bar"><i></i></div>
    <div class="dl-stat"><span class="prog">准备中…</span><span class="s"></span></div>`;
  list.prepend(li);
  dlCount++; fab.classList.add('has'); fab.querySelector('.badge').textContent = dlCount;
  return li;
}

function trackDownload(id, item, btn, t) {
  const es = new EventSource(`/api/download/${id}/progress`);
  es.addEventListener('progress', (ev) => {
    const d = JSON.parse(ev.data);
    const bar = item.querySelector('.dl-bar i');
    const prog = item.querySelector('.prog');
    const s = item.querySelector('.s');
    if (d.status === 'error') {
      item.classList.add('error'); prog.textContent = '失败';
      s.textContent = (d.message || '').slice(0, 24);
      es.close(); if (btn) btn.classList.remove('busy'); return;
    }
    const total = d.total || 0, done = d.downloaded || 0;
    const pct = total ? Math.min(100, done / total * 100) : 0;
    bar.style.width = (total ? pct : 8) + '%';
    prog.textContent = mb(done) + (total ? ' / ' + mb(total) : '');
    if (d.status === 'downloading' && d.speed) s.textContent = mb(d.speed) + '/s';
    if (d.status === 'done') {
      item.classList.add('done');
      bar.style.width = '100%';
      prog.textContent = mb(d.total || done);
      s.textContent = '完成';
      const where = shortPath(d.path || '');
      // 文件已经落在本地目录，把位置明确写出来，点击可复制
      if (where) {
        const p = document.createElement('div');
        p.className = 'dl-path';
        p.textContent = where;
        p.title = '点击复制路径';
        p.onclick = () => {
          if (copyText(d.path || where)) toast('路径已复制', where);
          else toast('路径', where);
        };
        item.appendChild(p);
      }
      es.close(); if (btn) btn.classList.remove('busy');
      if (dlCount > 0) { dlCount--; fab.querySelector('.badge').textContent = dlCount; if (!dlCount) fab.classList.remove('has'); }
      const dir = (d.path || '').replace(/\/[^/]+$/, '');
      toast('已保存 ' + (d.name || ''), dir ? shortPath(dir) : '已保存到本地');
      // 同一首歌（可能来自不同音源）都标记为已下载，避免再次点下载
      if (t) {
        const key = songKey(t.song_name, t.singers);
        tracks.forEach(x => { if (songKey(x.song_name, x.singers) === key) x.downloaded = true; });
        markRows();
      }
      // 下载完成即写进「下载历史」，之后可以直接本地播放
      fetchLibrary();
      setTimeout(() => { if (item.isConnected) item.remove(); }, 1200);
    }
  });
  es.onerror = () => { es.close(); if (btn) btn.classList.remove('busy'); };
}
function mb(b) { return (b / 1048576).toFixed(1) + 'MB'; }

/* ------------------------------------------------------------------ */
/* misc                                                                */
/* ------------------------------------------------------------------ */
let toastTimer = null;
function toast(msg, sub) {
  const el = $('#toast');
  if (sub) {
    el.innerHTML = '<b>' + esc(msg) + '</b><span>' + esc(sub) + '</span>';
  } else {
    el.textContent = msg;
  }
  el.classList.toggle('with-sub', !!sub);
  el.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove('show'), sub ? 5200 : 2600);
}

/* 把 ~/Music/... 这种路径缩短，窄屏也能看全 */
function shortPath(p) {
  if (!p) return '';
  let s = String(p).replace(/^\/home\/[^/]+/, '~');
  if (s.length <= 40) return s;
  const parts = s.split('/');
  const file = parts.pop();
  return parts.slice(0, 2).join('/') + '/…/' + file;
}

function copyText(t) {
  const ta = document.createElement('textarea');
  ta.value = t;
  ta.style.cssText = 'position:fixed;opacity:0;left:-9999px';
  document.body.appendChild(ta);
  ta.select();
  let ok = false;
  try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
  ta.remove();
  return ok;
}
document.addEventListener('keydown', (e) => {
  if (e.target.tagName === 'INPUT') return;
  if (e.code === 'Space') { e.preventDefault(); $('#playBtn').click(); }
  if (e.code === 'ArrowRight' && e.altKey) step(1);
  if (e.code === 'ArrowLeft' && e.altKey) step(-1);
});

/* 界面是整屏应用，不该被缩放：viewport 里已经写了 user-scalable=no，
   这里再拦双指手势与 Ctrl+滚轮，防止 QtWebEngine 把整页放大后布局错位。 */
(function blockZoom() {
  const stopMultiTouch = (e) => {
    if (e.touches && e.touches.length > 1) e.preventDefault();
  };
  document.addEventListener('touchstart', stopMultiTouch, { passive: false });
  document.addEventListener('touchmove', stopMultiTouch, { passive: false });
  document.addEventListener('gesturestart', (e) => e.preventDefault());
  document.addEventListener('wheel', (e) => {
    if (e.ctrlKey) e.preventDefault();
  }, { passive: false });
})();
window.addEventListener('pagehide', () => saveState(true));

/* ------------------------------------------------------------------ */
/* 对外接口：库抽屉（ut-lib.js）用这些                                    */
/* ------------------------------------------------------------------ */
function openLibrary(tab) {
  if (window.__utLib && window.__utLib.open) window.__utLib.open(tab);
}
function closeLibrary() {
  if (window.__utLib && window.__utLib.close) window.__utLib.close();
}

window.MDL = {
  $, audio, tracks, lib, play, toast, esc, shortPath,
  applyLibrary, fetchLibrary, addToPlaylist, removeFromPlaylist,
  clearPlaylist, clearHistory, removeDownload, openLibrary,
  isCurrent: (id) => id === currentToken,
  currentId: () => currentToken,
  queueIds: () => queue.slice(),
  plIds: () => plIds
};

/* ------------------------------------------------------------------ */
/* boot                                                                */
/* ------------------------------------------------------------------ */
(async function boot() {
  await fetchLibrary();

  const st = lib.state || {};
  if (st.volume !== undefined && st.volume !== null) {
    audio.volume = Math.min(1, Math.max(0, Number(st.volume) || 0));
    volFill.style.width = (audio.volume * 100) + '%';
  }
  if (st.current && tracks.get(st.current)) {
    const t = tracks.get(st.current);
    const pos = Number(st.position) || 0;
    currentToken = st.current;
    resume = { id: st.current, position: pos };
    setNowPlaying(t);
    $('#npArtist').textContent = (t.singers || '') + (pos > 1 ? ' · 继续播放 ' + fmt(pos) : '');
    syncPlayIcon(false);
    loadLyrics(st.current).then(() => { if (pos > 1) syncLyric(pos); });
  }

  // 应用被挂起期间守护进程可能已经自动播到下一首，恢复后以守护进程为准
  if (REMOTE_PLAYER && audio._token && !audio.paused && tracks.has(audio._token)) {
    applyAudioToken(audio._token);
  }
  // 第一次 /status 回来后再对齐一次队列下标（启动时 syncDaemonQueue 可能还没拿到 token）
  if (REMOTE_PLAYER) setTimeout(syncDaemonQueue, 900);

  loadSources();
})();
