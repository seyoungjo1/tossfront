/* PC 키보드 패드 버튼 아이콘 (일정판 · 키보드 설정 사이트가 함께 쓴다). 선만 쓰는 24×24 아이콘 */
(function (root) {
  'use strict';
  var P = {
    app: '<rect x="3.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.6"/>',
    folder: '<path d="M3.5 7.5a2 2 0 0 1 2-2h4l2 2.2h7a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>',
    doc: '<path d="M7 3.5h7l4 4V20a.5.5 0 0 1-.5.5h-10.5A.5.5 0 0 1 6.5 20V4A.5.5 0 0 1 7 3.5z"/><path d="M14 3.5V8h4M9.5 12h5M9.5 15.5h5"/>',
    sheet: '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M4 9.5h16M4 15h16M10 4v16"/>',
    mail: '<rect x="3.5" y="5.5" width="17" height="13" rx="2"/><path d="m4 7 8 6 8-6"/>',
    globe: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.5 2.6 3.6 5.4 3.6 8.5S14.5 17.9 12 20.5C9.5 17.9 8.4 15.1 8.4 12S9.5 6.1 12 3.5z"/>',
    calc: '<rect x="5.5" y="3.5" width="13" height="17" rx="2"/><rect x="8" y="6" width="8" height="3.5" rx=".6"/><path d="M8.5 13h.01M12 13h.01M15.5 13h.01M8.5 16.5h.01M12 16.5h.01M15.5 16.5h.01"/>',
    chart: '<path d="M4 20V10M10 20V4M16 20v-7M21 20H3"/>',
    terminal: '<rect x="3.5" y="4.5" width="17" height="15" rx="2"/><path d="m7.5 9.5 3 2.5-3 2.5M12.5 15h4"/>',
    camera: '<path d="M4 8.5a2 2 0 0 1 2-2h2l1.5-2h5L16 6.5h2a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/><circle cx="12" cy="12.5" r="3.5"/>',
    lock: '<rect x="4.5" y="10.5" width="15" height="10" rx="2.5"/><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"/>',
    power: '<path d="M12 3.5v8M7.2 6.5a7.5 7.5 0 1 0 9.6 0"/>',
    search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m15.5 15.5 5 5"/>',
    music: '<path d="M9 18V5.5l11-2V16"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="16" r="2.5"/>',
    play: '<path d="M7 4.5v15l12-7.5z"/>',
    star: '<path d="m12 3.5 2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.8l-5.2 2.8 1-5.8-4.3-4.1 5.9-.9z"/>',
    gear: '<circle cx="12" cy="12" r="3"/><path d="M12 2.8v2.4M12 18.8v2.4M2.8 12h2.4M18.8 12h2.4M5.5 5.5l1.7 1.7M16.8 16.8l1.7 1.7M5.5 18.5l1.7-1.7M16.8 7.2l1.7-1.7"/>',
    keyboard: '<rect x="2.5" y="6" width="19" height="12" rx="2"/><path d="M6 10h.01M9.5 10h.01M13 10h.01M16.5 10h.01M6 13.5h.01M18 13.5h.01M9 14h6"/>'
  };
  var NAMES = { app: '앱', folder: '폴더', doc: '문서', sheet: '표', mail: '메일', globe: '웹', calc: '계산기', chart: '차트', terminal: '명령창',
    camera: '캡처', lock: '잠금', power: '전원', search: '검색', music: '음악', play: '재생', star: '즐겨찾기', gear: '설정', keyboard: '키보드' };
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  /* 버튼 아이콘 HTML: {t:'preset'|'emoji'|'img', v} */
  function icon(ic) {
    ic = ic || {};
    if (ic.t === 'img' && /^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(ic.v || '')) return '<img alt="" src="' + ic.v + '">';
    if (ic.t === 'emoji' && ic.v) return '<span>' + esc(String(ic.v).slice(0, 8)) + '</span>';
    return '<svg viewBox="0 0 24 24">' + (P[ic.v] || P.keyboard) + '</svg>';
  }
  /* 기본 버튼 (설정 사이트에서 아무것도 안 넣었을 때) */
  var DEFAULT = [
    { label: '작업 표시줄 1번', icon: { t: 'emoji', v: '1️⃣' }, seq: ['WIN+1'] },
    { label: '작업 표시줄 2번', icon: { t: 'emoji', v: '2️⃣' }, seq: ['WIN+2'] },
    { label: '작업 표시줄 3번', icon: { t: 'emoji', v: '3️⃣' }, seq: ['WIN+3'] },
    { label: '메모장', icon: { t: 'preset', v: 'doc' }, seq: ['WIN+R', 'WAIT:600', 'TYPE:notepad', 'ENTER'] },
    { label: '계산기', icon: { t: 'preset', v: 'calc' }, seq: ['WIN+R', 'WAIT:600', 'TYPE:calc', 'ENTER'] },
    { label: '작업 관리자', icon: { t: 'preset', v: 'chart' }, seq: ['CTRL+SHIFT+ESC'] },
    { label: '바탕 화면', icon: { t: 'preset', v: 'app' }, seq: ['WIN+D'] },
    { label: '화면 캡처', icon: { t: 'preset', v: 'camera' }, seq: ['WIN+SHIFT+S'] },
    { label: 'PC 잠금', icon: { t: 'preset', v: 'lock' }, seq: ['WIN+L'] }
  ];
  root.KBD = { PRESETS: P, NAMES: NAMES, icon: icon, DEFAULT: DEFAULT };
})(typeof window !== 'undefined' ? window : this);
