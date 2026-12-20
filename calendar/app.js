/* 토스 프론트 일정판 — 회사 일정(dswcal CustomEventList.json, Firebase 등)을 읽어 오늘의 일정 + 월 달력으로 보여 준다.
 * 일정마다 QR(VEVENT)을 띄워 휴대폰 카메라로 찍으면 내 캘린더에 저장된다.
 * 설정은 이 기기 localStorage 에만 둔다. 주소 뒤 ?data=<JSON 주소> 로도 줄 수 있다.
 */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var KEY_SET = 'tfcal.settings', KEY_CACHE = 'tfcal.cache';
  var DOW = ['일', '월', '화', '수', '목', '금', '토'];
  var DEFAULTS = {
    url: '',                       // 비우면 예시 데이터(sample/CustomEventList.json)
    map: { title: '', start: '', end: '', location: '' },
    refreshMin: 5,
    place: '오산시', lat: 37.1499, lon: 127.0771,
    theme: 'dark',                 // dark | light
    dimFrom: 22, dimTo: 6,         // 이 시간 사이에는 화면을 어둡게 (같으면 끔)
  };

  // ── 설정 ──
  function loadSettings() {
    var s = {};
    try { s = JSON.parse(localStorage.getItem(KEY_SET) || '{}') || {}; } catch (e) { s = {}; }
    var out = Object.assign({}, DEFAULTS, s);
    out.map = Object.assign({}, DEFAULTS.map, s.map || {});
    var q = new URLSearchParams(location.search);
    if (q.get('data')) out.url = q.get('data');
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
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }

  /** 일정이 실제로 차지하는 [시작, 끝) — 종일 일정의 끝이 같은 날이거나 없으면 그날 하루 */
  function span(e) {
    if (e.allDay) {
      var s = dayStart(e.start), en = e.end ? e.end : null;
      if (!en || en <= s) en = addDays(s, 1);
      else if (en.getHours() || en.getMinutes()) en = addDays(dayStart(en), 1);   // 끝 시각이 그날 중간이면 그날까지
      else if (sameDay(en, s)) en = addDays(s, 1);
      return [s, en];
    }
    var end = e.end && e.end > e.start ? e.end : new Date(e.start.getTime() + 60000);
    return [e.start, end];
  }
  function eventsOn(day) {
    var a = dayStart(day), b = addDays(a, 1);
    return EVENTS.filter(function (e) { var sp = span(e); return sp[0] < b && sp[1] > a; });
  }
  function timeLabel(e, day) {
    if (e.allDay) return '종일';
    var sp = span(e), a = dayStart(day), b = addDays(a, 1);
    var from = sp[0] < a ? '←' : hm(e.start);
    var to = e.end && e.end > e.start ? (sp[1] > b ? '→' : hm(e.end)) : '';
    return from + (to ? '<small>~ ' + to + '</small>' : '');
  }

  // ── 화면 맞추기 (800×1280 를 창 크기에 맞게) ──
  var shift = [0, 0];
  function fit() {
    var st = $('stage'), w = innerWidth, h = innerHeight;
    var k = Math.min(w / 800, h / 1280);
    st.style.transform = 'translate(' + ((w - 800 * k) / 2 + shift[0]) + 'px,' + ((h - 1280 * k) / 2 + shift[1]) + 'px) scale(' + k + ')';
  }
  addEventListener('resize', fit);
  setInterval(function () {                           // 화면 잔상 막기: 10분마다 몇 픽셀씩 옮긴다
    shift = [Math.round(Math.random() * 8 - 4), Math.round(Math.random() * 8 - 4)]; fit();
  }, 600000);

  // ── 시계 · 공휴일 · 밤 어둡게 ──
  var lastDay = '';
  function tick() {
    var now = new Date();
    $('time').textContent = hm(now);
    $('date').textContent = (now.getMonth() + 1) + '월 ' + now.getDate() + '일 ' + DOW[now.getDay()] + '요일';
    var hol = (window.HOLIDAYS || {})[ymd(now)];
    $('holiday').textContent = hol || '';
    var h = now.getHours(), f = +S.dimFrom, t = +S.dimTo;
    var night = f !== t && (f < t ? h >= f && h < t : h >= f || h < t);
    document.body.classList.toggle('night', night);
    if (ymd(now) !== lastDay) { lastDay = ymd(now); viewMonth = new Date(now.getFullYear(), now.getMonth(), 1); selDay = dayStart(now); render(); }
    else if (now.getSeconds() === 0) renderToday();     // 매분 진행 중/다음 표시를 다시
  }

  // ── 일정 받기 ──
  var EVENTS = [], COLUMNS = [], lastOk = 0, lastErr = '', usingSample = false;
  function applyData(data) {
    var r = window.Domino.normalize(data, S.map);
    EVENTS = r.events; COLUMNS = r.columns;
  }
  function loadCache() {
    try {
      var c = JSON.parse(localStorage.getItem(KEY_CACHE) || 'null');
      if (c && c.url === S.url && c.text) { applyData(c.text); lastOk = c.at; return true; }
    } catch (e) { /* 캐시가 깨졌으면 무시 */ }
    return false;
  }
  function refresh() {
    usingSample = !S.url;
    var url = S.url || 'sample/CustomEventList.json';
    var bust = (url.indexOf('?') >= 0 ? '&' : '?') + '_t=' + Date.now();
    return fetch(url + (S.url ? bust : ''), { cache: 'no-store' }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.text();
    }).then(function (text) {
      if (!text || text === 'null') throw new Error('그 주소에 데이터가 없습니다');
      applyData(text);
      lastOk = Date.now(); lastErr = '';
      if (S.url) { try { localStorage.setItem(KEY_CACHE, JSON.stringify({ url: S.url, at: lastOk, text: text })); } catch (e) { /* 용량 초과 */ } }
    }).catch(function (e) {
      lastErr = e && e.message ? e.message : String(e);
      if (!EVENTS.length) loadCache();
    }).then(function () { render(); });
  }
  function status() {
    var el = $('status'), t;
    if (usingSample) { el.innerHTML = '<span class="warn">예시 일정입니다 — [설정]에서 일정 주소를 넣어 주세요</span>'; return; }
    if (lastErr) t = '<span class="warn">받기 실패(' + esc(lastErr) + ')' + (lastOk ? ' · ' + agoText(lastOk) + ' 받은 것 표시 중' : '') + '</span>';
    else t = lastOk ? '일정 ' + EVENTS.length + '건 · ' + agoText(lastOk) + ' 갱신' : '불러오는 중…';
    el.innerHTML = t;
  }
  function agoText(at) {
    var m = Math.round((Date.now() - at) / 60000);
    if (m < 1) return '방금';
    if (m < 60) return m + '분 전';
    var d = new Date(at);
    return sameDay(d, new Date()) ? hm(d) : md(d) + ' ' + hm(d);
  }

  // ── 그리기 ──
  var viewMonth = new Date(new Date().getFullYear(), new Date().getMonth(), 1), selDay = dayStart(new Date());
  function render() { renderToday(); renderUpcoming(); renderMonth(); status(); }

  function evButton(e, cls, inner) {
    var b = document.createElement('button');
    b.className = 'ev ' + cls; b.innerHTML = inner;
    b.style.setProperty('--c', e.color || '#4f7be8');
    b.addEventListener('click', function () { openEvent(e); });
    return b;
  }
  function subLine(e) {
    var parts = [];
    if (e.people && e.people.length) parts.push(e.people.join(', '));
    if (e.location) parts.push(e.location);
    if (e.cat && e.cat !== '기타') parts.push(e.cat);
    return parts.length ? '<div class="lo">' + esc(parts.join(' · ')) + '</div>' : '';
  }
  function renderToday() {
    var now = new Date(), list = eventsOn(now), box = $('todayList');
    box.innerHTML = '';
    $('todayCount').textContent = list.length ? list.length + '건' : '';
    if (!list.length) { box.innerHTML = '<div class="empty">오늘은 일정이 없습니다</div>'; return; }
    list.sort(function (a, b) { return (b.allDay - a.allDay) || (a.start - b.start); });
    var nextGiven = false;
    list.forEach(function (e) {
      var sp = span(e), cls = '', tag = '', bar = '';
      if (e.allDay) cls = 'allday';
      else if (now >= sp[1]) cls = 'done';
      else if (now >= sp[0]) {
        cls = 'now'; tag = '진행 중';
        var p = Math.max(0, Math.min(1, (now - sp[0]) / (sp[1] - sp[0])));
        bar = '<span class="bar" style="width:' + (p * 100).toFixed(1) + '%"></span>';
      } else if (!nextGiven) {
        nextGiven = true; cls = 'next';
        var mins = Math.round((sp[0] - now) / 60000);
        tag = mins <= 60 ? mins + '분 뒤' : '다음';
      }
      box.appendChild(evButton(e, cls,
        '<div class="t">' + timeLabel(e, now) + '</div>' +
        '<div><div class="ti">' + esc(e.title) + '</div>' + subLine(e) + '</div>' +
        (tag ? '<span class="tag">' + tag + '</span>' : '') + bar));
    });
    // 끝난 일정이 위에 쌓여 있으면 진행 중/다음 일정이 맨 위에 오게 내린다 (끝난 것이 없으면 그대로)
    var y = 0, kids = box.children;
    for (var i = 0; i < kids.length && kids[i].classList.contains('done'); i++) y += kids[i].offsetHeight + 10;
    box.scrollTop = y;
  }
  function renderUpcoming() {
    var box = $('upList'), today = dayStart(new Date()), out = [];
    for (var i = 1; i <= 14 && out.length < 8; i++) {
      var d = addDays(today, i);
      eventsOn(d).forEach(function (e) {
        if (out.length < 8 && !out.some(function (x) { return x.e === e; })) out.push({ e: e, d: d });
      });
    }
    box.innerHTML = '';
    if (!out.length) { box.innerHTML = '<div class="empty" style="padding:10px 0">2주 안에 다른 일정이 없습니다</div>'; return; }
    out.forEach(function (x) {
      var t = md(x.d) + (x.e.allDay ? '' : ' ' + (sameDay(x.e.start, x.d) ? hm(x.e.start) : ''));
      box.appendChild(evButton(x.e, '', '<div class="t">' + t + '</div><div><div class="ti">' + esc(x.e.title) + '</div></div>'));
    });
  }
  function renderMonth() {
    var y = viewMonth.getFullYear(), m = viewMonth.getMonth(), today = new Date();
    $('mTitle').textContent = y + '년 ' + (m + 1) + '월';
    var first = new Date(y, m, 1), start = addDays(first, -first.getDay());
    var grid = $('grid'); grid.innerHTML = '';
    var weeks = Math.ceil((first.getDay() + new Date(y, m + 1, 0).getDate()) / 7);
    grid.style.gridTemplateRows = 'repeat(' + weeks + ', 1fr)';
    for (var i = 0; i < weeks * 7; i++) {
      var d = addDays(start, i), hol = (window.HOLIDAYS || {})[ymd(d)], n = eventsOn(d).length;
      var c = document.createElement('button');
      c.className = 'day' + (d.getMonth() !== m ? ' out' : '') + (d.getDay() === 0 ? ' sun' : d.getDay() === 6 ? ' sat' : '') +
        (hol ? ' hol' : '') + (sameDay(d, today) ? ' today' : '') + (sameDay(d, selDay) ? ' sel' : '');
      var dots = '';
      if (n) {
        var de = eventsOn(d); dots = '<span class="dots">';
        for (var k = 0; k < Math.min(n, 3); k++) dots += '<i style="background:' + esc(de[k].color || '') + '"></i>';
        dots += '</span>';
      }
      if (n > 3) dots = '<span class="more">' + n + '건</span>';
      c.innerHTML = d.getDate() + (hol ? '<span class="hn">' + esc(hol) + '</span>' : '') + dots;
      c.addEventListener('click', openDay.bind(null, d));
      grid.appendChild(c);
    }
  }
  $('prevM').addEventListener('click', function () { viewMonth = new Date(viewMonth.getFullYear(), viewMonth.getMonth() - 1, 1); renderMonth(); });
  $('nextM').addEventListener('click', function () { viewMonth = new Date(viewMonth.getFullYear(), viewMonth.getMonth() + 1, 1); renderMonth(); });
  $('goToday').addEventListener('click', function () { var t = new Date(); viewMonth = new Date(t.getFullYear(), t.getMonth(), 1); selDay = dayStart(t); renderMonth(); });

  // ── 아래에서 올라오는 창 ──
  var sheetTimer = 0;
  function openSheet(html) {
    $('sheetBody').innerHTML = html; $('sheet').hidden = false;
    clearTimeout(sheetTimer); sheetTimer = setTimeout(closeSheet, 180000);     // 3분 그대로 두면 닫는다
  }
  function closeSheet() { $('sheet').hidden = true; $('sheetBody').innerHTML = ''; }
  $('sheetClose').addEventListener('click', closeSheet);
  $('sheet').addEventListener('click', function (ev) { if (ev.target === $('sheet')) closeSheet(); });

  function openDay(d) {
    selDay = dayStart(d); renderMonth();
    var list = eventsOn(d), hol = (window.HOLIDAYS || {})[ymd(d)];
    list.sort(function (a, b) { return (b.allDay - a.allDay) || (a.start - b.start); });
    openSheet('<h2>' + (d.getMonth() + 1) + '월 ' + d.getDate() + '일 ' + DOW[d.getDay()] + '요일</h2>' +
      (hol ? '<div class="meta" style="color:var(--sun)">' + esc(hol) + '</div>' : '') +
      '<div class="list" id="dayList" style="margin-top:16px"></div>');
    var box = $('dayList');
    if (!list.length) { box.innerHTML = '<div class="empty">일정이 없습니다</div>'; return; }
    list.forEach(function (e) {
      box.appendChild(evButton(e, e.allDay ? 'allday' : '', '<div class="t">' + timeLabel(e, d) + '</div>' +
        '<div><div class="ti">' + esc(e.title) + '</div>' + subLine(e) + '</div>'));
    });
  }

  // ── 일정 자세히 + QR ──
  function icsDate(d, allDay) {
    var s = d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate());
    return allDay ? s : s + 'T' + pad(d.getHours()) + pad(d.getMinutes()) + '00';
  }
  function icsText(s) { return String(s).replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n'); }
  function veventOf(e) {
    var sp = span(e), L = ['BEGIN:VEVENT', 'SUMMARY:' + icsText(e.title)];
    if (e.allDay) { L.push('DTSTART;VALUE=DATE:' + icsDate(sp[0], true)); L.push('DTEND;VALUE=DATE:' + icsDate(sp[1], true)); }
    else { L.push('DTSTART:' + icsDate(e.start)); L.push('DTEND:' + icsDate(e.end && e.end > e.start ? e.end : new Date(e.start.getTime() + 3600000))); }
    if (e.location) L.push('LOCATION:' + icsText(e.location));
    L.push('END:VEVENT');
    return L.join('\r\n');
  }
  function googleLinkOf(e) {
    var sp = span(e), dates = e.allDay ? icsDate(sp[0], true) + '/' + icsDate(sp[1], true)
      : icsDate(e.start) + '/' + icsDate(e.end && e.end > e.start ? e.end : new Date(e.start.getTime() + 3600000));
    return 'https://calendar.google.com/calendar/render?action=TEMPLATE&text=' + encodeURIComponent(e.title) +
      '&dates=' + dates + '&ctz=Asia%2FSeoul' + (e.location ? '&location=' + encodeURIComponent(e.location) : '');
  }
  function drawQr(text) {
    qrcode.stringToBytes = qrcode.stringToBytesFuncs['UTF-8'];
    var q = qrcode(0, 'M'); q.addData(text, 'Byte'); q.make();
    var n = q.getModuleCount(), cell = Math.max(2, Math.floor(312 / n)), cv = document.createElement('canvas');
    cv.width = cv.height = n * cell;
    var g = cv.getContext('2d'); g.fillStyle = '#fff'; g.fillRect(0, 0, cv.width, cv.height); g.fillStyle = '#000';
    for (var r = 0; r < n; r++) for (var c = 0; c < n; c++) if (q.isDark(r, c)) g.fillRect(c * cell, r * cell, cell, cell);
    return cv;
  }
  function openEvent(e) {
    var sp = span(e), when;
    if (e.allDay) {
      var last = addDays(sp[1], -1);
      when = md(sp[0]) + (sameDay(last, sp[0]) ? '' : ' ~ ' + md(last)) + ' 종일';
    } else {
      when = md(e.start) + ' ' + hm(e.start) + (e.end && e.end > e.start ? ' ~ ' + (sameDay(e.start, e.end) ? '' : md(e.end) + ' ') + hm(e.end) : '');
    }
    openSheet('<h2>' + esc(e.title) + '</h2><div class="meta">' + esc(when) +
      (e.location ? '<br>장소 · ' + esc(e.location) : '') + (e.people && e.people.length ? '<br>' + esc(e.people.join(', ')) : '') + '</div>' +
      '<div class="seg"><button data-k="ics" class="on">휴대폰 캘린더에 저장</button><button data-k="g">구글 캘린더 링크</button></div>' +
      '<div class="qr"><div id="qrBox"></div><p id="qrHelp"></p></div>');
    function show(k) {
      [].forEach.call(document.querySelectorAll('.seg button'), function (b) { b.classList.toggle('on', b.dataset.k === k); });
      var box = $('qrBox'); box.innerHTML = '';
      try { box.appendChild(drawQr(k === 'g' ? googleLinkOf(e) : veventOf(e))); }
      catch (err) { box.innerHTML = '<div class="empty">QR 을 만들지 못했습니다 (' + esc(err.message || err) + ')</div>'; }
      $('qrHelp').innerHTML = k === 'g'
        ? '휴대폰 카메라로 찍으면 구글 캘린더 일정 추가 화면이 열립니다.<br>로그인한 구글 계정에 [저장]만 누르면 됩니다.'
        : '휴대폰 카메라로 찍고 [캘린더에 추가]를 누르세요.<br>안 열리면 [구글 캘린더 링크]로 바꿔 찍어 보세요.';
    }
    [].forEach.call(document.querySelectorAll('.seg button'), function (b) { b.addEventListener('click', function () { show(b.dataset.k); }); });
    show('ics');
  }

  // ── 설정 ──
  function openSettings() {
    var opts = function (cur) {
      return '<option value="">자동으로 고르기</option>' + COLUMNS.map(function (c) {
        return '<option' + (c === cur ? ' selected' : '') + '>' + esc(c) + '</option>';
      }).join('');
    };
    var sample = '';
    var ex = EVENTS.filter(function (e) { return e.cols && Object.keys(e.cols).length; })[0];
    if (ex) sample = Object.keys(ex.cols).map(function (k) { return k + ' = ' + ex.cols[k].list.join(' | '); }).join('\n');
    openSheet('<h2>설정</h2><div class="form">' +
      '<label>일정 데이터 주소 (JSON)</label><input id="fUrl" placeholder="https://….firebasedatabase.app/dswcal/CustomEventList.json" value="' + esc(S.url) + '">' +
      '<div class="help">dswcal 이 저장한 CustomEventList.json 을 올린 주소입니다. Firebase Realtime Database 면 경로 끝에 <b>.json</b> 을 붙입니다.<br>비우면 예시 일정을 보여 줍니다.</div>' +
      '<label>칸 지정 (보통은 자동으로 둡니다)</label>' +
      '<div class="row"><select id="fTitle">' + opts(S.map.title) + '</select><select id="fStart">' + opts(S.map.start) + '</select><select id="fEnd">' + opts(S.map.end) + '</select></div>' +
      '<div class="help">왼쪽부터 제목 · 시작 · 끝 칸입니다. 제목이 이상하게 나오면 아래 칸 이름을 보고 직접 고르세요.</div>' +
      '<select id="fLoc" style="margin-top:8px">' + opts(S.map.location).replace('자동으로 고르기', '장소: 자동으로 고르기') + '</select>' +
      (sample ? '<pre class="cols">' + esc(sample) + '</pre>' : '') +
      '<label>새로 받기 간격 (분)</label><input id="fRef" type="number" min="1" max="120" value="' + esc(S.refreshMin) + '">' +
      '<label>날씨 지역 (이름 · 위도 · 경도)</label><div class="row"><input id="fPlace" value="' + esc(S.place) + '"><input id="fLat" value="' + esc(S.lat) + '"><input id="fLon" value="' + esc(S.lon) + '"></div>' +
      '<label>화면</label><div class="row"><select id="fTheme"><option value="dark"' + (S.theme === 'dark' ? ' selected' : '') + '>어두운 화면</option><option value="light"' + (S.theme === 'light' ? ' selected' : '') + '>밝은 화면</option></select>' +
      '<input id="fDimFrom" type="number" min="0" max="23" value="' + esc(S.dimFrom) + '" title="어둡게 시작 시"><input id="fDimTo" type="number" min="0" max="23" value="' + esc(S.dimTo) + '" title="어둡게 끝 시"></div>' +
      '<div class="help">가운데·오른쪽 숫자: 이 시각부터 이 시각까지 화면을 어둡게 합니다. 둘을 같게 하면 끕니다.</div>' +
      '<div class="btns"><button id="fReset">처음 값으로</button><button class="primary" id="fSave">저장</button></div></div>');
    $('fSave').addEventListener('click', function () {
      var num = function (id, def) { var v = parseFloat($(id).value); return isFinite(v) ? v : def; };
      S = Object.assign({}, S, {
        url: $('fUrl').value.trim(),
        map: { title: $('fTitle').value, start: $('fStart').value, end: $('fEnd').value, location: $('fLoc').value },
        refreshMin: Math.max(1, Math.min(120, num('fRef', 5))),
        place: $('fPlace').value.trim() || DEFAULTS.place, lat: num('fLat', DEFAULTS.lat), lon: num('fLon', DEFAULTS.lon),
        theme: $('fTheme').value, dimFrom: num('fDimFrom', 22) | 0, dimTo: num('fDimTo', 6) | 0,
      });
      saveSettings(S); closeSheet(); applyTheme(); EVENTS = []; schedule(); weather(true); refresh();
    });
    $('fReset').addEventListener('click', function () {
      if (!confirm('설정을 처음 값으로 되돌릴까요?')) return;
      localStorage.removeItem(KEY_SET); localStorage.removeItem(KEY_CACHE); location.reload();
    });
  }
  $('openSettings').addEventListener('click', openSettings);
  // 설정 단추를 못 찾을 때: 시계를 3초 누르고 있어도 열린다
  (function () {
    var t = 0;
    $('time').addEventListener('pointerdown', function () { t = setTimeout(openSettings, 3000); });
    ['pointerup', 'pointerleave', 'pointercancel'].forEach(function (n) { $('time').addEventListener(n, function () { clearTimeout(t); }); });
  })();

  function applyTheme() { document.body.classList.toggle('light', S.theme === 'light'); }

  // ── 날씨 (Open-Meteo, 키 없음) ──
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
    return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">' + P[k] + '</svg>';
  }
  var wxAt = 0;
  function paintWx(j) {
    var c = j.current, code = c.weather_code | 0;
    $('wxIco').innerHTML = wxIcon(code, c.is_day !== 0);
    $('wxTemp').textContent = Math.round(c.temperature_2m) + '°';
    $('wxDesc').textContent = S.place + ' · ' + (WX_TEXT[code] || '—');
    if (j.daily) $('wxHl').textContent = '최고 ' + Math.round(j.daily.temperature_2m_max[0]) + '° · 최저 ' + Math.round(j.daily.temperature_2m_min[0]) + '°';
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
      $('wxDesc').textContent = '날씨를 받지 못했습니다';
    });
  }

  // ── 화면 꺼짐 막기 ──
  var lock = null;
  function wake() {
    if (!('wakeLock' in navigator) || document.visibilityState !== 'visible') return;
    navigator.wakeLock.request('screen').then(function (l) { lock = l; }).catch(function () { /* 권한 없음 — 기기 설정으로 */ });
  }
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'visible') { wake(); refresh(); } });

  // ── 시작 ──
  var refTimer = 0;
  function schedule() {
    clearInterval(refTimer);
    refTimer = setInterval(function () { refresh(); weather(false); }, Math.max(1, +S.refreshMin || 5) * 60000);
  }
  applyTheme(); fit();
  if (S.url) loadCache();
  tick(); setInterval(tick, 1000);
  refresh(); weather(true); schedule(); wake();
  if ('serviceWorker' in navigator && (location.protocol === 'https:' || location.hostname === 'localhost')) {
    navigator.serviceWorker.register('sw.js').catch(function () { /* 무시 */ });
  }
  window.TFCal = { reload: refresh, events: function () { return EVENTS; }, openEvent: openEvent, openDay: openDay, openSettings: openSettings };
})();
