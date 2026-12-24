/* 회사 일정 JSON 읽기 — dswcal 이 저장한 Domino ReadViewEntries JSON(CustomEventList.json) → 일정 목록
 *
 * Domino 한 줄(viewentry) = 여러 칸(entrydata). 칸은 text · textlist · datetime · datetimelist · number 중 하나.
 * 이 뷰의 칸 이름(@name)은 아직 확인되지 않았으므로, 설정의 "칸 지정"이 없으면 칸의 모양을 보고 고른다:
 *   시작 = 가장 이른 날짜·시각 칸, 끝 = 시작보다 늦은 날짜·시각 칸, 제목 = 사람 이름(CN=)이 아닌 가장 긴 글자.
 * 칸에 JSON 을 넣는 뷰도 있어서, 글자가 { … } 이면 풀어서 json.<키> 칸으로 본다.
 * Firebase Realtime Database 에 올리면 배열이 {"0":…,"1":…} 객체로 바뀔 수 있어서 둘 다 받는다.
 */
(function (root) {
  'use strict';

  function vals(x) {                                   // 배열 또는 {"0":…} 객체 → 배열
    if (Array.isArray(x)) return x;
    if (x && typeof x === 'object') return Object.keys(x).sort(function (a, b) { return (+a) - (+b); }).map(function (k) { return x[k]; });
    return x == null ? [] : [x];
  }

  /** Domino '20261215T101112,34+09' · '20261215T101112,34Z' · '20261215' · ISO → { date: Date, allDay: bool } (한국 시각) */
  function parseDominoDate(s) {
    var t = String(s == null ? '' : s).trim(), m;
    if ((m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(?:,\d+)?(Z|[+-]\d{2}(?::?\d{2})?)?$/.exec(t))) {
      var y = +m[1], mo = +m[2] - 1, d = +m[3], h = +m[4], mi = +m[5], se = +m[6], z = m[7];
      if (!z) return { date: new Date(y, mo, d, h, mi, se), allDay: false };
      var off = z === 'Z' ? 0 : (+z.slice(0, 3)) * 60 + (z.length > 3 ? (z[0] === '-' ? -1 : 1) * +z.slice(-2) : 0);
      return { date: new Date(Date.UTC(y, mo, d, h, mi, se) - off * 60000), allDay: false };
    }
    if ((m = /^(\d{4})(\d{2})(\d{2})$/.exec(t))) return { date: new Date(+m[1], +m[2] - 1, +m[3]), allDay: true };
    if ((m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(t))) return { date: new Date(+m[1], +m[2] - 1, +m[3]), allDay: true };
    if (/^\d{4}-\d{2}-\d{2}T/.test(t)) { var d2 = new Date(t); if (!isNaN(d2)) return { date: d2, allDay: false }; }
    return null;
  }

  function cell(c) {                                   // → { kind: 'text'|'datetime'|'number', list: [...] }
    var kinds = ['text', 'datetime', 'number'];
    for (var i = 0; i < kinds.length; i++) {
      var v = c[kinds[i]];
      if (v !== undefined && v !== null) return { kind: kinds[i], list: [typeof v === 'object' ? v['0'] : v] };
    }
    var lists = ['textlist', 'datetimelist', 'numberlist'];
    for (var j = 0; j < lists.length; j++) {
      var L = c[lists[j]];
      if (L && typeof L === 'object') {
        var inner = null;
        Object.keys(L).forEach(function (k) { if (!inner && (Array.isArray(L[k]) || (L[k] && typeof L[k] === 'object'))) inner = vals(L[k]); });
        var out = (inner || []).map(function (x) { return x && typeof x === 'object' ? x['0'] : x; });
        return { kind: lists[j].slice(0, -4), list: out };
      }
    }
    return { kind: '', list: [] };
  }

  function shortName(v) {
    var s = String(v || '').trim(), m = /^CN=([^/]+)/i.exec(s);
    return m ? m[1] : s.replace(/"/g, '');
  }

  /** 한 줄의 칸들 → { name: {kind, list} } */
  function columns(entry) {
    var cols = {};
    vals(entry && entry.entrydata).forEach(function (c, i) {
      if (!c || typeof c !== 'object') return;
      var name = String(c['@name'] || c['@columnnumber'] || i), v = cell(c);
      if (v.kind === 'text' && v.list.length === 1 && /^\s*\{[\s\S]*\}\s*$/.test(String(v.list[0]))) {
        try {
          var o = JSON.parse(v.list[0]);
          Object.keys(o).forEach(function (k) {
            var x = o[k], dt = parseDominoDate(x);
            cols['json.' + k] = dt ? { kind: 'datetime', list: [x] } : { kind: 'text', list: Array.isArray(x) ? x : [x] };
          });
          return;
        } catch (e) { /* JSON 이 아니면 글자로 둔다 */ }
      }
      cols[name] = v;
    });
    return cols;
  }

  var KEY = {
    start: /(^|\.)(start|starttime|startdate|startdatetime|begin|from|시작)/i,
    end: /(^|\.)(end|endtime|enddate|enddatetime|until|to|종료|끝)/i,
    title: /(^|\.)(subject|title|summary|name|제목|일정)/i,
    location: /(^|\.)(location|place|room|where|장소|회의실)/i,
  };
  var LOC_WORD = /(회의실|룸|room|층|호실|센터|강당|본사|공장|사무실|zoom|teams|웹엑스|webex|온라인)/i;

  /* 분류(제목으로) — TV 대시보드 일정 화면(sample/자료/03_일정)과 같은 규칙·색 */
  var CATS = [                                         // 일정판의 제목 읽기 규칙(app.js KIND)과 같은 낱말 — 색 · 범례 · 꼬리표
    { k: '휴가', re: /휴가|연차|반차|병역훈련|예비군/, c: '#f04452' },
    { k: '출장', re: /출장/, c: '#ff8a00' },
    { k: '교육', re: /교육|과정|연수|창혜원|세미나|아카데미|워크숍|워크샵/, c: '#8b5cf6' },
    { k: '기타', re: /./, c: '#3182f6' },
  ];
  function catOf(s) { var order = [1, 0, 2, 3]; for (var i = 0; i < order.length; i++) if (CATS[order[i]].re.test(s)) return CATS[order[i]]; return CATS[3]; }

  /* 노츠 캘린더 뷰(CustomEventList) 칸 — TV 일정 화면이 쓰는 것과 같다:
   *   $144 시작 일시 · $146 끝 일시 · $147 제목 · $153 사람 · $Custom 장소('|'로 나뉨) · $Color 색('|' 앞)
   *   $StartDate · $EndDate 날짜(YYYYMMDD, 끝 날 포함) · _AllDay '1' 이면 종일
   * 기간 일정은 날짜마다 한 줄씩 들어오므로 @unid + $144 + $146 이 같으면 하나로 본다. */
  function lotusEvent(entry, cols) {
    function v(n) { var c = cols[n]; return c && c.list.length && c.list[0] != null ? String(c.list[0]) : ''; }
    var sd = v('$StartDate').slice(0, 8), ed = v('$EndDate').slice(0, 8);
    if (!/^\d{8}$/.test(sd)) sd = v('$144').slice(0, 8);
    if (!/^\d{8}$/.test(ed)) ed = v('$146').slice(0, 8) || sd;
    if (!/^\d{8}$/.test(sd)) return null;
    if (ed < sd) ed = sd;
    var t1 = parseDominoDate(v('$144')), t2 = parseDominoDate(v('$146'));
    var allDay = v('_AllDay') === '1' || !t1 || t1.allDay;
    var title = v('$147').trim() || '(제목 없음)', cat = catOf(title);
    var color = v('$Color').split('|')[0].trim();
    var start, end;
    if (allDay) {
      start = new Date(+sd.slice(0, 4), +sd.slice(4, 6) - 1, +sd.slice(6, 8));
      end = new Date(+ed.slice(0, 4), +ed.slice(4, 6) - 1, +ed.slice(6, 8) + 1);      // 끝 날 다음 날 0시 (그날까지 포함)
    } else {
      start = t1.date; end = t2 && t2.date > start ? t2.date : null;
    }
    var who = v('$153').trim();
    return {
      id: String(entry['@unid'] || entry['@noteid'] || '') + '|' + (v('$144') || sd) + '|' + (v('$146') || ed),
      title: title, start: start, end: end, allDay: allDay,
      location: v('$Custom').split('|').filter(function (s) { return s.trim(); }).join(' '),
      people: who ? [who] : [], cat: cat.k,
      // 휴가·출장·교육은 범례와 같은 분류 색, 기타만 그룹웨어가 준 색($Color)을 쓴다
      color: cat.k === '기타' && /^#?[0-9a-f]{3,6}$/i.test(color) ? (color[0] === '#' ? color : '#' + color) : cat.c,
      cols: cols,
    };
  }

  /** 칸들 + 칸 지정(map) → 일정 하나. 시작을 못 찾으면 null */
  function toEvent(entry, map) {
    var cols = columns(entry), names = Object.keys(cols);
    map = map || {};
    if (cols.$144 && cols.$147 && !map.title && !map.start && !map.end && !map.location) return lotusEvent(entry, cols);
    function first(name) { var c = cols[name]; return c && c.list.length ? c.list[0] : null; }
    function pickByKey(re, kind) {
      for (var i = 0; i < names.length; i++) if (re.test(names[i]) && (!kind || cols[names[i]].kind === kind)) return names[i];
      return null;
    }
    var dates = [];
    names.forEach(function (n) {
      if (cols[n].kind !== 'datetime') return;
      cols[n].list.forEach(function (v) { var d = parseDominoDate(v); if (d) dates.push({ name: n, d: d }); });
    });
    var start = null, end = null;
    var sName = map.start || pickByKey(KEY.start, 'datetime'), eName = map.end || pickByKey(KEY.end, 'datetime');
    if (sName && first(sName) != null) start = parseDominoDate(first(sName));
    if (eName && first(eName) != null) end = parseDominoDate(first(eName));
    if (!start && dates.length) {
      dates.sort(function (a, b) { return a.d.date - b.d.date; });
      start = dates[0].d;
      if (!end && dates.length > 1 && dates[dates.length - 1].d.date > start.date) end = dates[dates.length - 1].d;
    }
    if (!start) return null;

    var texts = [];
    names.forEach(function (n) {
      if (cols[n].kind !== 'text') return;
      cols[n].list.forEach(function (v, idx) {
        var s = String(v == null ? '' : v).trim();
        if (!s || /^CN=/i.test(s) || /^[\d\s.:,+-]+$/.test(s) || s.length < 2) return;
        texts.push({ name: n, idx: idx, s: s });
      });
    });
    var title = '', location = '', people = [];
    var tName = map.title || pickByKey(KEY.title, 'text'), lName = map.location || pickByKey(KEY.location, 'text');
    if (tName && first(tName) != null) title = String(first(tName));
    if (lName && first(lName) != null) location = String(first(lName));
    if (!title && texts.length) {
      var byLen = texts.filter(function (t) { return !LOC_WORD.test(t.s) || texts.length === 1; });
      byLen = (byLen.length ? byLen : texts).slice().sort(function (a, b) { return (a.idx - b.idx) || (b.s.length - a.s.length); });
      title = byLen[0].s;
    }
    if (!location) {
      var loc = texts.filter(function (t) { return t.s !== title && LOC_WORD.test(t.s); })[0];
      if (loc) location = loc.s;
    }
    names.forEach(function (n) {
      cols[n].list.forEach(function (v) { if (/^CN=/i.test(String(v || ''))) people.push(shortName(v)); });
    });
    var allDay = !!start.allDay;
    if (!allDay && start.date.getHours() === 0 && start.date.getMinutes() === 0 && end &&
        end.date - start.date >= 86400000 - 60000 && end.date.getHours() === 0 && end.date.getMinutes() === 0) allDay = true;
    return {
      id: String(entry['@unid'] || entry['@noteid'] || '') + '@' + start.date.getTime(),
      title: title.replace(/\s+/g, ' ').trim() || '(제목 없음)',
      start: start.date,
      end: end ? end.date : null,
      allDay: allDay,
      location: location.replace(/^장소\s*[:：]\s*/, ''),
      people: people.filter(function (p, i) { return people.indexOf(p) === i; }),
      cat: catOf(title).k, color: catOf(title).c,
      cols: cols,
    };
  }

  /** 받은 데이터(Domino JSON · 그 JSON 글자 · 감싼 객체 · 이미 정리된 배열) → { events, columns, raw } */
  function normalize(data, map) {
    var d = data;
    for (var guard = 0; guard < 4; guard++) {
      if (typeof d === 'string') { try { d = JSON.parse(d.replace(/^\uFEFF/, '')); } catch (e) { break; } continue; }
      if (d && !Array.isArray(d) && typeof d === 'object' && !d.viewentry) {
        var keys = Object.keys(d), inner = null;
        for (var i = 0; i < keys.length; i++) {
          var x = d[keys[i]];
          if (x && typeof x === 'object' && x.viewentry) { inner = x; break; }
          if (typeof x === 'string' && x.indexOf('viewentry') >= 0) { inner = x; break; }
        }
        if (inner) { d = inner; continue; }
      }
      break;
    }
    var events = [], colNames = {};
    if (Array.isArray(d) && d.length && (d[0].start || d[0].title)) {               // 이미 정리된 모양 [{title,start,end,location,allDay}]
      d.forEach(function (x, i) {
        var s = parseDominoDate(x.start) || (x.start ? { date: new Date(x.start), allDay: !!x.allDay } : null);
        if (!s || isNaN(s.date)) return;
        var e = x.end ? (parseDominoDate(x.end) || { date: new Date(x.end) }) : null;
        events.push({ id: String(x.id || i) + '@' + s.date.getTime(), title: String(x.title || '(제목 없음)'), start: s.date,
          end: e && !isNaN(e.date) ? e.date : null, allDay: !!(x.allDay || s.allDay), location: String(x.location || ''), people: [],
          cat: catOf(String(x.title || '')).k, color: x.color || catOf(String(x.title || '')).c, cols: {} });
      });
    } else {
      vals(d && d.viewentry).forEach(function (entry) {
        if (!entry || typeof entry !== 'object') return;
        Object.keys(columns(entry)).forEach(function (n) { colNames[n] = true; });
        var ev = toEvent(entry, map);
        if (ev) events.push(ev);
      });
    }
    var seen = {};
    events = events.filter(function (e) { if (seen[e.id + '\u0000' + e.title]) return false; seen[e.id + '\u0000' + e.title] = true; return true; });
    // 같은 제목·같은 시간이 여러 문서로 들어오면(참석자마다 한 건 등) 하나로 합치고 사람만 모은다
    var byKey = {};
    events = events.filter(function (e) {
      var k = e.title + '|' + e.start.getTime() + '|' + (e.end ? e.end.getTime() : '') + '|' + e.allDay;
      var first = byKey[k];
      if (!first) { byKey[k] = e; return true; }
      (e.people || []).forEach(function (p) { if (first.people.indexOf(p) < 0) first.people.push(p); });
      return false;
    });
    events.sort(function (a, b) { return (a.start - b.start) || a.title.localeCompare(b.title); });
    return { events: events, columns: Object.keys(colNames), raw: d };
  }

  root.Domino = { CATS: CATS, catOf: catOf, normalize: normalize, parseDominoDate: parseDominoDate, columns: columns, toEvent: toEvent };
})(typeof window !== 'undefined' ? window : globalThis);
