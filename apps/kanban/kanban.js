(function () {
'use strict';
var $ = function (id) { return document.getElementById(id); };
var APP = 'kanban';
var data, profiles = [], pmap = {}, query = '', dragId = null, saveT = 0;

/* ---------- fallback เมื่อเปิดไฟล์ตรงๆ (ไม่มี hub-bridge) ---------- */
function stubHub() {
  var L = { win:'#ffffff',surface:'#fafbfc',sunken:'#f1f3f7',input:'#fbfcfe',ink:'#1f2937',ink2:'#6b7280',ink3:'#9ca3af',line:'#e5e7eb',line2:'#d1d5db',accent:'#2563eb','accent-ink':'#ffffff',hover:'#f5f8ff',sel:'#dbe8fe',star:'#f59e0b' };
  for (var k in L) document.documentElement.style.setProperty('--' + k, L[k]);
  document.documentElement.style.setProperty('--radius', '10px');
  var sample = [
    { key: 'chrome|Default', browser: 'chrome', dir: 'Default', name: 'Claude 01 - Formular', color: '#b45309' },
    { key: 'chrome|Profile 4', browser: 'chrome', dir: 'Profile 4', name: 'Shopee ร้านตาตีมือ', color: '#db2777' },
    { key: 'edge|Profile 1', browser: 'edge', dir: 'Profile 1', name: 'TikTok Ads', color: '#2563eb' }
  ];
  window.hub = {
    profiles: function () { return Promise.resolve(sample); },
    open: function (k) { console.log('hub.open', k); },
    on: function () {},
    store: {
      get: function (id) { try { return Promise.resolve(JSON.parse(localStorage.getItem('hub-' + id))); } catch (e) { return Promise.resolve(null); } },
      set: function (id, d) { localStorage.setItem('hub-' + id, JSON.stringify(d)); return Promise.resolve(); }
    }
  };
}

/* ---------- ข้อมูล ---------- */
function uid() { return Math.random().toString(36).slice(2, 9); }
function fresh() {
  return { version: 1, columns: [
    { id: 'c' + uid(), name: 'ต้องทำ', cards: [] },
    { id: 'c' + uid(), name: 'กำลังทำ', cards: [] },
    { id: 'c' + uid(), name: 'เสร็จ', cards: [] } ] };
}
function norm(d) {
  if (!d || !Array.isArray(d.columns)) return fresh();
  d.version = 1;
  d.columns.forEach(function (c) { if (!Array.isArray(c.cards)) c.cards = []; });
  return d;
}
function save() {
  clearTimeout(saveT);
  saveT = setTimeout(function () { hub.store.set(APP, data); }, 400);
}
function findCard(id) {
  for (var i = 0; i < data.columns.length; i++) {
    var c = data.columns[i], j = c.cards.findIndex(function (x) { return x.id === id; });
    if (j >= 0) return { col: c, i: j, card: c.cards[j] };
  }
  return null;
}
function moveCard(id, colId, idx) {
  var f = findCard(id), to = data.columns.find(function (c) { return c.id === colId; });
  if (!f || !to) return;
  f.col.cards.splice(f.i, 1);
  if (f.col === to && f.i < idx) idx--;
  to.cards.splice(Math.max(0, Math.min(idx, to.cards.length)), 0, f.card);
  save(); render();
}

/* ---------- ช่วยเหลือ ---------- */
function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
function todayStr() { var d = new Date(); return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2); }
function fmtDue(s) { var p = s.split('-'); return +p[2] + '/' + +p[1]; }
function toast(t) { var e = $('toast'); e.textContent = t; e.hidden = false; clearTimeout(toast.t); toast.t = setTimeout(function () { e.hidden = true; }, 1600); }
function match(c) {
  if (!query) return true;
  var p = pmap[c.profile], s = (c.title + ' ' + (c.desc || '') + ' ' + (p ? p.name : '') + ' ' + (c.checks || []).map(function (k) { return k.t; }).join(' ')).toLowerCase();
  return s.indexOf(query) >= 0;
}

/* ---------- วาด ---------- */
function cardEl(c, col) {
  var e = el('div', 'card'); e.draggable = true; e.dataset.id = c.id;
  var checks = c.checks || [], done = checks.filter(function (k) { return k.d; }).length;
  if (checks.length && done === checks.length) e.classList.add('done');
  e.appendChild(el('div', 'ct', c.title));
  if (c.desc) e.appendChild(el('div', 'cd', c.desc));
  var m = el('div', 'meta');
  if (c.due) {
    var t = todayStr(), cls = c.due < t ? 'late' : c.due === t ? 'today' : '';
    m.appendChild(el('span', 'pill ' + cls, '📅 ' + fmtDue(c.due)));
  }
  if (checks.length) m.appendChild(el('span', 'pill' + (done === checks.length ? ' ok' : ''), '☑ ' + done + '/' + checks.length));
  var p = pmap[c.profile];
  if (c.profile) {
    var ch = el('span', 'chip'); ch.title = p ? 'เปิดโปรไฟล์' : 'ไม่พบโปรไฟล์นี้';
    var dot = el('i'); dot.style.background = p ? p.color : 'var(--ink3)';
    ch.appendChild(dot); ch.appendChild(el('span', '', p ? p.name : c.profile));
    ch.onclick = function (ev) { ev.stopPropagation(); if (p) hub.open(p.key); };
    ch.draggable = false;
    m.appendChild(ch);
  }
  if (m.childNodes.length) e.appendChild(m);
  var mv = el('button', 'ib mv', '⇄'); mv.title = 'ย้ายไป…';
  mv.onclick = function (ev) { ev.stopPropagation(); moveMenu(ev, c.id); };
  e.appendChild(mv);
  e.onclick = function () { editCard(c.id); };
  e.ondragstart = function (ev) { dragId = c.id; ev.dataTransfer.effectAllowed = 'move'; ev.dataTransfer.setData('text/plain', c.id); setTimeout(function () { e.classList.add('drag'); }, 0); };
  e.ondragend = function () { dragId = null; e.classList.remove('drag'); clearDrop(); };
  return e;
}

function render() {
  var b = $('board'), n = 0, total = 0, keep = b.scrollLeft;
  b.textContent = '';
  data.columns.forEach(function (col, ci) {
    var ce = el('div', 'col'); ce.dataset.id = col.id;
    var h = el('div', 'ch'), nm = el('div', 'cn', col.name); nm.title = 'ดับเบิลคลิกเพื่อเปลี่ยนชื่อ';
    nm.ondblclick = function () { renameCol(col, h, nm); };
    var cnt = el('span', 'cc');
    var l = el('button', 'ib', '‹'); l.title = 'ย้ายซ้าย'; l.onclick = function () { reorderCol(ci, -1); };
    var r = el('button', 'ib', '›'); r.title = 'ย้ายขวา'; r.onclick = function () { reorderCol(ci, 1); };
    var x = el('button', 'ib', '✕'); x.title = 'ลบคอลัมน์'; x.onclick = function () { delCol(ci, h); };
    h.appendChild(nm); h.appendChild(cnt); h.appendChild(l); h.appendChild(r); h.appendChild(x);
    var body = el('div', 'cb'), shown = 0;
    col.cards.forEach(function (c) { total++; if (!match(c)) return; shown++; body.appendChild(cardEl(c, col)); });
    n += shown;
    cnt.textContent = query ? shown + '/' + col.cards.length : col.cards.length;
    body.ondragover = function (ev) { if (!dragId) return; ev.preventDefault(); ev.dataTransfer.dropEffect = 'move'; showDrop(body, ev.clientY); ce.classList.add('over'); };
    body.ondragleave = function (ev) { if (!body.contains(ev.relatedTarget)) { ce.classList.remove('over'); clearDrop(); } };
    body.ondrop = function (ev) {
      ev.preventDefault(); var idx = dropIndex(col, body, ev.clientY), id = dragId; dragId = null; clearDrop(); ce.classList.remove('over');
      if (id) moveCard(id, col.id, idx);
    };
    var qa = el('input', 'qa'); qa.placeholder = '＋ เพิ่มงาน (Enter)'; qa.dataset.col = col.id;
    qa.onkeydown = function (ev) {
      if (ev.key === 'Enter' && qa.value.trim()) {
        col.cards.push({ id: 'k' + uid(), title: qa.value.trim(), desc: '', due: '', profile: '', checks: [] });
        save(); render();
        var nq = document.querySelector('.qa[data-col="' + col.id + '"]'); if (nq) { nq.focus(); var cb = nq.parentNode.querySelector('.cb'); cb.scrollTop = cb.scrollHeight; }
      }
    };
    ce.appendChild(h); ce.appendChild(body); ce.appendChild(qa); b.appendChild(ce);
  });
  b.scrollLeft = keep;
  $('count').textContent = query ? 'พบ ' + n + ' จาก ' + total : total + ' งาน';
}

/* ---------- drag indicator ---------- */
var dropEl = null;
function clearDrop() { if (dropEl && dropEl.parentNode) dropEl.parentNode.removeChild(dropEl); dropEl = null; }
function visibleCards(body) { return Array.prototype.filter.call(body.children, function (c) { return c.classList.contains('card') && !c.classList.contains('drag'); }); }
function showDrop(body, y) {
  var cs = visibleCards(body), before = null;
  for (var i = 0; i < cs.length; i++) { var r = cs[i].getBoundingClientRect(); if (y < r.top + r.height / 2) { before = cs[i]; break; } }
  if (!dropEl) dropEl = el('div', 'drop');
  if (before) body.insertBefore(dropEl, before); else body.appendChild(dropEl);
}
function dropIndex(col, body, y) {
  var cs = visibleCards(body), before = null;
  for (var i = 0; i < cs.length; i++) { var r = cs[i].getBoundingClientRect(); if (y < r.top + r.height / 2) { before = cs[i]; break; } }
  if (!before) return col.cards.length;
  return col.cards.findIndex(function (c) { return c.id === before.dataset.id; });
}

/* ---------- คอลัมน์ ---------- */
function renameCol(col, h, nm) {
  var i = el('input', 'cn-in'); i.value = col.name; h.replaceChild(i, nm); i.focus(); i.select();
  var fin = function (ok) { if (ok && i.value.trim()) { col.name = i.value.trim(); save(); } render(); };
  i.onkeydown = function (e) { if (e.key === 'Enter') { i.onblur = null; fin(true); } else if (e.key === 'Escape') { i.onblur = null; fin(false); } };
  i.onblur = function () { fin(true); };
}
function reorderCol(i, d) {
  var j = i + d; if (j < 0 || j >= data.columns.length) return;
  var t = data.columns[i]; data.columns[i] = data.columns[j]; data.columns[j] = t; save(); render();
}
function confirmRow(msg, onYes, onNo) {
  var r = el('div', 'cfm'); r.appendChild(el('span', 'cfm-t', msg));
  var n = el('button', 'btn sm', 'ยกเลิก'), y = el('button', 'btn sm danger', 'ลบ');
  n.onclick = function (e) { e.stopPropagation(); onNo(); }; y.onclick = function (e) { e.stopPropagation(); onYes(); };
  r.appendChild(n); r.appendChild(y); return r;
}
function delCol(i, h) {
  var c = data.columns[i];
  h.textContent = '';
  var r = confirmRow('ลบ "' + c.name + '"' + (c.cards.length ? ' + ' + c.cards.length + ' งาน' : '') + ' ?',
    function () { data.columns.splice(i, 1); save(); render(); }, render);
  r.style.flex = '1'; h.appendChild(r);
  r.lastChild.focus();
}

/* ---------- สี/โหมดมืดตามธีม ---------- */
function parseCol(s) {
  s = (s || '').trim(); var m;
  if ((m = /^#([0-9a-f]{3})$/i.exec(s))) return [0, 1, 2].map(function (i) { return parseInt(m[1][i] + m[1][i], 16); });
  if ((m = /^#([0-9a-f]{6})/i.exec(s))) return [0, 2, 4].map(function (i) { return parseInt(m[1].substr(i, 2), 16); });
  if ((m = /^rgba?\(\s*(\d+)[ ,]+(\d+)[ ,]+(\d+)/i.exec(s))) return [+m[1], +m[2], +m[3]];
  return null;
}
function applyScheme() {
  var rs = document.documentElement, cs = getComputedStyle(rs);
  var w = parseCol(cs.getPropertyValue('--win')), a = parseCol(cs.getPropertyValue('--accent'));
  if (w) rs.style.colorScheme = (0.2126 * w[0] + 0.7152 * w[1] + 0.0722 * w[2]) < 128 ? 'dark' : 'light';
  if (a) rs.style.setProperty('--late', (a[0] > 170 && a[1] < 120 && a[2] < 120) ? '#f97316' : '#d93025');
}
/* ---------- เมนูย้าย ---------- */
function closeMenu() { $('menu').hidden = true; }
function moveMenu(ev, id) {
  var m = $('menu'), f = findCard(id); m.textContent = '';
  data.columns.forEach(function (c) {
    var d = el('div', c === f.col ? 'cur' : '', (c === f.col ? '• ' : '') + c.name);
    if (c !== f.col) d.onclick = function () { closeMenu(); moveCard(id, c.id, c.cards.length); };
    m.appendChild(d);
  });
  m.hidden = false;
  var r = ev.target.getBoundingClientRect();
  m.style.left = Math.max(4, Math.min(r.left, innerWidth - m.offsetWidth - 4)) + 'px';
  m.style.top = Math.min(r.bottom + 2, innerHeight - m.offsetHeight - 4) + 'px';
}
document.addEventListener('mousedown', function (e) { if (!$('menu').contains(e.target)) closeMenu(); });

/* ---------- ตัวแก้การ์ด ---------- */
function editCard(id) {
  var f = findCard(id); if (!f) return;
  var c = f.card; c.checks = c.checks || [];
  var ov = $('ov'); ov.textContent = ''; ov.hidden = false;
  var md = el('div', 'modal'); ov.appendChild(md);
  md.appendChild(el('h3', '', 'แก้งาน'));
  var ti = el('input', 'fld'); ti.value = c.title; ti.placeholder = 'ชื่องาน'; md.appendChild(ti);
  var de = el('textarea', 'fld'); de.value = c.desc || ''; de.placeholder = 'รายละเอียดสั้นๆ'; md.appendChild(de);
  var row = el('div', 'row'), a = el('div'), b = el('div');
  a.appendChild(el('div', 'lbl', 'กำหนดส่ง'));
  var du = el('input', 'fld'); du.type = 'date'; du.value = c.due || ''; a.appendChild(du);
  b.appendChild(el('div', 'lbl', 'โปรไฟล์'));
  var pf = el('select', 'fld'); pf.appendChild(new Option('— ไม่ผูก —', ''));
  profiles.forEach(function (p) { pf.appendChild(new Option(p.name + (p.browser === 'edge' ? ' (Edge)' : ''), p.key)); });
  if (c.profile && !pmap[c.profile]) pf.appendChild(new Option(c.profile + ' (ไม่พบ)', c.profile));
  pf.value = c.profile || ''; b.appendChild(pf);
  row.appendChild(a); row.appendChild(b); md.appendChild(row);
  md.appendChild(el('div', 'lbl', 'เช็กลิสต์'));
  var list = el('div'); md.appendChild(list);
  function drawChecks() {
    list.textContent = '';
    c.checks.forEach(function (k, i) {
      var r = el('div', 'ck' + (k.d ? ' d' : '')), cb = el('input'); cb.type = 'checkbox'; cb.checked = !!k.d;
      cb.onchange = function () { k.d = cb.checked; r.classList.toggle('d', k.d); };
      var t = el('input'); t.type = 'text'; t.value = k.t; t.oninput = function () { k.t = t.value; };
      var x = el('button', 'ib', '✕'); x.style.opacity = 1; x.onclick = function () { c.checks.splice(i, 1); drawChecks(); };
      r.appendChild(cb); r.appendChild(t); r.appendChild(x); list.appendChild(r);
    });
  }
  drawChecks();
  var ni = el('input', 'fld'); ni.placeholder = '＋ เพิ่มรายการ (Enter)'; ni.style.marginTop = '6px';
  ni.onkeydown = function (e) { if (e.key === 'Enter' && ni.value.trim()) { c.checks.push({ t: ni.value.trim(), d: false }); ni.value = ''; drawChecks(); } };
  md.appendChild(ni);
  var ft = el('div', 'foot'), del = el('button', 'btn dng', 'ลบงาน'), sp = el('span', 'sp'), ok = el('button', 'btn pri', 'เสร็จ');
  ft.appendChild(del); ft.appendChild(sp); ft.appendChild(ok); md.appendChild(ft);
  function close() {
    c.title = ti.value.trim() || c.title; c.desc = de.value; c.due = du.value; c.profile = pf.value;
    c.checks = c.checks.filter(function (k) { return k.t.trim(); });
    ov.hidden = true; ov.textContent = ''; document.removeEventListener('keydown', key); save(); render();
  }
  function key(e) { if (e.key === 'Escape') close(); }
  document.addEventListener('keydown', key);
  ok.onclick = close;
  ov.onmousedown = function (e) { if (e.target === ov) close(); };
  del.onclick = function () {
    ft.textContent = '';
    var r = confirmRow('ลบงานนี้?', function () {
      f = findCard(id); if (f) f.col.cards.splice(f.i, 1);
      ov.hidden = true; ov.textContent = ''; document.removeEventListener('keydown', key); save(); render();
    }, function () { ft.textContent = ''; ft.appendChild(del); ft.appendChild(sp); ft.appendChild(ok); });
    r.style.flex = '1'; ft.appendChild(r); r.lastChild.focus();
  };
  ti.focus();
}

/* ---------- เริ่มทำงาน ---------- */
function init() {
  if (!window.hub) stubHub();
  applyScheme(); if (hub.on) hub.on('theme', function () { setTimeout(applyScheme, 0); });
  $('q').oninput = (function () { var t; return function () { var v = this.value.trim().toLowerCase(); clearTimeout(t); t = setTimeout(function () { query = v; render(); }, 80); }; })();
  $('addcol').onclick = function () {
    data.columns.push({ id: 'c' + uid(), name: 'คอลัมน์ใหม่', cards: [] }); save(); render();
    var b = $('board'); b.scrollLeft = b.scrollWidth;
    var ns = b.querySelectorAll('.col .cn'); if (ns.length) ns[ns.length - 1].dispatchEvent(new MouseEvent('dblclick'));
  };
  Promise.all([hub.store.get(APP), hub.profiles()]).then(function (r) {
    data = norm(r[0]); profiles = r[1] || []; profiles.forEach(function (p) { pmap[p.key] = p; });
    render();
  });
  window.addEventListener('pagehide', function () { if (saveT) hub.store.set(APP, data); });
}
if (document.readyState === 'complete') init(); else window.addEventListener('load', init);
})();
