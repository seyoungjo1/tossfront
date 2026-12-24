/* 토스 프론트 일정판 — 회사 일정(dswcal CustomEventList.json, Firebase 등)을 읽어
 * 지금/다음 일정 · 오늘 자리 비움 · 오늘 일정 · 월 달력(일정 막대)으로 보여 준다.
 * 일정마다 QR(VEVENT / 구글 캘린더 링크)을 띄워 휴대폰으로 찍으면 내 캘린더에 저장된다.
 * 설정은 이 기기 localStorage 에만 둔다. 주소 뒤 ?data=<JSON 주소> 로도 줄 수 있다.
 */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var KEY_SET = 'tfcal.settings', KEY_CACHE = 'tfcal.cache';
  var APP = window.TFApp || null;                     // APK 안에서 열렸으면 안드로이드 쪽 기능(밝기·설정 화면)을 쓴다
  if (APP) document.documentElement.classList.add('app');
  var DOW = ['일', '월', '화', '수', '목', '금', '토'];
  var AWAY_CATS = { '휴가': 1, '출장': 1, '교육': 1 };
  var DEFAULTS = {
    url: '',                       // 비우면 예시 데이터(sample/CustomEventList.json)
    map: { title: '', start: '', end: '', location: '' },
    refreshMin: 5,
    place: '오산시', lat: 37.1499, lon: 127.0771,
    theme: 'light',                // light | dark
    layout: 'auto',                // auto | port | land
    dimFrom: 19, dimTo: 7,         // 절전: 이 시간 사이에는 밝기를 최소로 · 검은 화면에 흐린 시계 (같으면 끔)
    me: '조세영',                  // 오늘 일정에 휴가(이름…) · 출장(이름…) 이 있으면 '휴가중입니다' · '출장중입니다'
    corner: 20,                    // 화면 모서리 둥글기 (px) — 토스 프론트 1세대 유리 테두리와 동심이 되는 값 (사진 실측)
  };

  // ── 설정 ──
  function loadSettings() {
    var s = {};
    try { s = JSON.parse(localStorage.getItem(KEY_SET) || '{}') || {}; } catch (e) { s = {}; }
    var out = Object.assign({}, DEFAULTS, s);
    out.map = Object.assign({}, DEFAULTS.map, s.map || {});
    if (s.corner === 32) out.corner = 20;                                         // 예전 기본값(32)은 너무 커서 새 기본값으로
    if (s.dimFrom === 22 && s.dimTo === 6) { out.dimFrom = 19; out.dimTo = 7; }   // 예전 기본값(22~6시)이면 새 기본값으로
    var q = new URLSearchParams(location.search);
    if (q.get('data')) out.url = q.get('data');
    if (q.get('layout')) out.layout = q.get('layout');
    if (q.get('theme')) out.theme = q.get('theme');
    return out;
  }
  function saveSettings(s) { localStorage.setItem(KEY_SET, JSON.stringify(s)); }
  var S = loadSettings();

  // ── 날짜 도우미 ──
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function ymd(d) { return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); }
  function dayStart(d) { return new Date(d.getFullYear(), d.getMonth(), d.getDate()); }
  function addDays(d, n) { return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n); }
  function hm(d) { return pad(d.getHours()) + ':' + pad(d.getMinutes()); }
  function md(d) { return (d.getMonth() + 1) + '/' + d.getDate() + '(' + DOW[d.getDay()] + ')'; }
  function sameDay(a, b) { return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate(); }
  function dayDiff(a, b) { return Math.round((dayStart(b) - dayStart(a)) / 864e5); }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function holiday(d) { return (window.HOLIDAYS || {})[ymd(d)] || ''; }
  function dur(ms) {
    var m = Math.max(1, Math.round(ms / 60000));
    if (m >= 1440) return Math.round(m / 1440) + '일';
    if (m < 60) return m + '분';
    var h = Math.floor(m / 60), r = m % 60;
    return h + '시간' + (r ? ' ' + r + '분' : '');
  }

  /** 일정이 실제로 차지하는 [시작, 끝) — 종일 일정의 끝이 같은 날이거나 없으면 그날 하루 */
  function span(e) {
    if (e.allDay) {
      var s = dayStart(e.start), en = e.end ? e.end : null;
      if (!en || en <= s) en = addDays(s, 1);
      else if (en.getHours() || en.getMinutes()) en = addDays(dayStart(en), 1);
      else if (sameDay(en, s)) en = addDays(s, 1);
      return [s, en];
    }
    var end = e.end && e.end > e.start ? e.end : new Date(e.start.getTime() + 3600000);   // 끝 시각이 없으면 1시간으로 본다
    return [e.start, end];
  }
  function eventsOn(day) {
    var a = dayStart(day), b = addDays(a, 1);
    return EVENTS.filter(function (e) { var sp = span(e); return sp[0] < b && sp[1] > a; });
  }
  function byDay(a, b) { return (b.allDay - a.allDay) || (a.start - b.start) || a.title.localeCompare(b.title); }
  function whenText(e) {
    var sp = span(e);
    if (e.allDay) { var last = addDays(sp[1], -1); return md(sp[0]) + (sameDay(last, sp[0]) ? '' : ' ~ ' + md(last)) + ' · 종일'; }
    return md(e.start) + ' ' + hm(e.start) + (e.end && e.end > e.start ? ' ~ ' + (sameDay(e.start, e.end) ? '' : md(e.end) + ' ') + hm(e.end) : '');
  }
  // 작성자 칸은 '등록한 사람' 이지 일정의 주인공이 아니다 (대신 등록하는 일이 많다) → '등록 이름' 으로 보여 준다
  function who(e) { return ''; }                     // 작성자(등록한 사람)는 화면에 보이지 않는다 — 이름 알아보기(learnNames)에만 쓴다

  // ── 판 고르기 · 맞추기 ──
  var shift = [0, 0], W = 800, H = 1280;
  function fit() {
    var w = innerWidth, h = innerHeight;
    var land = S.layout === 'land' || (S.layout !== 'port' && w > h);
    document.body.classList.toggle('land', land); document.body.classList.toggle('port', !land);
    W = land ? 1280 : 800; H = land ? 800 : 1280;
    var k = Math.min(w / W, h / H), st = $('stage');
    st.style.transform = 'translate(' + ((w - W * k) / 2 + shift[0]) + 'px,' + ((h - H * k) / 2 + shift[1]) + 'px) scale(' + k + ')';
    var fsx = $('fsStage');
    if (fsx) { fsx.style.width = W + 'px'; fsx.style.height = H + 'px'; fsx.style.transform = 'translate(' + (w - W * k) / 2 + 'px,' + (h - H * k) / 2 + 'px) scale(' + k + ')'; }
  }
  var resizeT = 0;
  addEventListener('resize', function () { clearTimeout(resizeT); resizeT = setTimeout(function () { var was = W; fit(); if (W !== was) render(); else renderMonth(); }, 100); });
  setInterval(function () { shift = [Math.round(Math.random() * 6 - 3), Math.round(Math.random() * 6 - 3)]; fit(); }, 600000);   // 잔상 막기

  // ── 시계 ──
  var lastDay = '', lastMin = -1;
  function tick() {
    var now = new Date();
    $('time').textContent = hm(now);
    if (!$('fs').hidden) $('fsTime').textContent = hm(now);
    if (document.hidden) lastTouch = Date.now();     // 일정판이 안 보이는 동안(다른 앱)은 자동 잠금 시간을 세지 않는다
    else if (lockOn() && unlocked && Date.now() - lastTouch >= Math.max(1, +L.min || 5) * 60000) { closeSheet(); relock(); }   // 일정판에서 N분 동안 안 만지면 잠금
    if (lockOn() && now.getSeconds() === 0 || document.body.classList.contains('locked') !== isLocked()) syncLock();
    else if (peekUntil && Date.now() >= peekUntil) { peekUntil = 0; renderBanner(); }
    var h = now.getHours(), f = +S.dimFrom, t = +S.dimTo;
    var night = f !== t && (f < t ? h >= f && h < t : h >= f || h < t);
    sleepTick(now, night && Date.now() > wakeUntil);
    // 하루 한 번 새벽 4시에 새로 불러온다 (오래 켜 둔 화면의 메모리 정리 · 앱 파일 갱신)
    if (h === 4 && now.getMinutes() === 0 && performance.now() > 3600000 && $('sheet').hidden) { location.reload(); return; }
    if (ymd(now) !== lastDay) {
      lastDay = ymd(now); viewMonth = new Date(now.getFullYear(), now.getMonth(), 1); selDay = dayStart(now); render();
    } else if (now.getMinutes() !== lastMin) { if (S.theme === 'auto') applyTheme(); renderBanner(); renderHero(); renderToday(); }
    lastMin = now.getMinutes();
  }
  function renderHead() {
    var now = new Date(), hol = holiday(now);
    $('dDate').textContent = (now.getMonth() + 1) + '월 ' + now.getDate() + '일 ' + DOW[now.getDay()] + '요일';
    var sub = hol ? '<span class="hol">' + esc(hol) + '</span>' : '';
    if (!hol) {                                   // 다음 공휴일까지
      for (var i = 1; i <= 30; i++) { var d = addDays(now, i), n = holiday(d); if (n) { sub = esc(n) + '까지 ' + i + '일'; break; } }
    }
    $('dSub').innerHTML = sub;
  }

  // ── 일정 받기 ──
  // PC 의 dswcal(0.6.0~)이 calendarMeta 에 {hash, updatedAt, checkedAt} 을 함께 올리면
  // 1분마다 그 작은 것(몇십 바이트)만 보고, hash 가 바뀌었을 때만 큰 데이터를 받는다.
  // Meta 가 없으면 설정한 간격(기본 5분)마다 통째로 받는다. 받기에 실패하면 마지막으로 받은 것을 계속 보여 준다.
  var EVENTS = [], COLUMNS = [], lastOk = 0, lastErr = '', usingSample = false;
  var dataHash = '', srcUpdated = 0, srcChecked = 0, metaMode = null, metaTried = 0, lastFull = 0, pollT = 0;
  // 주소 두 가지:
  //  · 일정판 주소(끝이 .json 이 아님, dswcal 이 올리는 곳): <주소>/calendar/v.json · /calendarMeta/v.json · /memo/v.json
  //  · JSON 파일 주소(끝이 .json): 그 파일 · 옆의 …Meta.json (메모 없음)
  // 보드 이름만 넣으면(예: k3f9x2m7q8ab) 일정판 전용 Firebase 프로젝트의 tossfront/<보드 이름> 으로 본다
  var DEFAULT_DB = 'https://calandar-80762-default-rtdb.asia-southeast1.firebasedatabase.app';
  function boardBase() {
    var u = (S.url || '').trim();
    if (!u || /\.json(\?|$)/.test(u)) return '';
    if (!/^https?:\/\//i.test(u)) return DEFAULT_DB + '/' + (u.indexOf('/') >= 0 ? u.replace(/^\/+|\/+$/g, '') : 'tossfront/' + u);
    return u.replace(/\/+$/, '');
  }
  function dataUrl() { var b = boardBase(); return b ? b + '/calendar/v.json' : S.url; }
  function metaUrl() { var b = boardBase(); return b ? b + '/calendarMeta/v.json' : (/\.json(\?|$)/.test(S.url) ? S.url.replace(/\.json(\?|$)/, 'Meta.json$1') : ''); }
  function memoUrl() { var b = boardBase(); return b ? b + '/memo/v.json' : ''; }
  function bust(u) { return u + (u.indexOf('?') >= 0 ? '&' : '?') + '_t=' + Date.now(); }
  function applyData(text) {
    var obj = text;
    try { obj = JSON.parse(String(text).replace(/^\uFEFF/, '')); } catch (e) { /* 글자 그대로 넘긴다 */ }
    if (obj && typeof obj === 'object' && !Array.isArray(obj)) {
      if (obj.hash) dataHash = String(obj.hash);
      if (obj.updatedAt) srcUpdated = +obj.updatedAt;
    }
    var r = window.Domino.normalize(obj, S.map); CAL_EVENTS = r.events; COLUMNS = r.columns;
    mergeEvents();
    applyHolidays(obj && typeof obj === 'object' ? obj.holidays : null);
  }
  /* 그룹웨어 일정(CAL_EVENTS) + 등록 사이트에서 넣은 일정(MANUAL_EVENTS) */
  var CAL_EVENTS = [], MANUAL_EVENTS = [];
  function mergeEvents() {
    EVENTS = CAL_EVENTS.concat(MANUAL_EVENTS).sort(function (a, b) { return (a.start - b.start) || a.title.localeCompare(b.title); });
    learnNames(EVENTS);
  }
  /* 등록 사이트(calendar/admin)의 일정: {id, title, date, endDate?, allDay, start?, end?, location?} */
  function manualToEvents(items) {
    var out = [];
    (items || []).forEach(function (it, i) {
      if (!it || !it.title || !/^\d{4}-\d{2}-\d{2}$/.test(it.date || '')) return;
      var d = it.date.split('-').map(Number), ed = /^\d{4}-\d{2}-\d{2}$/.test(it.endDate || '') ? it.endDate.split('-').map(Number) : d;
      var allDay = it.allDay !== false || !it.start, st, en;
      if (allDay) { st = new Date(d[0], d[1] - 1, d[2]); en = new Date(ed[0], ed[1] - 1, ed[2] + 1); }
      else {
        var a = String(it.start).split(':').map(Number), b = String(it.end || it.start).split(':').map(Number);
        st = new Date(d[0], d[1] - 1, d[2], a[0], a[1] || 0); en = new Date(ed[0], ed[1] - 1, ed[2], b[0], b[1] || 0);
        if (en <= st) en = new Date(st.getTime() + 3600000);
      }
      var cat = window.Domino.catOf ? window.Domino.catOf(it.title) : { k: '기타', c: '#3182f6' };
      out.push({ id: 'm:' + (it.id || i), title: String(it.title), start: st, end: en, allDay: allDay, location: String(it.location || ''),
        people: [], cat: cat.k, color: cat.c, cols: {}, manual: true });
    });
    return out;
  }
  /* 공휴일: PC(dswcal)가 공식 API(한국천문연구원 특일 정보)에서 받아 일정과 함께 보낸 해는 그것으로 통째로 바꾸고,
     그 밖의 해는 앱에 들어 있는 표(holidays.js)를 쓴다 */
  var BUILTIN_HOL = Object.assign({}, window.HOLIDAYS || {}), HOL_SRC = { years: [] };
  function applyHolidays(h) {
    if (!h || !h.days || !h.years || !h.years.length) return;
    var out = {}, years = h.years.map(String);
    Object.keys(BUILTIN_HOL).forEach(function (k) { if (years.indexOf(k.slice(0, 4)) < 0) out[k] = BUILTIN_HOL[k]; });
    Object.keys(h.days).forEach(function (k) { if (/^\d{4}-\d{2}-\d{2}$/.test(k)) out[k] = String(h.days[k]); });
    window.HOLIDAYS = out; HOL_SRC = { years: years };
  }
  function loadCache() {
    try {
      var c = JSON.parse(localStorage.getItem(KEY_CACHE) || 'null');
      if (c && c.url === S.url && c.text) { applyData(c.text); lastOk = c.at; return true; }
    } catch (e) { /* 캐시가 깨졌으면 무시 */ }
    return false;
  }
  // ── PC 직접 연결 (랜 케이블) — APK 가 받아 둔 것을 읽는다. 일정판 주소(Firebase)가 비어 있을 때 쓴다 ──
  var lanMode = false;
  function lanText(name) { try { return APP && APP.lanGet ? APP.lanGet(name) : null; } catch (e) { return null; } }
  function lanInfo() { try { return APP && APP.lanInfo ? JSON.parse(APP.lanInfo()) : {}; } catch (e) { return {}; } }
  function applyLan() {
    if (S.url) return false;
    var t = lanText('calendar');
    if (!t) return false;
    usingSample = false; lanMode = true; lastErr = '';
    applyData(t);
    lastOk = srcUpdated || Date.now();
    return true;
  }
  function said() {
    if (said.done) return;
    said.done = 1;
    console.log('TFCAL_READY events=' + EVENTS.length + ' app=' + !!APP + ' lan=' + lanMode + ' layout=' + (document.body.classList.contains('port') ? 'port' : 'land') + (lastErr ? ' err=' + lastErr : ''));
  }
  function fetchFull() {
    if (applyLan()) { render(); said(); return Promise.resolve(); }
    usingSample = !S.url;
    var url = S.url ? bust(dataUrl()) : 'sample/CustomEventList.json';
    return fetch(url, { cache: 'no-store' }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.text();
    }).then(function (text) {
      if (!text || text === 'null') throw new Error('그 주소에 데이터가 없습니다');
      applyData(text); lastOk = lastFull = Date.now(); lastErr = '';
      if (S.url) { try { localStorage.setItem(KEY_CACHE, JSON.stringify({ url: S.url, at: lastOk, text: text })); } catch (e) { /* 용량 초과 */ } }
    }).catch(function (e) {
      lastErr = e && e.message ? e.message : String(e);
      if (!EVENTS.length) loadCache();
    }).then(function () { render(); said(); });
  }
  /* Meta 를 보고 필요할 때만 큰 데이터를 받는다. 돌려주는 값: Meta 를 쓸 수 있으면 true */
  function checkMeta() {
    var mu = metaUrl();
    metaTried = Date.now();
    if (!mu) return Promise.resolve(false);
    return fetch(bust(mu), { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (m) {
      if (!m || !m.hash) { metaMode = false; return false; }
      metaMode = true; srcChecked = +m.checkedAt || srcChecked;
      if (String(m.hash) !== dataHash || Date.now() - lastFull > 3600000) return fetchFull().then(function () { return true; });
      lastOk = Date.now(); lastErr = ''; status();
      return true;
    }).catch(function (e) {
      lastErr = e && e.message ? e.message : String(e); status();
      return metaMode === true;                         // 이미 Meta 를 쓰던 중이면 다음 분에 다시
    });
  }
  // ── 메모 (dswcal 의 memo.bat 에서 보낸 것) ──
  var MEMOS = [], SAMPLE_MEMOS = [
    { text: '오늘 15시 HACCP 교육 — 3층 강당\n외부 강사 방문', color: 'purple' },
    { text: '금요일 점심 구내식당 휴무', color: 'orange' },
    { text: 'PC 의 memo.bat 으로 쓴 메모가 여기에 나옵니다', color: 'gray' },
  ];
  function fetchMemo() {
    var mu = memoUrl();
    if (!mu) {
      var lt = S.url ? null : lanText('memo'), v = null;
      try { v = lt ? JSON.parse(lt) : null; } catch (e) { v = null; }
      MEMOS = v && Array.isArray(v.items) ? v.items : lanMode || S.url ? [] : SAMPLE_MEMOS;
      renderMemo(); return Promise.resolve();
    }
    return fetch(bust(mu), { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (v) {
      var it = v && v.items;
      MEMOS = Array.isArray(it) ? it : it && typeof it === 'object' ? Object.keys(it).map(function (k) { return it[k]; }) : [];
      // 등록 사이트가 메모 자리에 함께 둔 일정(규칙에 manual 자리가 없을 때)
      var ev = v && v.events;
      MEMO_EVENTS = Array.isArray(ev) ? ev : ev && typeof ev === 'object' ? Object.keys(ev).map(function (k) { return ev[k]; }) : [];
      applyManual();
      try { localStorage.setItem('tfcal.memo', JSON.stringify({ url: S.url, items: MEMOS })); } catch (e) { /* 무시 */ }
      renderMemo();
    }).catch(function () {
      if (!MEMOS.length) { try { var c = JSON.parse(localStorage.getItem('tfcal.memo') || 'null'); if (c && c.url === S.url) MEMOS = c.items || []; } catch (e) { /* 무시 */ } }
      renderMemo();
    });
  }
  var MANUAL_ITEMS = [], MEMO_EVENTS = [];
  /* 직접 넣은 일정 = manual 자리 + 메모 자리에 함께 둔 것 (같은 id 는 하나만) */
  function applyManual() {
    var seen = {}, all = MANUAL_ITEMS.concat(MEMO_EVENTS).filter(function (x) { var k = x && (x.id || JSON.stringify(x)); if (!k || seen[k]) return false; seen[k] = 1; return true; });
    var sig = JSON.stringify(all);
    if (sig === applyManual.sig) return;
    applyManual.sig = sig;
    MANUAL_EVENTS = manualToEvents(all); mergeEvents(); render();
  }
  function manualUrl() { var b = boardBase(); return b ? b + '/manual/v.json' : ''; }
  function fetchManual() {
    var mu = manualUrl();
    if (!mu) { if (MANUAL_EVENTS.length) { MANUAL_EVENTS = []; mergeEvents(); render(); } return Promise.resolve(); }
    return fetch(bust(mu), { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (v) {
      var it = v && v.items;
      it = Array.isArray(it) ? it : it && typeof it === 'object' ? Object.keys(it).map(function (k) { return it[k]; }) : [];
      MANUAL_ITEMS = it; applyManual();
      try { localStorage.setItem('tfcal.manual', JSON.stringify({ url: S.url, items: it })); } catch (e) { /* 무시 */ }
    }).catch(function () {
      if (!MANUAL_EVENTS.length) {
        try { var c = JSON.parse(localStorage.getItem('tfcal.manual') || 'null'); if (c && c.url === S.url) { MANUAL_EVENTS = manualToEvents(c.items); mergeEvents(); render(); } } catch (e) { /* 무시 */ }
      }
    });
  }
  function poll() {
    clearTimeout(pollT);
    fetchMemo(); fetchManual(); fetchKeys();
    var p;
    if (!S.url) p = fetchFull();                          // 랜으로 받은 것이 있으면 그것, 없으면 예시
    else if (metaMode === false && Date.now() - metaTried < 3600000) p = fetchFull();   // Meta 가 없던 주소도 1시간마다 다시 확인
    else p = checkMeta().then(function (ok) { if (!ok) return fetchFull(); });
    p.then(function () {
      pollT = setTimeout(poll, (metaMode || !S.url ? 1 : Math.max(1, +S.refreshMin || 5)) * 60000);
    });
  }
  function refresh() { metaMode = null; dataHash = ''; poll(); }
  function agoText(at) {
    var m = Math.round((Date.now() - at) / 60000);
    if (m < 1) return '방금';
    if (m < 60) return m + '분 전';
    var d = new Date(at);
    return sameDay(d, new Date()) ? hm(d) : md(d) + ' ' + hm(d);
  }
  function status() {
    var el = $('status');
    if (usingSample) {
      var code = lanInfo().code;
      el.innerHTML = '<span class="warn">예시 일정입니다 · ' + (code ? 'PC 연결 코드 <b>' + esc(code) + '</b> (dswcal 화면 → 랜 직접) 또는 ' : '') + '[설정]에서 일정판 주소</span>';
      return;
    }
    if (lanMode) {
      var lo = srcUpdated && Date.now() - srcUpdated > 26 * 3600000;
      el.innerHTML = '일정 ' + EVENTS.length + '건 · PC 직접 연결 · ' + (lo ? '<span class="warn">' : '') + '받은 때 ' + esc(agoText(srcUpdated || lastOk)) +
        (lo ? ' — PC 보내기가 멈췄을 수 있습니다</span>' : '');
      return;
    }
    var parts = [];
    if (lastErr) parts.push('<span class="warn">받기 실패 (' + esc(lastErr) + ')' + (lastOk ? ' · ' + agoText(lastOk) + ' 받은 일정 표시 중' : '') + '</span>');
    else if (lastOk) parts.push('일정 ' + EVENTS.length + '건');
    var src = srcChecked || srcUpdated;
    if (src) {
      var old = Date.now() - src > 26 * 3600000;          // 밤·주말에는 PC 가 꺼져 있으니 하루 넘게 없을 때만 알린다
      parts.push((old ? '<span class="warn">' : '') + 'PC 확인 ' + esc(agoText(src)) + (old ? ' — PC 올리기가 멈췄을 수 있습니다</span>' : ''));
    }
    if (!lastErr && lastOk) parts.push(metaMode ? '1분마다 확인' : (S.refreshMin || 5) + '분마다 받음');
    el.innerHTML = parts.join(' · ') || '불러오는 중…';
  }

  // ── 그리기 ──
  var viewMonth = new Date(new Date().getFullYear(), new Date().getMonth(), 1), selDay = dayStart(new Date());
  var rolling = true;                                  // 기본: 이번 주부터 3주. ‹ › 를 누르면 달 단위로 본다
  function render() { renderHead(); renderBanner(); renderHero(); renderMemo(); renderAway(); renderToday(); renderUpcoming(); renderMonth(); status(); }

  /* ── 일정 제목 읽기 (실제 그룹웨어 일정 342건을 보고 정한 규칙) ──────────────────────────────
     종류  '출장' → 출장 · '휴가 · 연차 · 반차 · 병역훈련 · 예비군' → 휴가 · '교육 · 과정 · 연수 · 창혜원 · 세미나' → 교육
           (둘 이상이면 출장 > 휴가 > 교육). 사람 이름이 하나도 없으면 단체 일정으로 보고 종류를 붙이지 않는다.
     사람  작성자 칸($153)은 본인이 아닐 때가 있어(대신 등록) 쓰지 않는다. 일정에 나오는 직원 이름(작성자 칸 · '휴가(이름…)' 의 이름)을
           모아 두고 그 이름이 제목에 있는지로 찾는다. 사전에 없으면 괄호 안의 한글 세 글자를 이름으로 본다. 여러 명도 나눈다.
     오전 · 오후  반차가 종일(04~20시)로 잘못 들어간 일이 많아, 제목에 오전/오후가 있으면 오전 = 13시까지 · 오후 = 13시부터로 보고
           적힌 시간이 그럴듯할 때(오전은 11~14시에 끝남 · 오후는 11~15시에 시작)만 그 시간을 쓴다.
     용무  제목에서 종류 단어 · 이름 · 괄호 · '_' 를 뺀 나머지 (예: 출장(조세영_종로 원가마감) → 종로 원가마감) */
  var KIND = { trip: /출장/, leave: /휴가|연차|반차|병역훈련|예비군/, edu: /교육|과정|연수|창혜원|세미나|아카데미|워크숍|워크샵/ };   // domino.js CATS 와 같게
  var KIND_NAME = { leave: '휴가', trip: '출장', edu: '교육' };
  var NOT_NAME = /^(오전|오후|반차|창혜원|휴가|출장|교육|연차|과정|참석|방문|점검|미팅|회의|공장|센터|본사|사업장|업체)$/;
  var NAMES = {};
  function learnNames(list) {
    NAMES = {};
    list.forEach(function (e) {
      (e.people || []).forEach(function (p) { if (/^[가-힣]{3}$/.test(p)) NAMES[p] = 1; });
      var m = /^\s*[가-힣]*(?:휴가|연차|반차|출장|교육)\s*[(\[（]\s*([가-힣]{3})(?=[\s_,)\]）/&·])/.exec(e.title || '');
      if (m && !NOT_NAME.test(m[1])) NAMES[m[1]] = 1;
      e._cls = null;
    });
    if (S.me) NAMES[String(S.me).trim()] = 1;
  }
  function namesIn(t) {
    var out = Object.keys(NAMES).filter(function (n) { return t.indexOf(n) >= 0; });
    if (!out.length) {
      var m = /[(\[（]([^)\]）]*)[)\]）]/.exec(t);
      if (m) m[1].split(/[\s_,/&·]+/).forEach(function (x) { if (/^[가-힣]{3}$/.test(x) && !NOT_NAME.test(x) && out.indexOf(x) < 0) out.push(x); });
    }
    return out.sort(function (a, b) { return t.indexOf(a) - t.indexOf(b); });
  }
  function classify(e) {
    if (e._cls) return e._cls;
    var t = e.title || '', kind = KIND.trip.test(t) ? 'trip' : KIND.leave.test(t) ? 'leave' : KIND.edu.test(t) ? 'edu' : '';
    var names = kind ? namesIn(t) : [];
    if (!names.length) kind = '';
    var half = !kind ? '' : /오전/.test(t) ? 'am' : /오후/.test(t) ? 'pm' : '';
    var detail = t;
    names.forEach(function (n) { detail = detail.split(n).join(' '); });
    detail = detail.replace(/근속휴가|연중휴가|휴가|연차|출장|오전반차|오후반차|반차|오전|오후/g, ' ')
      .replace(kind === 'edu' ? /교육/g : /$^/, ' ').replace(/[()（）\[\]_,·/&:]/g, ' ').replace(/\s+/g, ' ').trim();
    if (kind === 'leave' && /병역훈련|예비군/.test(t)) detail = detail || '병역훈련';
    return (e._cls = { kind: kind, names: names, half: half, detail: detail });
  }
  /* 그 일정이 실제로 자리를 비우는 시간 [from, to) — 오전 · 오후 반차를 바로잡는다 */
  function awayRange(e, day) {
    var c = classify(e), sp = span(e), from = sp[0], to = sp[1], d0 = dayStart(day), H = 3600000;
    // 휴가 · 출장 · 교육에 적힌 시간은 그룹웨어 기본값(10~11시 등)인 일이 많아 믿지 않는다 → 그 날(들) 하루 종일.
    // 시간을 보는 것은 반차뿐: 오전 · 오후가 있으면 아래 규칙, '반차' 만 있으면 적힌 시간
    if (c.kind && !c.half && !(/반차/.test(e.title) && !e.allDay)) {
      return [dayStart(sp[0]), addDays(dayStart(new Date(sp[1] - 1)), 1)];
    }
    if (c.half === 'am') {
      var endOk = !e.allDay && e.end && e.end.getHours() >= 11 && e.end.getHours() <= 14;
      from = sameDay(sp[0], d0) && !e.allDay ? sp[0] : d0; to = endOk ? e.end : new Date(d0.getTime() + 13 * H);
    } else if (c.half === 'pm') {
      var stOk = !e.allDay && e.start.getHours() >= 11 && e.start.getHours() <= 15;
      from = stOk ? e.start : new Date(d0.getTime() + 13 * H); to = addDays(d0, 1);
    }
    return [from, to];
  }
  function awayText(e, day) {
    var c = classify(e), r = awayRange(e, day);
    var whole = r[0].getHours() === 0 && r[0].getMinutes() === 0 && r[1].getHours() === 0 && r[1].getMinutes() === 0;   // 하루 단위
    if (c.half) return (c.half === 'am' ? '오전' : '오후') + (!e.allDay && !whole ? ' ' + hm(r[0]) + '~' + hm(r[1]) : '');
    if (!whole) return hm(r[0]) + '~' + hm(r[1]);
    var last = addDays(r[1], -1);
    return sameDay(last, day) ? '' : '~' + md(last);
  }
  /* 내 상태: 오늘 일정 중 내 이름이 든 휴가 · 출장 · 교육 (지금 그 시간 안인 것). 휴가 > 출장 > 교육 */
  function myStatus(now) {
    var me = String(S.me || '').trim(), found = null, rank = { leave: 3, trip: 2, edu: 1 };
    if (!me) return null;
    eventsOn(now).forEach(function (e) {
      var c = classify(e);
      if (!c.kind || c.names.indexOf(me) < 0) return;
      var r = awayRange(e, now);
      if (now < r[0] || now >= r[1]) return;
      var timed = r[1] - r[0] < 86400000 - 60000;
      var until = timed ? hm(r[1]) + '까지' : sameDay(addDays(r[1], -1), now) ? '오늘까지' : md(addDays(r[1], -1)) + '까지';
      var st = { kind: c.kind, name: me, detail: c.detail + (c.half ? (c.detail ? ' · ' : '') + (c.half === 'am' ? '오전' : '오후') : ''),
        until: until, e: e, from: r[0], to: r[1] };
      if (!found || rank[c.kind] > rank[found.kind]) found = st;
    });
    return found;
  }
  var ICONS = {
    edu: '<svg viewBox="0 0 24 24"><path d="M2.5 9 12 4.5 21.5 9 12 13.5z"/><path d="M6.5 11v4.6c0 1.2 2.5 2.9 5.5 2.9s5.5-1.7 5.5-2.9V11"/><path d="M21.5 9v5.5"/></svg>',
    leave: '<svg viewBox="0 0 24 24"><path d="M2.8 11.2a9.2 9.2 0 0 1 18.4 0z"/><path d="M12 2v1.3M12 11.2v7.3a2.3 2.3 0 0 1-4.6 0"/><path d="M7.4 11.2c0-4.2 2-7 4.6-8.1M16.6 11.2c0-4.2-2-7-4.6-8.1"/></svg>',
    trip: '<svg viewBox="0 0 24 24"><path d="M10.2 13.8 4 12.6l-1.2 1.2 5.3 2.6 2.6 5.3 1.2-1.2-1.2-6.2 4.6-4.6 3.9 7.1 1.4-1.4-1.6-9.7 2.5-2.5a1.6 1.6 0 0 0-2.3-2.3l-2.5 2.5-9.7-1.6-1.4 1.4 7.1 3.9z"/></svg>',
  };
  /* ── 휴가중 · 출장중 · 교육중: 화면 전체 색이 바뀌고, 아래쪽에 달력 하나 ── 누르면 1분 동안 일정판을 보여 준다 */
  var peekUntil = 0;
  var STATUS_TEXT = { leave: '휴가중입니다', trip: '출장중입니다', edu: '교육중입니다' };
  function renderBanner() {
    var el = $('fs'), now = new Date(), st = myStatus(now);
    var show = !!st && Date.now() >= peekUntil && $('sheet').hidden;   // 창(설정 · PIN 등)이 열려 있으면 덮지 않는다
    el.hidden = !show;
    document.body.classList.toggle('fs-on', show);
    if (!show) return;
    el.className = 'fs ' + st.kind;
    $('fsDate').textContent = (now.getMonth() + 1) + '월 ' + now.getDate() + '일 ' + DOW[now.getDay()] + '요일';
    $('fsTime').textContent = hm(now);
    $('fsIc').innerHTML = ICONS[st.kind];
    $('fsTitle').textContent = STATUS_TEXT[st.kind];
    $('fsDetail').textContent = st.detail || '';
    $('fsDetail').hidden = !st.detail;
    $('fsWho').textContent = st.name + ' · ' + st.until;
    // 아래 달력: 이번 달, 휴가 · 출장 · 교육 기간을 칠한다 (오늘은 동그라미)
    var y = now.getFullYear(), m = now.getMonth(), first = new Date(y, m, 1), start = addDays(first, -first.getDay());
    var weeks = Math.ceil((first.getDay() + new Date(y, m + 1, 0).getDate()) / 7), h = '';
    var a = dayStart(st.from), b = dayStart(new Date(st.to - 1));
    for (var i = 0; i < weeks * 7; i++) {
      var d = addDays(start, i), cls = 'fd' + (d.getMonth() !== m ? ' out' : '') + (i % 7 === 0 || holiday(d) ? ' sun' : i % 7 === 6 ? ' sat' : '');
      if (d >= a && d <= b) cls += ' in' + (sameDay(d, a) ? ' s' : '') + (sameDay(d, b) ? ' e' : '');
      if (sameDay(d, now)) cls += ' today';
      h += '<span class="' + cls + '"><b>' + d.getDate() + '</b></span>';
    }
    $('fsMonth').textContent = y + '년 ' + (m + 1) + '월';
    $('fsGrid').innerHTML = h;
  }
  $('fs').addEventListener('click', function () {
    if (isLocked()) { toast('사원증을 대면 세부 일정이 보입니다'); return; }   // 잠겨 있으면 사원증으로만 세부 일정으로
    peekUntil = Date.now() + 60000; renderBanner();
  });

  /* ── 절전 (기본 저녁 7시 ~ 아침 7시) ── 밝기를 최소로 낮추고 검은 화면에 흐린 시계만. 만지면 1분 동안 깨어난다 */
  var sleeping = false, wakeUntil = 0;
  function sleepTick(now, on) {
    if (on !== sleeping) {
      sleeping = on;
      $('sleep').hidden = !on;
      document.body.classList.toggle('night', on);
      if (APP && APP.setBrightness) { try { APP.setBrightness(on ? 0.01 : -1); } catch (e) { /* 무시 */ } }
      if (on) { closeSheet(); if (lockOn()) relock(); }   // 절전에 들어가면 다시 잠근다
    }
    if (!on) return;
    $('sTime').textContent = hm(now);
    $('sDate').textContent = (now.getMonth() + 1) + '월 ' + now.getDate() + '일 ' + DOW[now.getDay()] + '요일';
    var st = myStatus(now);
    $('sNote').textContent = (st ? (st.kind === 'trip' ? '출장중입니다' : '휴가중입니다') + ' · ' : '') + '절전 중 · ' + pad(+S.dimTo) + ':00 에 켜집니다 · 만지면 잠깐 켜집니다';
    if (now.getSeconds() === 0) {                     // 잔상 막기: 1분마다 시계 자리를 조금씩 옮긴다
      var b = $('sBox');
      b.style.transform = 'translate(' + Math.round(Math.random() * 120 - 60) + 'px,' + Math.round(Math.random() * 240 - 120) + 'px)';
    }
  }
  $('sleep').addEventListener('pointerdown', function (ev) {
    ev.preventDefault();
    wakeUntil = Date.now() + 60000;                     // 만지면 1분 동안 깨어난다
    sleepTick(new Date(), false);
  });

  /* 메모 칸: 보일 마지막 날이 지난 것은 숨기고, 칸을 넘치면 6초마다 한 쪽씩 넘긴다 */
  var MEMO_COLORS = { blue: '#3182f6', red: '#f04452', orange: '#ff8a00', green: '#03b26c', purple: '#8b5cf6', gray: '#8b95a1' };
  var memoPage = 0;
  function renderMemo() {
    var today = ymd(new Date()), list = MEMOS.filter(function (m) { return m && m.text && (!m.until || m.until >= today); });
    $('memoCount').textContent = list.length ? list.length : '';
    var box = $('memoList');
    if (!list.length) { box.innerHTML = '<div class="m-empty">메모가 없습니다</div>'; return; }
    box.innerHTML = list.map(function (m) {
      return '<div class="mi" style="--c:' + (MEMO_COLORS[m.color] || MEMO_COLORS.blue) + '"><i></i><span>' + esc(m.text).replace(/\n/g, '<br>') + '</span></div>';
    }).join('');
    box.scrollTop = 0; memoPage = 0;
  }
  setInterval(function () {
    ['todayList', 'todayAway'].forEach(function (id) {
      var b = $(id);
      if (!b || b.scrollHeight <= b.clientHeight + 4) return;
      var top = b.scrollTop + b.clientHeight - 6;
      b.scrollTo({ top: top >= b.scrollHeight - 4 ? 0 : top, behavior: 'smooth' });
    });
  }, 6000);
  setInterval(function () {
    var box = $('memoList');
    if (!box || box.scrollHeight <= box.clientHeight + 4) return;
    memoPage++;
    var top = memoPage * (box.clientHeight - 8);
    if (top >= box.scrollHeight - 4) { memoPage = 0; top = 0; }
    box.scrollTo({ top: top, behavior: 'smooth' });
  }, 6000);

  /* 지금 진행 중이거나 다음에 올 일정 하나를 크게 */
  function renderHero() {
    var now = new Date(), el = $('hero'), today = eventsOn(now).filter(function (e) { return !e.allDay; });
    var cur = today.filter(function (e) { var sp = span(e); return sp[0] <= now && now < sp[1]; })[0];
    var next = null, label = '';
    if (!cur) {
      for (var i = 0; i < 14 && !next; i++) {
        var list = eventsOn(addDays(now, i)).filter(function (e) { return !e.allDay && e.start > now; }).sort(byDay);
        if (list.length) { next = list[0]; label = i === 0 ? '' : i === 1 ? '내일 ' : md(next.start) + ' '; }
      }
    }
    var e = cur || next;
    el.onclick = e ? function () { openEvent(e); } : null;
    if (!e) {
      el.className = 'hero idle';
      el.innerHTML = '<div class="cap">스케줄</div><div class="chip"><i></i>지금</div><div class="ti">2주 안에 남은 시간 일정이 없습니다</div>';
      return;
    }
    el.className = 'hero ' + (cur ? 'now' : 'next');
    el.style.setProperty('--c', e.color || '');
    var sp = span(e), chip, meta = [];
    if (cur) chip = '진행 중 · ' + dur(sp[1] - now) + ' 남음';
    else chip = (label ? label + '첫 일정' : '다음 일정') + ' · ' + dur(sp[0] - now) + ' 뒤';
    meta.push('<b>' + hm(e.start) + (e.end && e.end > e.start ? ' – ' + hm(e.end) : '') + '</b>');
    if (e.location) meta.push(esc(e.location));
    if (who(e)) meta.push(esc(who(e)));
    el.innerHTML = '<div class="cap">스케줄</div><div class="chip"><i></i>' + esc(chip) + '</div><div class="ti">' + esc(e.title) + '</div><div class="mt">' + meta.join(' · ') + '</div>' +
      (cur ? '<span class="prog" style="width:' + (Math.max(0, Math.min(1, (now - sp[0]) / (sp[1] - sp[0]))) * 100).toFixed(1) + '%"></span>' : '');
  }

  /* 오늘 휴가·출장·교육으로 자리에 없는 사람 */
  function renderAway() { var el = $('away'); if (el) el.innerHTML = ''; return; }
  function renderAwayOld() {
    var el = $('away'), seen = {}, out = [];
    eventsOn(new Date()).forEach(function (e) {
      if (!AWAY_CATS[e.cat]) return;
      var name = who(e) || e.title, k = name + '|' + e.cat;
      if (seen[k]) return; seen[k] = 1;
      var note = e.cat;
      if (!e.allDay) note += ' ' + hm(e.start) + '~' + (e.end ? hm(e.end) : '');
      else if (e.location) note += ' · ' + e.location;
      out.push({ e: e, name: name, note: note });
    });
    el.innerHTML = '';
    if (!out.length) return;
    el.insertAdjacentHTML('beforeend', '<span class="lb">오늘 자리 비움 ' + out.length + '명</span>');
    out.slice(0, 8).forEach(function (x) {
      var b = document.createElement('button');
      b.className = 'p'; b.style.setProperty('--c', x.e.color || '');
      b.innerHTML = '<i></i>' + esc(x.name) + ' <small>' + esc(x.note) + '</small>';
      b.addEventListener('click', function () { openEvent(x.e); });
      el.appendChild(b);
    });
    if (out.length > 8) el.insertAdjacentHTML('beforeend', '<span class="lb">외 ' + (out.length - 8) + '명</span>');
  }

  function row(e, day, cls, compact) {
    var b = document.createElement('button');
    b.className = 'row ' + (cls || '');
    b.style.setProperty('--c', e.color || '');
    var tm;
    if (compact) tm = '<div class="tm">' + md(day) + (e.allDay || !sameDay(e.start, day) ? '' : '<small>' + hm(e.start) + '</small>') + '</div>';
    else if (e.allDay) tm = '<div class="tm ad">종일</div>';
    else {
      var sp = span(e), a = dayStart(day), z = addDays(a, 1);
      tm = '<div class="tm">' + (sp[0] < a ? '~' : hm(e.start)) + (e.end && e.end > e.start ? '<small>' + (sp[1] > z ? '내일 →' : hm(e.end)) + '</small>' : '') + '</div>';
    }
    var meta = [];
    if (who(e)) meta.push(who(e));
    if (e.location) meta.push(e.location);
    if (e.cat && e.cat !== '기타') meta.push(e.cat);
    b.innerHTML = tm + '<div class="bar"></div><div><div class="ti">' + esc(e.title) + '</div>' +
      (meta.length && !compact ? '<div class="mt">' + esc(meta.join(' · ')) + '</div>' : '') + '</div>';
    b.addEventListener('click', function () { openEvent(e); });
    return b;
  }
  function renderToday() {
    var now = new Date(), all = eventsOn(now).sort(byDay), box = $('todayList'), side = $('todayAway');
    var plain = [], groups = { leave: [], trip: [], edu: [] };
    all.forEach(function (e) {
      var c = classify(e);
      if (!c.kind) { plain.push(e); return; }
      var note = [c.detail, awayText(e, now)].filter(Boolean).join(' · ');
      c.names.forEach(function (n) { groups[c.kind].push({ e: e, name: n, note: note }); });
    });
    $('todayCount').textContent = plain.length ? plain.length : '';
    box.innerHTML = '';
    if (!plain.length) box.innerHTML = '<div class="empty">오늘 다른 일정은 없습니다</div>';
    plain.forEach(function (e) {
      var sp = span(e), cls = '';
      if (!e.allDay) cls = now >= sp[1] ? 'done' : now >= sp[0] ? 'now' : '';
      box.appendChild(row(e, now, cls));
    });
    side.innerHTML = '';
    var any = false;
    ['leave', 'trip', 'edu'].forEach(function (k) {
      var g = groups[k];
      if (!g.length) return;
      any = true;
      var wrap = document.createElement('div');
      wrap.className = 'grp ' + k;
      wrap.innerHTML = '<div class="gh"><span class="gi">' + ICONS[k] + '</span><span class="gl">' + KIND_NAME[k] + '</span><span class="gn">' + g.length + '명</span></div>';
      var chips = document.createElement('div');
      chips.className = 'gc';
      g.forEach(function (x) {
        var b = document.createElement('button');
        b.className = 'gp';
        b.innerHTML = '<span>' + esc(x.name) + '</span>' + (x.note ? '<small>' + esc(x.note) + '</small>' : '');
        b.addEventListener('click', function () { openEvent(x.e); });
        chips.appendChild(b);
      });
      wrap.appendChild(chips);
      side.appendChild(wrap);
    });
    if (!any) side.innerHTML = '<div class="empty small">오늘 휴가 · 출장 · 교육 없음</div>';
    // 한쪽이 비면 다른 쪽이 전체 폭을 쓴다
    var tg = box.parentNode;
    tg.classList.toggle('only-side', !plain.length && any);
    tg.classList.toggle('only-main', !!plain.length && !any);
    box.scrollTop = 0; side.scrollTop = 0;
  }
  function renderUpcoming() {
    var box = $('upList'), today = dayStart(new Date()), out = [];
    for (var i = 1; i <= 14 && out.length < 10; i++) {
      var d = addDays(today, i);
      eventsOn(d).sort(byDay).forEach(function (e) {
        if (out.length < 10 && !out.some(function (x) { return x.e === e; })) out.push({ e: e, d: d });
      });
    }
    box.innerHTML = '';
    if (!out.length) { box.innerHTML = '<div class="empty">2주 안에 다른 일정이 없습니다</div>'; return; }
    out.forEach(function (x) { box.appendChild(row(x.e, x.d, '', true)); });
  }

  /* 월 달력: 주마다 일정 막대를 줄(lane)에 쌓고, 칸이 모자라면 '+N' 으로 접는다 */
  function renderMonth() {
    var y = viewMonth.getFullYear(), m = viewMonth.getMonth(), today = new Date(), start, weeks;
    $('legend').innerHTML = (window.Domino.CATS || []).map(function (c) { return '<span style="--c:' + c.c + '"><i></i>' + c.k + '</span>'; }).join('');
    if (rolling) {
      start = addDays(dayStart(today), -today.getDay()); weeks = 3;                       // 이번 주부터 3주
      var last = addDays(start, weeks * 7 - 1); m = -1;
      $('mMonth').textContent = (start.getMonth() + 1) + '월' + (last.getMonth() !== start.getMonth() ? ' – ' + (last.getMonth() + 1) + '월' : '');
      $('mYear').textContent = '이번 주부터';
    } else {
      var first = new Date(y, m, 1); start = addDays(first, -first.getDay());
      weeks = Math.ceil((first.getDay() + new Date(y, m + 1, 0).getDate()) / 7);
      $('mMonth').textContent = (m + 1) + '월'; $('mYear').textContent = y;
    }
    $('goToday').hidden = rolling;
    var grid = $('grid'); grid.innerHTML = '';
    grid.style.gridTemplateRows = 'repeat(' + weeks + ', minmax(0, 1fr))';
    for (var w = 0; w < weeks; w++) {
      var ws = addDays(start, w * 7), wk = document.createElement('div');
      wk.className = 'wk';
      for (var i = 0; i < 7; i++) {
        var d = addDays(ws, i), hol = holiday(d), c = document.createElement('div');
        c.setAttribute('role', 'button');
        c.className = 'dc' + (m >= 0 && d.getMonth() !== m ? ' out' : '') + (i === 0 ? ' sun' : i === 6 ? ' sat' : '') + (hol ? ' hol' : '') +
          (sameDay(d, today) ? ' today' : '') + (sameDay(d, selDay) ? ' sel' : '');
        c.innerHTML = '<span class="n">' + d.getDate() + '</span>' + (rolling && d.getDate() === 1 ? '<span class="mm">' + (d.getMonth() + 1) + '월</span>' : '') +
          (hol ? '<span class="hn">' + esc(hol) + '</span>' : '');
        c.addEventListener('click', openDay.bind(null, d));
        wk.appendChild(c);
      }
      grid.appendChild(wk);
    }
    [].forEach.call(grid.children, function (wk, w) { layoutWeek(wk, addDays(start, w * 7)); });
  }
  function layoutWeek(wk, ws) {
    var we = addDays(ws, 7), segs = [];
    EVENTS.forEach(function (e) {
      var sp = span(e);
      if (!(sp[0] < we && sp[1] > ws)) return;
      var a = Math.max(0, dayDiff(ws, sp[0])), b = Math.min(6, dayDiff(ws, new Date(sp[1] - 1)));
      segs.push({ e: e, a: a, b: b, cont: sp[0] < ws, cut: sp[1] > we });
    });
    if (!segs.length) return;
    segs.sort(function (x, y) { return x.a - y.a || (y.b - y.a) - (x.b - x.a) || (y.e.allDay - x.e.allDay) || (x.e.start - y.e.start); });
    var lanes = [];
    segs.forEach(function (s) {
      for (var L = 0; ; L++) {
        lanes[L] = lanes[L] || [0, 0, 0, 0, 0, 0, 0];
        var free = true;
        for (var c = s.a; c <= s.b; c++) if (lanes[L][c]) { free = false; break; }
        if (free) { for (var c2 = s.a; c2 <= s.b; c2++) lanes[L][c2] = 1; s.lane = L; break; }
      }
    });
    var land = document.body.classList.contains('land');
    var TOP = land ? 34 : 36, LH = land ? 24 : 21, max = Math.max(1, Math.floor((wk.clientHeight - TOP - 2) / LH));
    var used = [0, 0, 0, 0, 0, 0, 0];
    segs.forEach(function (s) { for (var c = s.a; c <= s.b; c++) used[c] = Math.max(used[c], s.lane + 1); });
    var hidden = [0, 0, 0, 0, 0, 0, 0];
    segs.forEach(function (s) {
      var show = s.lane < max - 1;
      if (!show && s.lane === max - 1) { show = true; for (var c = s.a; c <= s.b; c++) if (used[c] > max) { show = false; break; } }
      if (!show) { for (var c2 = s.a; c2 <= s.b; c2++) hidden[c2]++; return; }
      var el = document.createElement('div'), timed = !s.e.allDay && s.a === s.b;
      el.className = 'eb' + (timed ? ' timed' : '') + (s.cont ? ' cont' : '') + (s.cut ? ' cut' : '');
      el.style.cssText = '--c:' + (s.e.color || '') + ';left:calc(' + (s.a / 7 * 100) + '% + ' + (s.cont ? 0 : 3) + 'px);width:calc(' +
        ((s.b - s.a + 1) / 7 * 100) + '% - ' + ((s.cont ? 0 : 3) + (s.cut ? 0 : 3)) + 'px);top:' + (TOP + s.lane * LH) + 'px';
      el.innerHTML = (timed ? '<b>' + hm(s.e.start) + '</b>' : '') + esc(s.e.title);
      wk.appendChild(el);
    });
    hidden.forEach(function (n, c) {
      if (!n) return;
      var mEl = document.createElement('div');
      mEl.className = 'more'; mEl.textContent = '+' + n;
      mEl.style.cssText = 'left:calc(' + (c / 7 * 100) + '% + 2px);top:' + (TOP + (max - 1) * LH + 1) + 'px';
      wk.appendChild(mEl);
    });
  }
  function go(n) {
    if (rolling) { var t = new Date(); rolling = false; viewMonth = new Date(t.getFullYear(), t.getMonth() + (n > 0 ? 1 : 0), 1); }
    else viewMonth = new Date(viewMonth.getFullYear(), viewMonth.getMonth() + n, 1);
    renderMonth(); touched();
  }
  $('prevM').addEventListener('click', function () { go(-1); });
  $('nextM').addEventListener('click', function () { go(1); });
  $('goToday').addEventListener('click', goToday);
  function goToday() { var t = new Date(); rolling = true; viewMonth = new Date(t.getFullYear(), t.getMonth(), 1); selDay = dayStart(t); renderMonth(); }
  var idleT = 0;                                       // 다른 달을 보다 손을 떼면 3분 뒤 오늘로 돌아온다
  function touched() { clearTimeout(idleT); idleT = setTimeout(function () { closeSheet(); goToday(); }, 180000); }
  document.addEventListener('pointerdown', touched, true);

  // ── 아래에서 올라오는 창 ──
  function openSheet(html) { $('sheetBody').innerHTML = html; $('sheet').hidden = false; renderBanner(); }
  function closeSheet() {
    $('sheet').hidden = true; $('sheetBody').innerHTML = ''; applyCorner();
    if (registering) { registering = null; syncLock(); }
    pendingAfterUnlock = null;
    renderBanner();                                   // 창을 닫으면 휴가중 화면이 다시 (볼 차례면)
  }
  $('sheetClose').addEventListener('click', closeSheet);
  $('sheet').addEventListener('click', function (ev) { if (ev.target === $('sheet')) closeSheet(); });

  function openDay(d) {
    selDay = dayStart(d); renderMonth();
    var list = eventsOn(d).sort(byDay), hol = holiday(d), rel = dayDiff(new Date(), d);
    var tag = rel === 0 ? '오늘' : rel === 1 ? '내일' : rel === -1 ? '어제' : '';
    openSheet('<h2>' + (d.getMonth() + 1) + '월 ' + d.getDate() + '일 ' + DOW[d.getDay()] + '요일</h2>' +
      '<div class="sub">' + [tag, hol ? '<span style="color:var(--red)">' + esc(hol) + '</span>' : '', '일정 ' + list.length + '건'].filter(Boolean).join(' · ') + '</div>' +
      '<div class="rows" id="dayList"></div>');
    var box = $('dayList');
    if (!list.length) { box.innerHTML = '<div class="empty">일정이 없습니다</div>'; return; }
    list.forEach(function (e) { box.appendChild(row(e, d, '')); });
  }

  // ── 일정 자세히 + QR ──
  function icsDate(d, allDay) {
    var s = d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate());
    return allDay ? s : s + 'T' + pad(d.getHours()) + pad(d.getMinutes()) + '00';
  }
  function icsText(s) { return String(s).replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n'); }
  function endOf(e) { return e.end && e.end > e.start ? e.end : new Date(e.start.getTime() + 3600000); }
  function veventOf(e) {
    var sp = span(e), L = ['BEGIN:VEVENT', 'SUMMARY:' + icsText(e.title)];
    if (e.allDay) { L.push('DTSTART;VALUE=DATE:' + icsDate(sp[0], true)); L.push('DTEND;VALUE=DATE:' + icsDate(sp[1], true)); }
    else { L.push('DTSTART:' + icsDate(e.start)); L.push('DTEND:' + icsDate(endOf(e))); }
    if (e.location) L.push('LOCATION:' + icsText(e.location));
    L.push('END:VEVENT');
    return L.join('\r\n');
  }
  function googleLinkOf(e) {
    var sp = span(e), dates = e.allDay ? icsDate(sp[0], true) + '/' + icsDate(sp[1], true) : icsDate(e.start) + '/' + icsDate(endOf(e));
    return 'https://calendar.google.com/calendar/render?action=TEMPLATE&text=' + encodeURIComponent(e.title) +
      '&dates=' + dates + '&ctz=Asia%2FSeoul' + (e.location ? '&location=' + encodeURIComponent(e.location) : '');
  }
  function drawQr(text) {
    qrcode.stringToBytes = qrcode.stringToBytesFuncs['UTF-8'];
    var q = qrcode(0, 'M'); q.addData(text, 'Byte'); q.make();
    var n = q.getModuleCount(), cell = Math.max(2, Math.floor(272 / n)), cv = document.createElement('canvas');
    cv.width = cv.height = n * cell;
    var g = cv.getContext('2d'); g.fillStyle = '#fff'; g.fillRect(0, 0, cv.width, cv.height); g.fillStyle = '#000';
    for (var r = 0; r < n; r++) for (var c = 0; c < n; c++) if (q.isDark(r, c)) g.fillRect(c * cell, r * cell, cell, cell);
    return cv;
  }
  function openEvent(e) {
    var info = '<div><span>일시</span>' + esc(whenText(e)) + '</div>';
    if (e.location) info += '<div><span>장소</span>' + esc(e.location) + '</div>';
    if (who(e)) info += '<div><span>사람</span>' + esc(who(e)) + '</div>';
    openSheet('<div class="cat" style="--c:' + esc(e.color || '') + '"><i></i>' + esc(e.cat || '일정') + '</div><h2>' + esc(e.title) + '</h2>' +
      '<div class="info">' + info + '</div>' +
      '<div class="seg"><button data-k="ics" class="on">휴대폰 캘린더에 저장</button><button data-k="g">구글 캘린더 링크</button></div>' +
      '<div class="qr"><div id="qrBox"></div><p id="qrHelp"></p></div>');
    function show(k) {
      [].forEach.call(document.querySelectorAll('.seg button'), function (b) { b.classList.toggle('on', b.dataset.k === k); });
      var box = $('qrBox'); box.innerHTML = '';
      try { box.appendChild(drawQr(k === 'g' ? googleLinkOf(e) : veventOf(e))); }
      catch (err) { box.innerHTML = '<div class="empty">QR 을 만들지 못했습니다 (' + esc(err.message || err) + ')</div>'; }
      $('qrHelp').innerHTML = k === 'g'
        ? '휴대폰 카메라로 찍으면 구글 캘린더 일정 추가 화면이 열립니다.<br>[저장]만 누르면 됩니다.'
        : '휴대폰 카메라로 찍고 [캘린더에 추가]를 누르세요.<br>안 열리면 [구글 캘린더 링크]로 바꿔 찍어 보세요.';
    }
    [].forEach.call(document.querySelectorAll('.seg button'), function (b) { b.addEventListener('click', function () { show(b.dataset.k); }); });
    show('ics');
  }

  // ── 설정 ──
  function sel(id, cur, pairs) {
    return '<select id="' + id + '">' + pairs.map(function (p) { return '<option value="' + esc(p[0]) + '"' + (String(p[0]) === String(cur) ? ' selected' : '') + '>' + esc(p[1]) + '</option>'; }).join('') + '</select>';
  }
  function openSettings() {
    var colPairs = [['', '자동']].concat(COLUMNS.map(function (c) { return [c, c]; }));
    var ex = EVENTS.filter(function (e) { return e.cols && Object.keys(e.cols).length; })[0], sample = '';
    if (ex) sample = Object.keys(ex.cols).map(function (k) { return k + ' = ' + ex.cols[k].list.join(' | '); }).join('\n');
    var holTxt = HOL_SRC.years.length ? '공식 자료(한국천문연구원 특일 정보) ' + HOL_SRC.years.join('·') + '년 + 그 밖의 해는 앱에 들어 있는 표'
      : '앱에 들어 있는 표 (' + (window.HOLIDAYS_UNTIL || '') + '년까지) — PC 의 dswcal 에 공휴일 인증키를 넣으면 공식 자료로 바뀝니다';
    openSheet('<h2>설정</h2><div class="form">' + '<div class="help" style="margin-top:0">공휴일: ' + esc(holTxt) + '</div>' +
      '<label>일정판 주소 (보드 이름)</label><input id="fUrl" placeholder="보드 이름 12자 (예: k3f9x2m7q8ab) 또는 전체 주소" value="' + esc(S.url) + '" autocapitalize="off" autocorrect="off" spellcheck="false">' +
      '<div class="help">PC 의 dswcal(cert.bat 화면 → 토스 프론트 일정판)에 나온 <b>보드 이름</b>만 넣으면 됩니다 (일정판 전용 Firebase). 1분마다 바뀜 표시와 메모를 보고, 일정이 바뀌었을 때만 전체를 받습니다. 랜 케이블로만 받으면 비워 두세요.</div>' +
      '<label>화면</label><div class="row3">' + sel('fTheme', S.theme, [['light', '밝은 화면'], ['dark', '어두운 화면'], ['auto', '자동 (18~7시 어둡게)']]) +
      sel('fLayout', S.layout, [['auto', '방향 자동'], ['port', '세로'], ['land', '가로']]) +
      '<input id="fRef" type="number" min="1" max="120" value="' + esc(S.refreshMin) + '" title="새로 받기 간격(분)"></div>' +
      '<div class="help">세 번째 칸은 새로 받기 간격(분)입니다.</div>' +
      '<label>절전 (시작 시 · 끝 시, 같으면 끔) · 모서리 둥글기(px)</label><div class="row3"><input id="fDimFrom" type="number" min="0" max="23" value="' + esc(S.dimFrom) + '">' +
      '<input id="fDimTo" type="number" min="0" max="23" value="' + esc(S.dimTo) + '"><input id="fCorner" type="number" min="0" max="120" value="' + esc(S.corner) + '"></div>' +
      '<div class="help">절전 시간에는 밝기를 최소로 낮추고 검은 화면에 흐린 시계만 보여 줍니다. 만지면 1분 동안 켜집니다. 모서리는 화면 모서리에 딱 맞을 때까지 조절하세요.</div>' +
      '<label>내 이름 (휴가중 · 출장중 · 교육중 표시)</label><input type="hidden" id="fMe" value="' + esc(S.me) + '"><div class="names" id="meNames"></div>' +
      '<div class="row2"><input id="meNew" list="meKnown" placeholder="이름 등록 (예: 조상진)" autocomplete="off"><button class="lk-b" id="meAdd">등록</button></div>' +
      '<datalist id="meKnown">' + Object.keys(NAMES).sort().map(function (n) { return '<option value="' + esc(n) + '">'; }).join('') + '</datalist>' +
      '<div class="help">오늘 일정 제목에 이 이름과 휴가(연차 · 반차) · 출장 · 교육이 함께 있으면 화면 전체를 \'휴가중입니다\' · \'출장중입니다\' · \'교육중입니다\' 로 바꿉니다 (누르면 1분 동안 일정판). 반차는 오전 · 오후로 판단합니다. 비우면 띄우지 않습니다.</div>' +
      '<label>날씨 지역 (이름 · 위도 · 경도)</label><div class="row3"><input id="fPlace" value="' + esc(S.place) + '"><input id="fLat" value="' + esc(S.lat) + '"><input id="fLon" value="' + esc(S.lon) + '"></div>' +
      '<label>칸 지정 (제목 · 시작 · 끝) — 보통은 자동</label><div class="row3">' + sel('fTitle', S.map.title, colPairs) + sel('fStart', S.map.start, colPairs) + sel('fEnd', S.map.end, colPairs) + '</div>' +
      '<div style="margin-top:8px">' + sel('fLoc', S.map.location, [['', '장소 칸: 자동']].concat(colPairs.slice(1))) + '</div>' +
      (sample ? '<div class="help">받은 데이터의 첫 일정 칸:</div><pre class="cols">' + esc(sample) + '</pre>' : '') +
      lockSection() + appSection() +
      '<div class="btns"><button id="fReset">처음 값으로</button><button class="primary" id="fSave">저장</button></div></div>');
    bindAppSection(); bindLockSection();
    bindNames();
    $('fCorner').addEventListener('input', function () {   // 바꾸는 즉시 모서리에 보여 준다 (저장 안 하면 되돌림)
      var v = parseFloat(this.value); if (isFinite(v)) document.documentElement.style.setProperty('--corner', Math.max(0, Math.min(120, v)) + 'px');
    });
    $('fSave').addEventListener('click', function () {
      var num = function (id, def) { var v = parseFloat($(id).value); return isFinite(v) ? v : def; };
      S = Object.assign({}, S, {
        url: $('fUrl').value.trim(),
        map: { title: $('fTitle').value, start: $('fStart').value, end: $('fEnd').value, location: $('fLoc').value },
        refreshMin: Math.max(1, Math.min(120, num('fRef', 5))), theme: $('fTheme').value, layout: $('fLayout').value,
        place: $('fPlace').value.trim() || DEFAULTS.place, lat: num('fLat', DEFAULTS.lat), lon: num('fLon', DEFAULTS.lon),
        dimFrom: num('fDimFrom', 19) | 0, dimTo: num('fDimTo', 7) | 0, corner: Math.max(0, Math.min(120, num('fCorner', 20))), me: $('fMe').value.trim(),
      });
      saveSettings(S); closeSheet(); applyTheme(); fit(); wakeUntil = 0; EVENTS = []; weather(true); refresh();
    });
    $('fReset').addEventListener('click', function () {
      if (!confirm('설정을 처음 값으로 되돌릴까요?')) return;
      localStorage.removeItem(KEY_SET); localStorage.removeItem(KEY_CACHE); location.reload();
    });
  }
  /* 내 이름: 여러 개 등록해 두고 눌러서 바꾼다 (누르면 바로 적용). 등록 칸은 일정에 나온 이름을 자동 완성 */
  function myNames() {
    var list = Array.isArray(S.names) ? S.names.slice() : [];
    if (S.me && list.indexOf(S.me) < 0) list.unshift(S.me);
    return list;
  }
  function setMe(name) {
    S = Object.assign({}, S, { me: name, names: myNames() }); saveSettings(S);
    if ($('fMe')) $('fMe').value = name;
    renderNames(); peekUntil = 0; renderBanner();
    toast(name ? '내 이름: ' + name : '휴가중 · 출장중 표시를 껐습니다');
  }
  function renderNames() {
    var box = $('meNames'); if (!box) return;
    box.innerHTML = myNames().map(function (n, i) {
      return '<span class="nm' + (n === S.me ? ' on' : '') + '"><button data-nm="' + i + '">' + esc(n) + '</button><b data-nx="' + i + '" title="목록에서 빼기">×</b></span>';
    }).join('') + '<span class="nm' + (!S.me ? ' on' : '') + '"><button data-nm="-1">표시 안 함</button></span>';
    [].forEach.call(box.querySelectorAll('[data-nm]'), function (b) {
      b.addEventListener('click', function () { var i = +b.dataset.nm; setMe(i < 0 ? '' : myNames()[i]); });
    });
    [].forEach.call(box.querySelectorAll('[data-nx]'), function (b) {
      b.addEventListener('click', function () {
        var list = myNames(), n = list[+b.dataset.nx];
        list.splice(+b.dataset.nx, 1);
        S = Object.assign({}, S, { names: list, me: S.me === n ? (list[0] || '') : S.me }); saveSettings(S);
        if ($('fMe')) $('fMe').value = S.me;
        renderNames(); renderBanner();
      });
    });
  }
  function bindNames() {
    renderNames();
    var add = function () {
      var n = $('meNew').value.trim(); if (!n) return;
      var list = myNames(); if (list.indexOf(n) < 0) list.push(n);
      S = Object.assign({}, S, { names: list }); $('meNew').value = '';
      setMe(n);
    };
    $('meAdd').addEventListener('click', add);
    $('meNew').addEventListener('keydown', function (e) { if (e.key === 'Enter') add(); });
  }
  function appInfo() { try { return JSON.parse(APP.info()); } catch (e) { return {}; } }
  function appSection() {
    if (!APP) return '<label>화면 켜짐 유지</label><div class="help">브라우저에서는 화면 꺼짐 방지를 요청만 합니다 (' +
      ('wakeLock' in navigator ? '지원됨' : '이 브라우저는 지원 안 함') + '). 늘 켜 두려면 APK 로 설치하세요.</div>';
    var i = appInfo();
    return '<label>앱 (버전 ' + esc(i.version || '?') + ')</label>' +
      '<div class="help">잠금 화면: 잠금을 켜면 전원을 켤 때 · 화면이 다시 켜질 때 · 풀림 시간이 끝날 때 일정판이 잠긴 채로 맨 위에 뜨고, ' +
      '사원증 · PIN 으로 풀면 물러나서 원래 화면이 나옵니다 (● 버튼은 원래 런처).<br>다른 앱 위에 표시: ' +
      (i.overlay ? '허용됨 ✓' : '<b style="color:#e17100">허용 필요</b> — 이게 있어야 일정판이 다시 맨 위에 뜹니다') +
      '<br>화면은 일정판이 떠 있는 동안 꺼지지 않습니다.</div>' +
      '<div class="btns"><button id="aOverlay">다른 앱 위 표시</button><button id="aSys">안드로이드 설정</button></div>' +
      (APP.updateState ? '<label>자동 업데이트</label><div class="help" id="upText"></div><div class="btns"><button id="upAllow">자동 설치 허용</button><button id="upNow">지금 업데이트</button></div>' : '') +
      lanSection();
  }
  function updState() { try { return JSON.parse(APP.updateState()) || {}; } catch (e) { return {}; } }
  function renderUpd() {
    var el = $('upText'); if (!el) return;
    var u = updState();
    el.innerHTML = (u.allowed ? '자동 설치: 허용됨 ✓ — 새 버전이 나오면 일정판을 3분 이상 안 만질 때 알아서 설치하고 다시 뜹니다.'
      : '<b style="color:#e17100">자동 설치: 허용 필요</b> — [자동 설치 허용] 을 누르고 <b>이 출처 허용</b>을 켜 주세요 (한 번만).') +
      (u.status ? '<br>' + esc(u.status) : '') + (u.at ? '<br>마지막 확인 ' + esc(agoText(u.at)) : '');
    $('upAllow').hidden = !!u.allowed;
  }
  function lanSection() {
    var l = lanInfo();
    if (!l.code) return '';
    var addrs = (l.addresses || []).map(function (a) { return esc(a); }).join('<br>') || '(랜 주소 없음 — 케이블을 확인하세요)';
    return '<label>PC 직접 연결 (랜 케이블)</label><div class="help">연결 코드 <b style="font-size:20px;color:var(--t1)">' + esc(l.code) + '</b>' +
      ' — PC 의 dswcal(cert.bat 화면 → 토스 프론트 일정판 → 랜 직접)에 넣습니다. 받는 중: ' + (l.on ? '예 (포트 ' + esc(l.port) + ')' : '아니오') +
      (l.lastAt ? ' · 마지막으로 받은 때 ' + esc(agoText(l.lastAt)) + ' (' + esc(l.lastFrom) + ')' : '') +
      '<br>랜으로 받으려면 위의 일정판 주소를 비워 두세요.<br>이 기기 주소:<br>' + addrs + '</div>';
  }
  function bindAppSection() {
    if (!APP) return;
    $('aOverlay').addEventListener('click', function () { APP.openOverlaySettings(); });
    $('aSys').addEventListener('click', function () { APP.openSettings(); });
    if ($('upNow')) {
      $('upAllow').addEventListener('click', function () { APP.allowUpdates(); });
      $('upNow').addEventListener('click', function () { if (!updState().allowed) { APP.allowUpdates(); return; } toast('새 버전을 확인합니다…'); APP.updateNow(); });
      renderUpd();
    }
  }

  /* ── 잠금 (사원증 · PIN) ──────────────────────────────────────────────────────────
     잠금을 켜면 일정판은 그대로 보이고 [설정] · 다른 앱 열기만 잠긴다. 앱은 늘 카드를 기다리다가(NFC)
     등록한 사원증을 대면 정한 시간(기본 5분) 동안 풀린다. 사원증이 없으면 PIN(숫자 4~8자리)으로.
     카드 번호 · PIN 원문은 저장하지 않고 SHA-256 값만 이 기기에 둔다. 완전 잠금(기기 관리자)이면 잠긴 동안 앱을 못 빠져나간다. */
  var KEY_LOCK = 'tfcal.lock';
  var L = (function () { try { return JSON.parse(localStorage.getItem(KEY_LOCK) || '{}') || {}; } catch (e) { return {}; } })();
  L.cards = L.cards || []; L.min = L.min || 5;
  var lastTouch = Date.now();                     // 자동 잠금: 일정판을 마지막으로 만진 때 (다른 앱에 있던 시간은 세지 않는다)
  window.addEventListener('pointerdown', function () { lastTouch = Date.now(); }, true);
  // 잠금 화면: 한 번 풀면 화면이 꺼지거나(기기) 일정판이 절전에 들어갈 때까지 풀린 채로 둔다 (시간 제한 없음)
  var unlocked = false, registering = null, lockScreenOn = null;
  function saveLock() { localStorage.setItem(KEY_LOCK, JSON.stringify(L)); }
  function sha(text) {
    if (window.crypto && crypto.subtle) {
      return crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)).then(function (b) {
        return Array.prototype.map.call(new Uint8Array(b), function (x) { return (x < 16 ? '0' : '') + x.toString(16); }).join('');
      });
    }
    var h = 0; for (var i = 0; i < text.length; i++) h = (h * 31 + text.charCodeAt(i)) | 0;     // (보안 문맥이 아닐 때만 — 앱은 https 라 위를 쓴다)
    return Promise.resolve('x' + (h >>> 0).toString(16));
  }
  function lockOn() { return !!(L.on && L.pin); }
  function isLocked() { return lockOn() && !unlocked; }
  function nfcState() { try { return APP && APP.nfcState ? APP.nfcState() : 'none'; } catch (e) { return 'none'; } }
  function standReader() { try { return !!(APP && APP.spState && APP.spState() === 'ok'); } catch (e) { return false; } }
  function canReadCard() { return standReader() || nfcState() === 'on'; }
  function syncLock() {
    var locked = isLocked();
    document.body.classList.toggle('locked', locked);
    document.body.classList.toggle('unlocked', lockOn() && !locked);
    if (APP && APP.cardWait) { try { APP.cardWait(lockOn() || !!registering); } catch (e) { /* 무시 */ } }   // 잠금을 쓰면 늘 카드를 기다린다
    if (APP && APP.setLocked) { try { APP.setLocked(locked); } catch (e) { /* 무시 */ } }
    if (APP && APP.setKiosk) { try { APP.setKiosk(!lockOn()); } catch (e) { /* 무시 */ } }   // 잠금을 끄면 일정판 전용 화면: ◀ ● ■ 로 나가도 다시 뜬다
    // 화면이 꺼질 때 · 절전 시각에 일정판을 앞으로 (잠금을 안 켰어도). 잠금이 켜져 있으면 잠긴 채로 뜬다
    if (APP && APP.lockScreen && lockScreenOn !== true) { lockScreenOn = true; try { APP.lockScreen(true); } catch (e) { /* 무시 */ } }
    if (APP && APP.setSleepHours && lockScreenOn) { try { APP.setSleepHours(+S.dimFrom, +S.dimTo); } catch (e) { /* 무시 */ } }
    var el = $('lockBtn');
    if (el) {
      el.hidden = !lockOn();
      el.innerHTML = locked ? LOCK_IC + '<span>잠김 · 사원증을 대면 풀립니다</span>' : UNLOCK_IC + '<span>풀림 · 누르면 잠금</span>';
    }
    $('appsBtn').hidden = !(APP && lockOn() && !locked);
  }
  var LOCK_IC = '<svg viewBox="0 0 24 24"><rect x="4.5" y="10.5" width="15" height="10" rx="2.5"/><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"/></svg>';
  var UNLOCK_IC = '<svg viewBox="0 0 24 24"><rect x="4.5" y="10.5" width="15" height="10" rx="2.5"/><path d="M8 10.5V7.5a4 4 0 0 1 7.6-1.7"/></svg>';
  function unlock(who, leave) {   // leave: 사원증으로 풀면 메인 화면(원래 런처)으로 넘어간다
    unlocked = true;
    syncLock();
    lastTouch = Date.now();
    toast('🔓 ' + (who ? who + ' · ' : '') + '풀렸습니다');
    if (!pendingAfterUnlock) closeSheet();          // PIN 숫자판 · 사원증 등록 창을 닫는다
    if (pendingAfterUnlock) { var f = pendingAfterUnlock; pendingAfterUnlock = null; closeSheet(); f(); return; }
    // PIN 으로 풀면 일정판에 그대로, 사원증으로 풀면 메인 화면으로. 화면이 꺼지거나 절전에 들어가면 다시 잠긴다
    if (leave && APP && APP.dismiss) setTimeout(function () { closeSheet(); APP.dismiss(0); }, 700);
  }
  function relock() { unlocked = false; syncLock(); }
  var pendingAfterUnlock = null;
  /* 잠겨 있으면 풀 때까지 기다렸다가 f 를 한다 (사원증 또는 PIN) */
  function withUnlock(f) {
    if (!isLocked()) { if (f) f(); return; }
    pendingAfterUnlock = f || null;
    pinSheet('잠겨 있습니다', '사원증을 대거나 PIN 을 누르세요', function (pin) {
      return sha('tfcal-pin:' + pin).then(function (h) { if (h === L.pin) { unlock(''); return true; } return false; });
    });
  }
  /* 숫자판 창 — check(pin) 이 true 를 돌려주면 닫는다 */
  function pinSheet(title, sub, check) {
    var pin = '';
    openSheet('<div class="pin"><div class="pin-ic">' + LOCK_IC + '</div><h2>' + esc(title) + '</h2><div class="sub" id="pinSub">' + esc(sub) + '</div>' +
      '<div class="pin-dots" id="pinDots"></div><div class="pin-pad">' +
      [1, 2, 3, 4, 5, 6, 7, 8, 9, '지움', 0, '확인'].map(function (k) { return '<button data-k="' + k + '">' + k + '</button>'; }).join('') + '</div></div>');
    function dots() { $('pinDots').innerHTML = pin.split('').map(function () { return '<i></i>'; }).join('') || '<span>숫자 4~8자리</span>'; }
    dots();
    [].forEach.call(document.querySelectorAll('.pin-pad button'), function (b) {
      b.addEventListener('click', function () {
        var k = b.dataset.k;
        if (k === '지움') pin = pin.slice(0, -1);
        else if (k === '확인') {
          if (pin.length < 4) { $('pinSub').textContent = '4자리 이상 누르세요'; return; }
          Promise.resolve(check(pin)).then(function (ok) {
            if (ok) return;
            pin = ''; dots(); $('pinSub').textContent = 'PIN 이 맞지 않습니다';
            var c = document.querySelector('.pin'); c.classList.remove('shake'); void c.offsetWidth; c.classList.add('shake');
          });
          return;
        } else if (pin.length < 8) pin += k;
        dots();
      });
    });
  }
  /* 카드를 읽으면 안드로이드가 부른다 (늘 기다리는 중) */
  function onCard(hex) {
    sha('tfcal-card:' + String(hex).toLowerCase()).then(function (h) {
      if (registering) { var r = registering; registering = null; syncLock(); r(h); return; }
      if (!lockOn()) return;
      var c = L.cards.filter(function (x) { return x.h === h; })[0];
      if (c) { if (sleeping || !$('sleep').hidden) { wakeUntil = Date.now() + 60000; sleepTick(new Date(), false); }
        if (!$('fs').hidden) { unlock(c.name, false); peekUntil = Date.now() + 60000; renderBanner(); }   // 휴가중 화면에서 찍으면 세부 일정
        else unlock(c.name, true); }                                                                     // 일정판에서 찍으면 메인 화면
      else toast('등록되지 않은 카드입니다', true);
    });
  }
  var toastT = 0;
  function toast(t, bad) {
    var el = $('toast'); el.textContent = t; el.className = 'toast on' + (bad ? ' bad' : '');
    clearTimeout(toastT); toastT = setTimeout(function () { el.className = 'toast'; }, 3000);
  }
  function lockSection() {
    var n = nfcState(), cam = -1, owner = false;
    try { cam = APP && APP.cameraCount ? APP.cameraCount() : -1; owner = APP && APP.isDeviceOwner ? APP.isDeviceOwner() : false; } catch (e) { /* 무시 */ }
    var nfcTxt = standReader() ? '<b style="color:var(--green,#03b26c)">받침 리더 ✓</b> — 잠긴 동안 계속 기다리다가 받침의 대는 표시(📶)에 사원증을 대면 풀립니다'
      : { none: '<b style="color:var(--red)">없음</b> — 이 기기의 카드 리더를 쓸 수 없습니다 (PIN 으로만 풀 수 있습니다)',
      off: '<b style="color:#e17100">꺼짐</b> — 아래 [NFC 켜기] 로 켜세요', on: '<b style="color:var(--green,#03b26c)">켜짐</b> — 카드를 읽을 수 있습니다' }[n];
    return '<label>잠금 (사원증 · PIN)</label><div class="help">카드 리더: ' + nfcTxt + (APP ? ' · 카메라 ' + (cam >= 0 ? cam + '개' : '?') : ' · 브라우저에서는 카드를 읽을 수 없습니다') + '</div>' +
      '<div class="row3"><select id="lkOn"><option value="">잠금 끔</option><option value="1"' + (L.on ? ' selected' : '') + '>잠금 켬</option></select>' +
      '<input id="lkMin" type="number" min="1" max="120" value="' + esc(L.min) + '" title="자동 잠금(분)"><button class="lk-b" id="lkPin">' + (L.pin ? 'PIN 바꾸기' : 'PIN 등록') + '</button></div>' +
      '<div class="help">가운데: 자동 잠금(분) — 풀린 뒤 <b>일정판을 이만큼 안 만지면</b> 잠깁니다. 다른 앱을 쓰는 동안은 세지 않고, 일정판으로 돌아오면 다시 셉니다. 기기 화면이 꺼지거나 절전(' + (+S.dimFrom) + '시~' + (+S.dimTo) + '시)에 들어가면 바로 잠깁니다. 잠금을 켜려면 PIN 을 먼저 등록하세요.</div>' +
      '<div class="cards">' + (L.cards.length ? L.cards.map(function (c, i) {
        return '<div class="card-r"><span>💳 ' + esc(c.name) + '</span><small>' + esc(c.at || '') + '</small><button data-del="' + i + '">지우기</button></div>'; }).join('') : '<div class="help">등록한 사원증이 없습니다</div>') + '</div>' +
      '<div class="btns" style="margin-top:10px"><button id="lkAdd">사원증 등록</button>' + (n === 'off' ? '<button id="lkNfc">NFC 켜기</button>' : '') +
        (APP && APP.spProbe ? '<button id="lkSp">받침 카드 리더 점검</button>' : '') + '</div>' +
      '<div class="help">완전 잠금(잠긴 동안 앱을 못 빠져나감): ' + (owner ? '켜짐 <button class="lk-b" id="lkOwnerOff">완전 잠금 해제</button>'
        : '꺼짐 — 쓰려면 PC 에서 한 번 <code>adb shell dpm set-device-owner kr.tossfront.calendar/.AdminReceiver</code>') + '</div>';
  }
  function spProbe() {
    openSheet('<h2>받침 카드 리더 점검</h2><div class="help">받침 속 보안 칩에 이 앱이 직접 연결되는지 봅니다. 연결되면 <b>15초 동안</b> RF 를 지켜보니, 그동안 사원증을 받침의 <b>대는 표시(📶)</b> 위에 올려 두세요.</div><pre class="cols" id="spOut" style="max-height:52vh">점검 중…</pre>' +
      '<div class="btns"><button id="spAgain">다시 점검</button><button class="primary" id="spClose">닫기</button></div>');
    $('spClose').addEventListener('click', closeSheet);
    $('spAgain').addEventListener('click', function () { $('spOut').textContent = '점검 중…'; APP.spProbe(); });
    APP.spProbe();
  }
  function bindLockSection() {
    if ($('lkSp')) $('lkSp').addEventListener('click', spProbe);
    $('lkPin').addEventListener('click', function () {
      pinSheet(L.pin ? '새 PIN' : 'PIN 등록', '숫자 4~8자리를 누르고 [확인]', function (p1) {
        pinSheet('한 번 더', '같은 PIN 을 다시 누르세요', function (p2) {
          if (p1 !== p2) return false;
          return sha('tfcal-pin:' + p1).then(function (h) { L.pin = h; saveLock(); toast('PIN 을 등록했습니다'); openSettings(); return true; });
        });
        return true;
      });
    });
    $('lkMin').addEventListener('change', function () { L.min = Math.max(1, Math.min(120, parseInt(this.value, 10) || 5)); saveLock(); });
    $('lkOn').addEventListener('change', function () {
      if (this.value && !L.pin) { this.value = ''; toast('먼저 PIN 을 등록하세요', true); return; }
      L.on = !!this.value; saveLock(); unlocked = true; syncLock();
      if (L.on && APP && !appInfo().overlay) setTimeout(function () { toast('잠금 화면으로 쓰려면 설정 → 앱 칸의 [다른 앱 위 표시] 를 허용하세요', true); }, 3200);
      toast(L.on ? '잠금을 켰습니다 — 일정판을 ' + (L.min || 5) + '분 안 만지거나 화면이 꺼지면 잠깁니다' : '잠금을 껐습니다');
    });
    $('lkAdd').addEventListener('click', function () {
      if (!canReadCard()) { toast(nfcState() === 'off' ? 'NFC 를 먼저 켜세요' : '이 기기에서는 카드를 읽을 수 없습니다', true); return; }
      openSheet('<div class="pin"><div class="pin-ic card-wait">' + CARD_IC + '</div><h2>사원증 등록</h2><div class="sub">' +
        (standReader() ? '등록할 사원증을 받침 앞쪽의 <b>대는 표시(📶)</b> 위에 대 주세요' : '등록할 사원증을 카드 리더에 대 주세요') + '<br>(삑 소리가 나면 읽은 것입니다)</div>' +
        (standReader() ? '<pre class="cols" id="cardTrace" style="text-align:left;margin-top:14px;max-height:34vh">' + esc(TRACE.join('\n') || '받침 리더를 여는 중…') + '</pre>' : '') + '</div>');
      registering = function (h) {
        if (L.cards.some(function (c) { return c.h === h; })) { toast('이미 등록된 카드입니다', true); openSettings(); return; }
        var name = (prompt('이 카드의 이름 (예: 조세영 사원증)', (S.me || '') + ' 사원증') || '').trim() || '사원증';
        var d = new Date();
        L.cards.push({ h: h, name: name, at: (d.getMonth() + 1) + '/' + d.getDate() + ' 등록' }); saveLock();
        toast('💳 ' + name + ' 을 등록했습니다'); openSettings();
      };
      syncLock();
    });
    [].forEach.call(document.querySelectorAll('[data-del]'), function (b) {
      b.addEventListener('click', function () {
        var c = L.cards[+b.dataset.del];
        if (c && confirm(c.name + ' 을 지울까요?')) { L.cards.splice(+b.dataset.del, 1); saveLock(); openSettings(); }
      });
    });
    if ($('lkNfc')) $('lkNfc').addEventListener('click', function () { APP.openNfcSettings(); });
    if ($('lkOwnerOff')) $('lkOwnerOff').addEventListener('click', function () {
      if (confirm('완전 잠금을 끌까요? (다시 켜려면 PC 에서 adb 명령을 다시 해야 합니다)')) { APP.clearDeviceOwner(); toast('완전 잠금을 껐습니다'); }
    });
  }
  var CARD_IC = '<svg viewBox="0 0 24 24"><rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="M3 10h18M7 15h4"/></svg>';
  $('openSettings').addEventListener('click', function () { withUnlock(openSettings); });
  $('lockBtn').addEventListener('click', function () { if (isLocked()) withUnlock(null); else relock(); });   // 풀면 물러난다 (잠금 화면)
  $('appsBtn').addEventListener('click', function () { withUnlock(function () { if (APP.dismiss) APP.dismiss(0); else APP.openLauncher(); }); });
  var MOON_IC = '<svg viewBox="0 0 24 24"><path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></svg>';
  var SUN_IC = '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="4.2"/><path d="M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M5.3 18.7l1.4-1.4M17.3 6.7l1.4-1.4"/></svg>';
  $('themeBtn').addEventListener('click', function () { S.theme = isDark() ? 'light' : 'dark'; saveSettings(S); applyTheme(); });
  (function () {                                       // 설정 단추를 못 찾을 때: 시계를 3초 누르고 있으면 열린다
    var t = 0;
    $('time').addEventListener('pointerdown', function () { t = setTimeout(function () { withUnlock(openSettings); }, 3000); });
    ['pointerup', 'pointerleave', 'pointercancel'].forEach(function (n) { $('time').addEventListener(n, function () { clearTimeout(t); }); });
  })();
  function applyCorner() { document.documentElement.style.setProperty('--corner', Math.max(0, Math.min(120, +S.corner || 0)) + 'px'); }
  function isDark() {
    if (S.theme === 'auto') { var h = new Date().getHours(); return h >= 18 || h < 7; }
    return S.theme === 'dark';
  }
  function applyTheme() {
    applyCorner();
    document.body.classList.toggle('dark', isDark());
    document.querySelector('meta[name=theme-color]').setAttribute('content', isDark() ? '#101013' : '#f2f4f6');
    var tb = $('themeBtn'); if (tb) tb.innerHTML = isDark() ? SUN_IC : MOON_IC;
  }

  // ── 날씨 (Open-Meteo, 키 없음) — tv-dashboard 쉬는 화면과 같은 문구·아이콘 ──
  var WX_TEXT = { 0: '맑음', 1: '대체로 맑음', 2: '구름 조금', 3: '흐림', 45: '안개', 48: '안개', 51: '이슬비', 53: '이슬비', 55: '이슬비',
    56: '얼음비', 57: '얼음비', 61: '비', 63: '비', 65: '큰비', 66: '얼음비', 67: '얼음비', 71: '눈', 73: '눈', 75: '큰눈', 77: '싸락눈',
    80: '소나기', 81: '소나기', 82: '강한 소나기', 85: '소낙눈', 86: '소낙눈', 95: '뇌우', 96: '뇌우', 99: '뇌우' };
  function wxIcon(code, day) {
    var k = code <= 1 ? (day ? 'sun' : 'moon') : code <= 2 ? (day ? 'psun' : 'pmoon') : code <= 3 ? 'cloud'
      : code <= 48 ? 'fog' : code <= 67 || (code >= 80 && code <= 82) ? 'rain' : code <= 77 || code === 85 || code === 86 ? 'snow' : 'storm';
    var P = {
      sun: '<circle cx="12" cy="12" r="4.2"/><path d="M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M5.3 18.7l1.4-1.4M17.3 6.7l1.4-1.4"/>',
      moon: '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>',
      psun: '<circle cx="8" cy="9" r="3.2"/><path d="M8 2.5v1.5M2.5 9H4M4.1 5.1l1.1 1.1"/><path d="M9 19h9a3.5 3.5 0 0 0 .6-6.95A5 5 0 0 0 9.2 11.5 3.75 3.75 0 0 0 9 19z"/>',
      pmoon: '<path d="M11 8.5A5 5 0 1 1 5.2 3.3 4 4 0 0 0 11 8.5z"/><path d="M9 19h9a3.5 3.5 0 0 0 .6-6.95A5 5 0 0 0 9.2 11.5 3.75 3.75 0 0 0 9 19z"/>',
      cloud: '<path d="M7 18h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 9.6 4.25 4.25 0 0 0 7 18z"/>',
      fog: '<path d="M7 14h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 5.6 4.25 4.25 0 0 0 7 14z"/><path d="M5 18h14M7 21h10"/>',
      rain: '<path d="M7 15h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 6.6 4.25 4.25 0 0 0 7 15z"/><path d="M9 18l-1 3M13 18l-1 3M17 18l-1 3"/>',
      snow: '<path d="M7 15h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 6.6 4.25 4.25 0 0 0 7 15z"/><path d="M9 18.5h.01M12.5 20.5h.01M16 18.5h.01M10.5 21.5h.01M14.5 21.5h.01"/>',
      storm: '<path d="M7 14h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 5.6 4.25 4.25 0 0 0 7 14z"/><path d="M13 14l-2.5 4h3l-2 4"/>'
    };
    return '<svg viewBox="0 0 24 24">' + P[k] + '</svg>';
  }
  var wxAt = 0;
  function paintWx(j) {
    var c = j.current, code = c.weather_code | 0;
    $('wxIco').innerHTML = wxIcon(code, c.is_day !== 0);
    $('wxTemp').textContent = Math.round(c.temperature_2m) + '°';
    $('wxDesc').textContent = (WX_TEXT[code] || '') + (j.daily ? ' · ' + Math.round(j.daily.temperature_2m_max[0]) + '° / ' + Math.round(j.daily.temperature_2m_min[0]) + '°' : '');
  }
  function weather(force) {
    if (!force && Date.now() - wxAt < 20 * 60000) return;
    var u = 'https://api.open-meteo.com/v1/forecast?latitude=' + S.lat + '&longitude=' + S.lon +
      '&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min&timezone=Asia%2FSeoul&forecast_days=1';
    fetch(u).then(function (r) { return r.json(); }).then(function (j) {
      if (!j || !j.current) throw new Error('bad');
      wxAt = Date.now(); paintWx(j);
      try { localStorage.setItem('tfcal.wx', JSON.stringify({ at: wxAt, j: j })); } catch (e) { /* 무시 */ }
    }).catch(function () {
      try { var c = JSON.parse(localStorage.getItem('tfcal.wx') || 'null'); if (c && Date.now() - c.at < 6 * 3600000) { paintWx(c.j); return; } } catch (e) { /* 무시 */ }
      $('wx').style.visibility = 'hidden';            // 못 받으면 칸을 비워 둔다
    });
  }

  // ── 화면 꺼짐 막기 ──
  function wake() {
    if (!('wakeLock' in navigator) || document.visibilityState !== 'visible') return;
    navigator.wakeLock.request('screen').catch(function () { /* 권한 없음 — 기기 설정으로 */ });
  }
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'visible') { wake(); poll(); } });

  // ── 시작 ──
  function schedule() { /* 일정은 poll() 이 스스로 다음 차례를 잡는다 */ }
  setInterval(function () { weather(false); }, 10 * 60000);
  applyTheme(); fit();
  if (S.url) loadCache();
  tick(); setInterval(tick, 1000);
  (document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve()).then(function () { renderMonth(); });
  poll(); weather(true); wake(); syncLock();
  /* 앱(APK)인데 기본 홈으로 지정돼 있지 않으면 한 번 묻는다 — 지정하면 동그라미(홈) 단추를 눌러도 일정판으로 돌아오고, 켜면 바로 뜬다 */
  setTimeout(function () {   // 자동 업데이트: 처음 한 번 허용을 묻는다
    if (!APP || !APP.updateState || updState().allowed || isLocked() || !$('sheet').hidden || !$('sleep').hidden || !$('kbd').hidden || localStorage.getItem('tfcal.updAsk')) return;
    localStorage.setItem('tfcal.updAsk', '1');
    openSheet('<div class="pin"><h2>자동 업데이트를 켤까요?</h2><div class="sub">새 버전이 나오면 일정판이 알아서 설치하고 다시 뜹니다.<br>다음 창에서 <b>이 출처 허용</b>을 한 번만 켜 주세요.</div>' +
      '<div class="form"><div class="btns"><button id="uLater">나중에</button><button class="primary" id="uSet">허용하러 가기</button></div></div></div>');
    $('uLater').addEventListener('click', closeSheet);
    $('uSet').addEventListener('click', function () { closeSheet(); APP.allowUpdates(); });
  }, 9000);
  setTimeout(function () {
    if (!APP || !APP.info) return;
    var i = appInfo(), last = +(localStorage.getItem('tfcal.overlayAsk') || 0);
    if (!lockOn() || i.overlay || Date.now() - last < 12 * 3600000 || !$('sheet').hidden) return;
    localStorage.setItem('tfcal.overlayAsk', String(Date.now()));
    openSheet('<div class="pin"><div class="pin-ic">' + LOCK_IC + '</div>' +
      '<h2>잠금 화면으로 쓰려면</h2><div class="sub">화면이 다시 켜질 때 일정판이 맨 위에 뜨려면<br><b>다른 앱 위에 표시</b>를 허용해야 합니다.<br>다음 창에서 <b>오늘의 일정</b>을 켜 주세요.</div>' +
      '<div class="form"><div class="btns"><button id="hLater">나중에</button><button class="primary" id="hSet">허용하러 가기</button></div></div></div>');
    $('hLater').addEventListener('click', closeSheet);
    $('hSet').addEventListener('click', function () { closeSheet(); APP.openOverlaySettings(); });
  }, 4000);
  addEventListener('online', function () { poll(); weather(true); });
  if (!APP && 'serviceWorker' in navigator && (location.protocol === 'https:' || location.hostname === 'localhost')) {
    navigator.serviceWorker.register('sw.js').catch(function () { /* 무시 */ });
  }

  /* ── PC 키보드 패드 (블루투스 키보드) ──
     일정판을 오른쪽으로 밀면 나오고 왼쪽으로 밀면 돌아간다 (잠겨 있어도). 버튼은 키보드 설정 사이트가 Firestore 에 저장한 것을 받는다 */
  var FS_BASE = localStorage.getItem('tfcal.fsBase') || 'https://firestore.googleapis.com/v1/projects/calandar-80762/databases/(default)/documents';
  var KEYS = null, KBD_ST = {};
  function boardName() {
    var b = boardBase(), m = b && b.indexOf(DEFAULT_DB + '/') === 0 && /\/tossfront\/([a-z0-9_-]{8,40})$/.exec(b);
    return m ? m[1] : '';
  }
  function keysList() {
    if (KEYS && KEYS.length) return KEYS;
    try { var c = JSON.parse(localStorage.getItem('tfcal.keys') || 'null'); if (c && c.board === boardName() && c.list && c.list.length) return c.list; } catch (e) { /* 무시 */ }
    return (window.KBD && KBD.DEFAULT) || [];
  }
  function fetchKeys() {
    var n = boardName(); if (!n) return Promise.resolve();
    return fetch(FS_BASE + '/tossfront/' + n, { cache: 'no-store' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (d) {
      var raw = d && d.fields && d.fields.buttons && d.fields.buttons.stringValue;
      if (!raw) return;
      var list = JSON.parse(raw);
      if (!Array.isArray(list)) return;
      var same = JSON.stringify(list) === JSON.stringify(KEYS);
      KEYS = list;
      try { localStorage.setItem('tfcal.keys', JSON.stringify({ board: n, list: list })); } catch (e) { /* 무시 */ }
      if (!same && !$('kbd').hidden) renderKbd();
    }).catch(function () { /* 인터넷이 끊기면 저장해 둔 것 */ });
  }
  function kbdState() { try { return JSON.parse(APP && APP.kbdState ? APP.kbdState() : '{}') || {}; } catch (e) { return {}; } }
  function renderKbdState() {
    var st = APP ? KBD_ST : { why: '앱에서만 됩니다' }, el = $('kbdState');
    var on = st.connected, bad = !on && !st.connecting && !st.step && st.why, pcs = st.paired || [];
    el.textContent = on ? '연결됨 · ' + (st.host || 'PC') : st.connecting ? st.connecting + ' 에 연결하는 중…' : st.step ? st.step : bad ? st.why
      : !st.registered ? '준비 중' : st.ble && pcs.length ? 'PC 를 기다리는 중 · 켜져 있으면 스스로 붙습니다' : pcs.length ? '페어링만 됨 · 아래 PC 를 눌러 연결하세요'
      : st.old ? '예전 페어링은 못 씁니다 · PC 와 이 기기에서 서로 지운 뒤 [새 PC 연결]' : '[새 PC 연결] 을 누르세요';
    el.className = on ? 'on' : bad ? 'bad' : '';
    var acts = '';
    if (APP && APP.kbdState) {
      (st.paired || []).forEach(function (p) { acts += '<button class="pc" data-pc="' + esc(p.address) + '">' + esc(p.name) + ' 연결</button>'; });
      acts += '<button id="kbdNew">새 PC 연결</button><button id="kbdBt">블루투스 설정</button><button id="kbdLogBtn">진단 기록</button>' + (st.deaths && APP.openDeveloperSettings ? '<button id="kbdWhy">죽은 이유 찾기</button>' : '');
    }
    $('kbdActs').innerHTML = acts;
    [].forEach.call(document.querySelectorAll('#kbdActs [data-pc]'), function (b) { b.addEventListener('click', function () { APP.kbdConnect(b.dataset.pc); toast(b.textContent.replace(' 연결', '') + ' 에 연결하는 중…'); }); });
    if ($('kbdNew')) $('kbdNew').addEventListener('click', function () {
      APP.kbdDiscoverable();
      toast(KBD_ST.ble ? 'PC 의 장치 추가 › Bluetooth 에서 "Toss Keyboard" 를 고르세요 — 이 화면 위에 알림이 내려오면 [페어링 및 연결] 을 누릅니다'
        : '2분 동안 PC 에서 보입니다 — PC 의 장치 추가 › Bluetooth 에서 "' + (KBD_ST.me || '이 기기 이름') + '" 를 고르세요');
    });
    if ($('kbdBt')) $('kbdBt').addEventListener('click', function () { APP.openBluetoothSettings(); });
    if ($('kbdWhy')) $('kbdWhy').addEventListener('click', function () {
      toast('개발자 옵션 맨 위 [버그 신고] → 알림이 오면 눌러서 [블루투스가 죽은 이유 보기] 로 공유하세요');
      setTimeout(function () { APP.openDeveloperSettings(); }, 2600);
    });
    if ($('kbdLogBtn')) $('kbdLogBtn').addEventListener('click', function () { $('kbdLog').hidden = !$('kbdLog').hidden; KBD_ST = kbdState(); renderKbdState(); });
    if (!$('kbdLog').hidden) {
      $('kbdLog').textContent = ['이 기기 이름: ' + (st.me || '?') + ' · 등록 ' + (st.registered ? '됨' : '안 됨') + ' · 페어링된 PC ' + pcs.length + '대 · 지금 ' + new Date().toTimeString().slice(0, 8)].concat(st.trace || []).join('\n');
      $('kbdLog').scrollTop = $('kbdLog').scrollHeight;
    }
  }
  function renderKbd() {
    var list = keysList();
    $('kbdGrid').innerHTML = list.map(function (k, i) {
      return '<button data-k="' + i + '"><span class="ki">' + (window.KBD ? KBD.icon(k.icon) : '') + '</span><span class="kl">' + esc(k.label || '') + '</span></button>';
    }).join('');
    [].forEach.call(document.querySelectorAll('#kbdGrid [data-k]'), function (b) {
      b.addEventListener('click', function () {
        var k = list[+b.dataset.k]; if (!k) return;
        if (!(APP && APP.kbdSend)) { toast('토스 프론트 앱에서만 키를 보낼 수 있습니다', true); return; }
        var r = APP.kbdSend(JSON.stringify(k.seq || []));
        if (r) toast(r, true); else { b.classList.add('hit'); setTimeout(function () { b.classList.remove('hit'); }, 180); }
      });
    });
    KBD_ST = kbdState(); renderKbdState();
  }
  function kbdOpen() {
    if (!$('kbd').hidden) return;
    console.log('TFCAL_KBD open');
    var el = $('kbd'); el.hidden = false; el.className = 'kbd kbd-in';
    renderKbd(); fetchKeys();
    if (APP && APP.kbdStart) { try { APP.kbdStart(); } catch (e) { /* 무시 */ } }
  }
  function kbdClose() {
    var el = $('kbd'); if (el.hidden) return;
    el.className = 'kbd kbd-out'; setTimeout(function () { el.hidden = true; el.className = 'kbd'; }, 200);
  }
  (function () {   // 화면 확대 막기: 벽걸이 화면이라 확대가 필요 없고, 한 번 커지면 되돌리기 어렵다
    function stop(e) { if (e.cancelable) e.preventDefault(); }
    ['touchstart', 'touchmove'].forEach(function (t) { document.addEventListener(t, function (e) { if (e.touches.length > 1) stop(e); }, { capture: true, passive: false }); });
    ['gesturestart', 'gesturechange', 'dblclick'].forEach(function (t) { document.addEventListener(t, stop, { capture: true, passive: false }); });
    document.addEventListener('wheel', function (e) { if (e.ctrlKey) stop(e); }, { capture: true, passive: false });
    var vv = window.visualViewport, meta = document.querySelector('meta[name=viewport]'), base = meta && meta.content, busy = 0;
    if (vv && meta) vv.addEventListener('resize', function () {      // 그래도 커졌으면 원래 크기로
      if (vv.scale < 1.01 || busy) return;
      busy = 1; console.log('TFCAL_ZOOM ' + vv.scale.toFixed(2));
      meta.content = base + ', shrink-to-fit=no'; setTimeout(function () { meta.content = base; scrollTo(0, 0); busy = 0; }, 60);
      if (APP && APP.resetZoom) APP.resetZoom();
    });
  })();
  (function () {   // 가로로 밀기: 오른쪽 → 키보드, 왼쪽 → 일정판
    var x0 = null, y0 = 0, t0 = 0, moved = false;
    window.addEventListener('pointerdown', function (e) {
      if (!$('sheet').hidden || !$('sleep').hidden) { x0 = null; return; }
      x0 = e.clientX; y0 = e.clientY; t0 = Date.now(); moved = false;
    }, true);
    window.addEventListener('pointerup', function (e) {
      if (x0 == null) return;
      var dx = e.clientX - x0, dy = e.clientY - y0; x0 = null;
      if (Math.abs(dx) < 110 || Math.abs(dy) > Math.abs(dx) * 0.6 || Date.now() - t0 > 900) return;
      moved = true;
      if (dx > 0 && $('kbd').hidden) kbdOpen(); else if (dx < 0 && !$('kbd').hidden) kbdClose(); else moved = false;
    }, true);
    window.addEventListener('pointercancel', function () { x0 = null; }, true);
    // 터치로도 판단한다 (기기에 따라 손가락 움직임을 브라우저가 가져가 pointerup 이 안 올 때)
    var tx = null, ty = 0, tt = 0;
    window.addEventListener('touchstart', function (e) {
      if (!$('sheet').hidden || !$('sleep').hidden || e.touches.length !== 1) { tx = null; return; }
      tx = e.touches[0].clientX; ty = e.touches[0].clientY; tt = Date.now();
    }, { capture: true, passive: true });
    window.addEventListener('touchend', function (e) {
      if (tx == null || !e.changedTouches.length) return;
      var t = e.changedTouches[0], dx = t.clientX - tx, dy = t.clientY - ty; tx = null;
      if (Math.abs(dx) < 110 || Math.abs(dy) > Math.abs(dx) * 0.6 || Date.now() - tt > 900) return;
      if (dx > 0 && $('kbd').hidden) { moved = true; kbdOpen(); } else if (dx < 0 && !$('kbd').hidden) { moved = true; kbdClose(); }
    }, { capture: true, passive: true });
    window.addEventListener('click', function (e) { if (moved) { e.stopPropagation(); e.preventDefault(); moved = false; } }, true);   // 민 손가락이 버튼을 누르지 않게
  })();

  var TRACE = [];
  window.TFCal = {
    onUpdate: function () { renderUpd(); },
    onKbd: function (j) { try { KBD_ST = JSON.parse(j) || {}; } catch (e) { KBD_ST = {}; } if (!$('kbd').hidden) renderKbdState(); },
    kbdOpen: kbdOpen, kbdClose: kbdClose,
    onCardTrace: function (t) {
      TRACE.push(String(t)); if (TRACE.length > 14) TRACE.shift();
      var el = $('cardTrace'); if (el) { el.textContent = TRACE.join('\n'); el.scrollTop = el.scrollHeight; }
    },
    onCardNoId: function () { toast('카드를 감지했지만 번호를 읽지 못했습니다 — 다시 대 주세요', true); },
    onSpProbe: function (t) { if ($('spOut')) $('spOut').textContent = t; },
    reload: refresh, events: function () { return EVENTS; }, openEvent: openEvent, openDay: openDay, openSettings: openSettings,
    onCard: onCard,
    resumed: function () { renderUpd(); lastTouch = Date.now(); lockScreenOn = null; syncLock(); },   // 다른 앱에 있던 시간은 자동 잠금에 세지 않는다   // 돌아올 때마다 잠금 화면 서비스를 다시 맞춘다 (권한을 방금 켰을 수 있다)
    relock: function () { if (lockOn()) { closeSheet(); relock(); } },
    lanPush: function (name) {
      if (S.url) return;                                   // 일정판 주소(Firebase)를 쓰는 중이면 랜으로 받은 것은 쓰지 않는다
      if (name === 'calendar' && applyLan()) render();
      if (name === 'memo') fetchMemo();
      status();
    },
    back: function () { if (!$('sheet').hidden) { closeSheet(); return true; } if (!$('kbd').hidden) { kbdClose(); return true; } if (!rolling) { goToday(); return true; } return false; },
  };
})();
