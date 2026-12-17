/* WCR Hub — หน้าหลัก
 * กติกาความเร็ว (DESIGN §10): พิมพ์ค้นหา = render แค่ <tbody> (รวมใน requestAnimationFrame) · combo สร้างเนื้อหาตอนเปิดเท่านั้น
 * แถวโปรไฟล์ cache HTML ไว้ต่อโปรไฟล์ · เปลี่ยนแถวที่เลือก = สลับ class ไม่ rebuild
 */
(function () {
  'use strict';
  var hub = window.hub;
  var $ = function (id) { return document.getElementById(id); };
  var ESC_MAP = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
  var esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return ESC_MAP[c]; }); };
  var icon = function (id, cls) { return '<svg class="' + (cls || '') + '"><use href="#i-' + id + '"/></svg>'; };
  var CHK = icon('check', 'chk'), CARET = icon('caret', 'caret');
  var coll = new Intl.Collator(['th', 'en'], { sensitivity: 'base', numeric: true });
  var PALETTE = ['#2563eb', '#db2777', '#ea580c', '#059669', '#7c3aed', '#0891b2', '#c2410c', '#4f46e5', '#d97706', '#0d9488', '#dc2626', '#64748b'];
  var COLOR_KEYS = ['win', 'surface', 'sunken', 'input', 'ink', 'ink2', 'ink3', 'line', 'line2', 'accent', 'accent-ink', 'hover', 'sel', 'star'];
  var FONT = '"Segoe UI Variable Text","Segoe UI","Leelawadee UI","Noto Sans Thai",Tahoma,sans-serif';
  var URL_RE = /^https?:\/\/[^\s"]+$/;
  var ID_RE = /^[a-z0-9-]{1,40}$/;
  var isColor = function (c) { return typeof c === 'string' && /^#[0-9a-f]{6}$/i.test(c); };
  function hashColor(s) { var h = 0; s = String(s); for (var i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0; return PALETTE[Math.abs(h) % PALETTE.length]; }
  /* ---- ช่องทางที่รู้จัก → สีแบรนด์ (แก้/เพิ่มได้ที่นี่ที่เดียว) · [ชื่อ, สี, [ชื่อเรียกอื่น…]] · จับคู่ไม่สนตัวพิมพ์เล็ก/ใหญ่ ---- */
  var CHANNELS = [
    ['TikTok', '#000000', ['ติ๊กต๊อก', 'ติ๊กตอก', 'tik tok']],
    ['Shopee', '#ee4d2d', ['ช้อปปี้', 'ช็อปปี้']],
    ['Shopee Affiliate', '#ee4d2d', ['ช้อปปี้ affiliate']],
    ['Lazada', '#0f146d', ['ลาซาด้า', 'ลาซาร่า']],
    ['Facebook', '#0866ff', ['เฟซบุ๊ก', 'เฟสบุ๊ก', 'เฟซบุ๊ค', 'เฟสบุค', 'fb']],
    ['Meta', '#0081fb', ['เมต้า']],
    ['Instagram', '#e1306c', ['อินสตาแกรม', 'ไอจี', 'ig']],
    ['LINE', '#06c755', ['ไลน์', 'line oa', 'ไลน์ oa']],
    ['YouTube', '#ff0000', ['ยูทูป', 'ยูทูบ']],
    ['Google', '#4285f4', ['กูเกิล']],
    ['Gmail', '#ea4335', ['จีเมล']],
    ['X', '#000000', ['twitter', 'ทวิตเตอร์']],
    ['Threads', '#000000', ['เธรดส์']],
    ['CapCut', '#000000', ['แคปคัท']],
    ['Telegram', '#26a5e4', ['เทเลแกรม']],
    ['Claude', '#d97757', ['คล็อด']],
    ['ChatGPT', '#10a37f', ['openai', 'แชทจีพีที']],
    ['Gemini', '#8e75b2', ['เจมินี']],
    ['Canva', '#00c4cc', ['แคนวา']],
    ['Adobe', '#fa0f00', ['อะโดบี']],
    ['Figma', '#f24e1e', ['ฟิกม่า']],
    ['Notion', '#000000', ['โนชั่น']],
    ['Grab', '#00b14f', ['แกร็บ']],
    ['foodpanda', '#d70f64', ['ฟู้ดแพนด้า']]
  ];
  var chKey = function (s) { return String(s).toLowerCase().replace(/\s+/g, ' ').trim(); };
  var CH_MAP = new Map();
  CHANNELS.forEach(function (c) { var o = { name: c[0], color: c[1] }; CH_MAP.set(chKey(c[0]), o); (c[2] || []).forEach(function (a) { CH_MAP.set(chKey(a), o); }); });
  function channelOf(t) { return CH_MAP.get(chKey(t)) || null; }
  function channelMatches(q) { // ช่องทางที่ชื่อ/ชื่อเรียกอื่นมีคำค้นอยู่ (เฉพาะตอนพิมพ์)
    var k = chKey(q), out = [];
    if (!k) return out;
    CHANNELS.forEach(function (c) {
      if ([c[0]].concat(c[2] || []).some(function (n) { return chKey(n).indexOf(k) >= 0; })) out.push({ name: c[0], color: c[1] });
    });
    return out;
  }
  function canonName(t) { var c = channelOf(t); return c ? c.name : t; }   // "ไลน์"/"fb"/"tiktok" → ชื่อมาตรฐาน
  function defaultTagColor(t) { var c = channelOf(t); return c ? c.color : hashColor(t); }
  function initials(n) { var s = String(n || '').replace(/^[^\p{L}\p{N}]+/u, ''); var c = Array.from(s)[0]; return c ? c.toUpperCase() : '?'; }
  function host(u) { try { return new URL(u).host.replace(/^www\./, ''); } catch (e) { return u; } }
  function uniq(a) { var o = []; a.forEach(function (x) { if (o.indexOf(x) < 0) o.push(x); }); return o; }
  function strs(a) { return Array.isArray(a) ? a.filter(function (x) { return typeof x === 'string' && x.trim(); }).map(function (x) { return x.trim(); }) : []; }
  function pad2(n) { return (n < 10 ? '0' : '') + n; }
  function fmtWhen(ms) {
    if (!ms) return '—';
    var d = new Date(ms), t = new Date(), y = new Date(t); y.setDate(t.getDate() - 1);
    var hm = pad2(d.getHours()) + ':' + pad2(d.getMinutes());
    if (d.toDateString() === t.toDateString()) return 'วันนี้ ' + hm;
    if (d.toDateString() === y.toDateString()) return 'เมื่อวาน ' + hm;
    return pad2(d.getDate()) + '/' + pad2(d.getMonth() + 1) + '/' + pad2(d.getFullYear() % 100);
  }

  /* ================= state ================= */
  var DEF_SETTINGS = { theme: 'light', sort: 'last', sortDir: -1, starsFirst: true, browser: 'all', view: 'list', afterOpen: 'minimize' };
  // หลังเปิดโปรไฟล์ (โหมด host): host อ่านค่านี้เองตอนได้ {cmd:'opened'} · เก็บใน settings.json ด้วย
  var AFTER_OPEN = [['minimize', 'ย่อลงแถบงาน'], ['hide', 'ซ่อนไปที่ถาด'], ['stay', 'ค้างไว้']];
  var isAfterOpen = function (v) { return AFTER_OPEN.some(function (x) { return x[0] === v; }); };
  var SORTS = [['last', 'ใช้ล่าสุด', -1], ['name', 'ชื่อ ก→ฮ / A→Z', 1], ['name-desc', 'ชื่อ ฮ→ก / Z→A', -1], ['email', 'อีเมล A→Z', 1], ['tag', 'แท็ก', 1], ['browser', 'เบราว์เซอร์', 1], ['pw', 'รหัสที่เซฟ มาก→น้อย', -1]];
  var S = { settings: null, data: null, themes: [], apps: [], browsers: { chrome: true, edge: true }, extraDirs: [] };
  // โฟลเดอร์ user-data-dir เพิ่มเติม/บอท (DESIGN §21) · id → { id, label, path, display, browser, profiles }
  var XD = new Map();
  var P = [], PK = new Map();            // โปรไฟล์ที่รวมข้อมูลผู้ใช้แล้ว
  var G = new Map(), KIDS = new Map();   // กลุ่ม: id → group · parent('' = บนสุด) → ลูกเรียงชื่อ
  var sortedCache = null;
  var qWords = [], tagF = null, starOnly = false, pwOnly = false;
  // รหัสผ่านที่เซฟในโปรไฟล์ (DESIGN §19) · server นับตอนว่าง → หน้าเว็บถามทีหลัง (ไม่อยู่ใน /api/boot)
  // เก็บแค่ตัวเลขต่อโปรไฟล์ · รายชื่อเว็บ/ผู้ใช้โหลดตอนเปิด popover เท่านั้น ไม่เก็บค้าง
  var PWS = { loaded: false, pending: true, unavailable: false, items: {}, sig: '' }, pwT = 0, pwTries = 0;
  var view = [], viewIdx = new Map(), rowsList = null, matchCount = 0, selKey = null;
  var flashKeys = new Set(), tmpCollapsed = new Set(), noneCollapsed = false, wasFiltering = false;
  var gEdit = null, gAsk = null, kbStack = [];
  var rowsPending = false, ready = false, rawSig = '';
  var curTab = 'hub';
  var hostState = { autostart: null, hotkey: '' }, pinned = false;
  var rowsEl, tblEl, qEl;

  /* ================= normalize ================= */
  function normSettings(s) {
    var o = Object.assign({}, DEF_SETTINGS, (s && typeof s === 'object') ? s : {});
    if (!SORTS.some(function (x) { return x[0] === o.sort; }) || o.sort === 'name-desc') o.sort = 'last';
    o.sortDir = o.sortDir > 0 ? 1 : -1;
    if (o.view !== 'tree') o.view = 'list';
    if (['all', 'chrome', 'edge', 'bot'].indexOf(o.browser) < 0) o.browser = 'all';
    o.starsFirst = o.starsFirst !== false;
    if (typeof o.theme !== 'string') o.theme = 'light';
    if (!isAfterOpen(o.afterOpen)) o.afterOpen = 'minimize';
    return o;
  }
  function normData(d) {
    var o = (d && typeof d === 'object' && !Array.isArray(d)) ? d : {};
    o.version = 2;
    if (!o.profiles || typeof o.profiles !== 'object' || Array.isArray(o.profiles)) o.profiles = {};
    Object.keys(o.profiles).forEach(function (k) {
      var u = o.profiles[k];
      if (!u || typeof u !== 'object') { delete o.profiles[k]; return; }
      u.emails = Array.isArray(u.emails) ? strs(u.emails) : null;
      u.tags = uniq(strs(u.tags)); u.urls = strs(u.urls); u.star = !!u.star;
      u.group = typeof u.group === 'string' ? u.group : null;
      u.alias = normAlias(u.alias);
    });
    if (!o.tags || typeof o.tags !== 'object' || Array.isArray(o.tags)) o.tags = {};
    Object.keys(o.tags).forEach(function (t) {
      var v = o.tags[t];
      if (!v || typeof v !== 'object') o.tags[t] = { color: defaultTagColor(t) };
      else if (!isColor(v.color)) v.color = defaultTagColor(t);
    });
    if (!Array.isArray(o.groups)) o.groups = [];
    var seen = new Set();
    o.groups = o.groups.filter(function (g) {
      if (!g || typeof g.id !== 'string' || seen.has(g.id)) return false;
      seen.add(g.id); return true;
    });
    o.groups.forEach(function (g) {
      g.name = String(g.name == null ? 'กลุ่ม' : g.name);
      g.parent = (typeof g.parent === 'string' && seen.has(g.parent) && g.parent !== g.id) ? g.parent : null;
      g.collapsed = !!g.collapsed;
      if (!isColor(g.color)) g.color = hashColor(g.id);
    });
    // ตัดวงวน (กลุ่มเป็นแม่ของตัวเองทางอ้อม)
    var byId = new Map(o.groups.map(function (g) { return [g.id, g]; }));
    o.groups.forEach(function (g) {
      var path = new Set([g.id]), c = g;
      while (c && c.parent) {
        if (path.has(c.parent)) { c.parent = null; break; }
        path.add(c.parent); c = byId.get(c.parent);
      }
    });
    return o;
  }
  // ชื่อที่แสดงใน WCR Hub (ชื่อเล่น) · ว่าง/ไม่ใช่ข้อความ = null (ใช้ชื่อใน browser) · server รับได้ไม่เกิน 80 ตัว
  function normAlias(v) { return typeof v === 'string' && v.trim() ? v.trim().slice(0, 80) : null; }
  function normRaw(a) {
    return (Array.isArray(a) ? a : []).filter(function (r) {
      if (r && r.src != null && !(typeof r.src === 'object' && typeof r.src.id === 'string')) r.src = null;
      return r && typeof r.key === 'string' && (r.browser === 'chrome' || r.browser === 'edge') && typeof r.dir === 'string';
    });
  }
  function setExtraDirs(a) {
    S.extraDirs = (Array.isArray(a) ? a : []).filter(function (x) { return x && typeof x.id === 'string' && (x.browser === 'chrome' || x.browser === 'edge'); });
    XD = new Map(S.extraDirs.map(function (x) { return [x.id, x]; }));
  }
  function normThemes(a) {
    return (Array.isArray(a) ? a : []).filter(function (t) { return t && typeof t.id === 'string' && t.colors && typeof t.colors === 'object'; })
      .map(function (t) { t.name = String(t.name || t.id); t.builtin = t.builtin !== false; return t; });
  }
  function normApps(a) {
    return (Array.isArray(a) ? a : []).filter(function (x) { return x && ID_RE.test(x.id); })
      .sort(function (a, b) { return ((+a.order || 100) - (+b.order || 100)) || coll.compare(String(a.name || a.id), String(b.name || b.id)); });
  }

  /* ================= groups ================= */
  function reindexGroups() {
    G = new Map(); KIDS = new Map();
    S.data.groups.forEach(function (g) { G.set(g.id, g); });
    S.data.groups.forEach(function (g) {
      var k = g.parent && G.has(g.parent) ? g.parent : '';
      var a = KIDS.get(k); if (!a) KIDS.set(k, a = []); a.push(g);
    });
    KIDS.forEach(function (a) { a.sort(function (x, y) { return coll.compare(x.name, y.name); }); });
  }
  function treeOrder() {
    var out = [];
    (function walk(pid, depth) { (KIDS.get(pid) || []).forEach(function (g) { out.push({ g: g, depth: depth }); walk(g.id, depth + 1); }); })('', 0);
    return out;
  }
  function isDescendant(id, ofId) { // id อยู่ใต้ ofId ไหม
    var c = G.get(id), guard = 0;
    while (c && c.parent && guard++ < 999) { if (c.parent === ofId) return true; c = G.get(c.parent); }
    return false;
  }
  function newGid() { var id; do { id = 'g-' + Math.random().toString(36).slice(2, 8).padEnd(6, '0'); } while (G.has(id)); return id; }
  function gName(id) { return !id || id === '__none' ? 'ไม่มีกลุ่ม' : (G.get(id) || { name: '?' }).name; }

  /* ================= profiles ================= */
  // สีที่ตั้งไว้จริง: ทะเบียน → สีช่องทาง → hash
  function tagRaw(t) { var r = S.data.tags[t]; return r && isColor(r.color) ? r.color : defaultTagColor(t); }
  // สีสำหรับแสดง: สีมืด/สว่างจัดที่กลืนกับธีม → ผสมกับ --ink ให้มองเห็น
  var vis = { dark: false, ink: '#000000', key: '' };
  function mixHex(a, b, w) { // w = สัดส่วนของ b
    var o = '#'; for (var i = 1; i < 7; i += 2) { var x = parseInt(a.substr(i, 2), 16), y = parseInt(b.substr(i, 2), 16); o += ('0' + Math.round(x + (y - x) * w).toString(16)).slice(-2); }
    return o;
  }
  function shade(c) {
    var l = lum(c);
    if (vis.dark && l < 0.2) return mixHex(c, vis.ink, 0.72);
    if (!vis.dark && l > 0.85) return mixHex(c, vis.ink, 0.6);
    return c;
  }
  function tagColor(t) { return shade(tagRaw(t)); }
  // วงกลมโปรไฟล์สีอ่อน (เช่น Chrome สีพาสเทล #d3e3fd) → ตัวอักษรเข้ม · สีเข้ม → ตัวขาว
  function avCls(c) { return lum(c) > 0.62 ? 'av lt' : 'av'; }
  function paintAv(el, p) {
    el.className = p.avCls; el.style.background = p.color;
    el.innerHTML = esc(p.initial) + '<span class="b"><svg><use href="#i-' + (p.browser === 'edge' ? 'edge' : 'chrome') + '"/></svg></span>';
  }
  function uOf(key, create) {
    var u = S.data.profiles[key];
    if (!u && create) u = S.data.profiles[key] = { emails: null, tags: [], urls: [], star: false, group: null, alias: null };
    return u;
  }
  function merge(r) {
    var u = S.data.profiles[r.key] || {};
    var auto = strs(r.autoEmails);
    var custom = Array.isArray(u.emails);
    var bname = String(r.name || r.dir), alias = normAlias(u.alias);
    if (alias === bname) alias = null;
    var p = {
      raw: r, key: r.key, browser: r.browser, dir: r.dir, name: alias || bname, bname: bname, alias: alias,
      src: r.src ? { id: r.src.id, label: String(r.src.label || 'บอท') } : null,   // โปรไฟล์จากโฟลเดอร์บอท (§21) · เปิดได้ ลบ/สร้าง/ลบรหัสไม่ได้
      color: isColor(r.color) ? r.color : hashColor(r.key), lastUsed: +r.lastUsed || 0,
      autoEmails: auto, gaiaName: r.gaiaName || '', customEmails: custom, emails: custom ? u.emails.slice() : auto,
      tags: (u.tags || []).slice(), urls: (u.urls || []).slice(), star: !!u.star,
      group: u.group && G.has(u.group) ? u.group : null, html: null, hd: null
    };
    p.initial = initials(p.name);
    p.avCls = avCls(p.color);
    p.whenTxt = fmtWhen(p.lastUsed);
    p.hay = [p.name, alias ? bname : '', p.dir, p.gaiaName, p.src ? p.src.label : ''].concat(p.emails, p.tags, p.urls).join(' ').toLowerCase();
    setPw(p);
    return p;
  }
  function setPw(p) { var it = PWS.items[p.key]; p.pw = it && typeof it.count === 'number' ? it : null; p.pwN = p.pw ? p.pw.count : 0; }
  function remerge(p) { Object.assign(p, merge(p.raw)); sortedCache = null; }
  function remergeAll() { P.forEach(function (p) { Object.assign(p, merge(p.raw)); }); sortedCache = null; }
  function rebuildAll(raw) { P = raw.map(merge); PK = new Map(P.map(function (p) { return [p.key, p]; })); sortedCache = null; }
  function patchU(p, patch) { Object.assign(uOf(p.key, true), patch); remerge(p); saveData(); }
  function allTags() {
    var s = new Set(Object.keys(S.data.tags));
    P.forEach(function (p) { p.tags.forEach(function (t) { s.add(t); }); });
    return Array.from(s).sort(coll.compare);
  }
  function registerTag(t) { if (!S.data.tags[t]) S.data.tags[t] = { color: defaultTagColor(t) }; }
  // ตัวเลือกแท็กตอนพิมพ์: แท็กที่มี + ช่องทางที่รู้จักที่ตรงคำค้น (ยังไม่มีในทะเบียนก็แสดง) · ไม่พิมพ์ = เฉพาะแท็กที่มี
  function tagChoices(f) {
    var have = allTags(), fl = f.toLowerCase(), out = have.filter(function (t) { return t.toLowerCase().indexOf(fl) >= 0; });
    if (!f) return out;
    var low = new Map(have.map(function (t) { return [t.toLowerCase(), t]; })), seen = new Set(out);
    channelMatches(f).forEach(function (c) {
      var n = low.get(c.name.toLowerCase()) || c.name;   // ใช้ชื่อที่มีอยู่แล้วก่อน (กันซ้ำต่างตัวพิมพ์)
      if (!seen.has(n)) { out.push(n); seen.add(n); }
    });
    return out;
  }

  function cmp(a, b) {
    var st = S.settings;
    if (st.starsFirst && a.star !== b.star) return a.star ? -1 : 1;
    var d = st.sortDir, r;
    switch (st.sort) {
      case 'name': r = coll.compare(a.name, b.name) * d; break;
      case 'email': r = ((a.emails[0] ? 0 : 1) - (b.emails[0] ? 0 : 1)) || coll.compare(a.emails[0] || '', b.emails[0] || '') * d; break;
      case 'tag': r = ((a.tags[0] ? 0 : 1) - (b.tags[0] ? 0 : 1)) || coll.compare(a.tags[0] || '', b.tags[0] || '') * d; break;
      case 'browser': r = coll.compare(a.browser, b.browser) * d || (b.lastUsed - a.lastUsed); break;
      case 'pw': r = (a.pwN - b.pwN) * d || (b.lastUsed - a.lastUsed); break;
      default: r = (a.lastUsed - b.lastUsed) * d;
    }
    return r || coll.compare(a.name, b.name);
  }
  function sorted() { return sortedCache || (sortedCache = P.slice().sort(cmp)); }
  function isFiltering() { return qWords.length > 0 || !!tagF || starOnly || pwOnly; }
  function match(p) {
    var b = S.settings.browser;
    if (b === 'bot') { if (!p.src) return false; }
    else if (b !== 'all' && p.browser !== b) return false;
    if (starOnly && !p.star) return false;
    if (pwOnly && !(p.pwN > 0)) return false;
    if (tagF && (tagF === '__none' ? p.tags.length : p.tags.indexOf(tagF) < 0)) return false;
    for (var i = 0; i < qWords.length; i++) if (p.hay.indexOf(qWords[i]) < 0) return false;
    return true;
  }

  /* ================= save (debounce 400 ms) ================= */
  var dataT = 0, setT = 0, dataDirty = false, setDirty = false, chain = Promise.resolve();
  function saveData() {
    dataDirty = true; clearTimeout(dataT); dataT = setTimeout(flushData, 400);
  }
  function flushData() {
    clearTimeout(dataT);
    if (!dataDirty) return chain;
    dataDirty = false;
    hub.emit('profiles');
    chain = chain.then(function () { return hub.api('PUT', '/api/data', S.data); })
      .catch(function (e) { dataDirty = true; toast('บันทึกไม่สำเร็จ: ' + e.message, true); });
    return chain;
  }
  function saveSettings() {
    setDirty = true; clearTimeout(setT);
    setT = setTimeout(function () {
      setDirty = false;
      hub.api('PUT', '/api/settings', S.settings).catch(function (e) { setDirty = true; toast('บันทึกการตั้งค่าไม่สำเร็จ: ' + e.message, true); });
    }, 400);
  }
  hub.on('pagehide', function () {
    if (dataDirty) { dataDirty = false; hub.api('PUT', '/api/data', S.data, { keepalive: true }).catch(function () {}); }
    if (setDirty) { setDirty = false; hub.api('PUT', '/api/settings', S.settings, { keepalive: true }).catch(function () {}); }
  });

  /* ================= theme ================= */
  var DEF_COLORS = { win: '#ffffff', surface: '#fafbfc', sunken: '#f1f3f7', input: '#fbfcfe', ink: '#1f2937', ink2: '#6b7280', ink3: '#9ca3af', line: '#e5e7eb', line2: '#d1d5db', accent: '#2563eb', 'accent-ink': '#ffffff', hover: '#f5f8ff', sel: '#dbe8fe', star: '#f59e0b' };
  function lum(hex) { var v = String(hex).replace('#', ''); if (v.length !== 6) return 1; return (0.299 * parseInt(v.substr(0, 2), 16) + 0.587 * parseInt(v.substr(2, 2), 16) + 0.114 * parseInt(v.substr(4, 2), 16)) / 255; }
  function themeById(id) { for (var i = 0; i < S.themes.length; i++) if (S.themes[i].id === id) return S.themes[i]; return null; }
  function themeVars(t) {
    var v = {}, c = t.colors || {};
    COLOR_KEYS.forEach(function (k) { v['--' + k] = typeof c[k] === 'string' && c[k] ? c[k] : DEF_COLORS[k]; });
    v['--radius'] = (isFinite(+t.radius) ? +t.radius : 10) + 'px';
    v['--tag-strength'] = (t.tagStrength == null ? 100 : +t.tagStrength) + '%';
    v['--font'] = FONT;
    v['--scheme'] = lum(v['--win']) < 0.45 ? 'dark' : 'light';
    return v;
  }
  function applyTheme(t) {
    var vars = themeVars(t), st = document.documentElement.style;
    Object.keys(vars).forEach(function (k) { if (k !== '--scheme') st.setProperty(k, vars[k]); });
    st.colorScheme = vars['--scheme'];
    var vk = vars['--scheme'] + (isColor(vars['--ink']) ? vars['--ink'] : '');   // สีแท็กที่มืด/สว่างจัดต้องคำนวณใหม่เมื่อธีมเปลี่ยนมืด↔สว่าง
    if (vk !== vis.key) {
      vis.key = vk; vis.dark = vars['--scheme'] === 'dark'; vis.ink = isColor(vars['--ink']) ? vars['--ink'] : (vis.dark ? '#ffffff' : '#000000');
      if (P.length) { invalidateRows(); if (typeof renderRows === 'function') renderRows(true); }
    }
    var deco = $('deco');
    if (t.decoration && ID_RE.test(t.decoration)) {
      deco.onerror = function () { deco.hidden = true; };
      deco.onload = function () { deco.hidden = false; };
      var src = '/themes/deco/' + t.decoration + '.svg';
      if (deco.getAttribute('src') !== src) { deco.hidden = true; deco.src = src; } else deco.hidden = false;
    } else { deco.hidden = true; deco.removeAttribute('src'); }
    hub._setTheme(t.id, vars);
  }
  function setTheme(id) {
    var t = themeById(id); if (!t) return;
    S.settings.theme = id; saveSettings(); applyTheme(t);
  }
  var swatch = function (t) { var c = t.colors || {}; return '<span class="sw" style="background:linear-gradient(135deg,' + esc(c.win) + ' 0 45%,' + esc(c.accent) + ' 45% 70%,' + esc(c.surface) + ' 70%)"></span>'; };

  /* ================= combo box ================= */
  var combos = [];
  function closeCombos(except) { combos.forEach(function (c) { if (c !== except && c.open) c.hide(); }); }
  function optHtml(x) {
    if (x.sep) return '<div class="opt-sep"></div>';
    if (x.h) return '<div class="opt-h">' + esc(x.h) + '</div>';
    if (x.raw) return x.raw;
    return '<div class="opt' + (x.on ? ' on' : '') + '" data-v="' + esc(x.v) + '"' + (x.style ? ' style="' + x.style + '"' : '') + '>' + CHK + (x.pre || '') +
      '<span class="nm2">' + esc(x.t) + '</span>' + (x.cnt != null ? '<span class="cnt">' + x.cnt + '</span>' : '') + (x.post || '') + '</div>';
  }
  function Combo(el, o) {
    el.innerHTML = '<button class="combo-btn" type="button"' + (o.title ? ' title="' + esc(o.title) + '"' : '') + '></button>';
    var btn = el.firstChild, pop = null;
    var self = {
      el: el, open: false,
      setLabel: function () { btn.innerHTML = o.label() + (o.noCaret ? '' : CARET); if (o.tip) btn.title = o.tip(); },
      fill: function () {
        var st = pop.querySelector('.opts'), top = st ? st.scrollTop : 0;
        pop.innerHTML = '<div class="opts">' + o.build().map(optHtml).join('') + '</div>' + (o.extra ? o.extra() : '');
        pop.querySelector('.opts').scrollTop = top;
      },
      show: function () {
        closeCombos(self); closeFloating();
        pop = document.createElement('div'); pop.className = 'combo-pop';
        el.appendChild(pop); self.fill(); el.classList.add('open'); self.open = true;
        var on = pop.querySelector('.opt.on'); if (on && on.scrollIntoView) on.scrollIntoView({ block: 'nearest' });
        if (o.onShow) o.onShow();
      },
      hide: function () { if (pop) { pop.remove(); pop = null; } el.classList.remove('open'); self.open = false; if (o.onClose) o.onClose(); }
    };
    btn.addEventListener('click', function (e) { e.stopPropagation(); if (self.open) self.hide(); else self.show(); });
    el.addEventListener('click', function (e) {
      if (!pop || !pop.contains(e.target)) return;
      e.stopPropagation();
      var opt = e.target.closest('.opt[data-v]'); if (!opt) return;
      var keep = o.onPick(opt.dataset.v, e);
      self.setLabel();
      if (!self.open) return;
      if (keep) self.fill(); else self.hide();
    });
    combos.push(self); self.setLabel();
    return self;
  }
  document.addEventListener('click', function (e) { if (!e.target.closest || !e.target.closest('.combo')) closeCombos(); });

  var tagCombo, sortCombo, themeCombo, mgCombo, npCombo, themeAsk = null, setView = 'main';
  function makeCombos() {
    tagCombo = Combo($('c-tag'), {
      label: function () {
        var dot = tagF && tagF !== '__none' ? '<span class="dot" style="background:' + esc(tagColor(tagF)) + '"></span>' : tagF === '__none' ? '<span class="dot none"></span>' : '<span class="dot"></span>';
        return dot + '<b>' + esc(tagF === null ? 'ทุกแท็ก' : tagF === '__none' ? 'ไม่มีแท็ก' : tagF) + '</b>';
      },
      build: function () {
        var cnt = new Map(), none = 0;
        P.forEach(function (p) { if (!p.tags.length) none++; p.tags.forEach(function (t) { cnt.set(t, (cnt.get(t) || 0) + 1); }); });
        var tags = Array.from(cnt.keys()).sort(coll.compare);
        return [{ v: '', t: 'ทั้งหมด', on: tagF === null, cnt: P.length, pre: '<span class="dot"></span>' }, { sep: 1 }]
          .concat(tags.map(function (t) { return { v: t, t: t, on: tagF === t, cnt: cnt.get(t), pre: '<span class="dot" style="background:' + esc(tagColor(t)) + '"></span>' }; }))
          .concat([{ sep: 1 }, { v: '__none', t: 'ยังไม่มีแท็ก', on: tagF === '__none', cnt: none, pre: '<span class="dot none"></span>' }]);
      },
      extra: function () { return '<div class="opt-sep"></div><div class="opt" data-v="__manage">' + CHK + icon('edit', 'oic') + '<span class="nm2">จัดการแท็ก…</span></div>'; },
      onPick: function (v) {
        if (v === '__manage') { tagCombo.hide(); openTagManager(); return false; }
        tagF = v || null; selKey = null; resetScroll = true; renderAll(); return false;
      }
    });
    // ปุ่มไอคอน ⇅ เล็กๆ (ไม่มีข้อความ) · tooltip บอกที่เรียงอยู่ · จุด accent = ไม่ใช่ค่าเริ่ม (ใช้ล่าสุด)
    sortCombo = Combo($('c-sort'), {
      noCaret: true,
      tip: function () { var cur = curSortId(); return 'เรียง: ' + (SORTS.filter(function (s) { return s[0] === cur; })[0] || ['', 'กำหนดเอง'])[1]; },
      label: function () { return icon('sort', 'lic') + (curSortId() !== 'last' ? '<span class="sdot"></span>' : ''); },
      build: function () {
        var cur = curSortId();
        return [{ h: 'เรียงตาม' }].concat(SORTS.filter(function (s) { return s[0] !== 'pw' || !PWS.unavailable; }).map(function (s) { return { v: s[0], t: s[1], on: cur === s[0] }; }))
          .concat([{ sep: 1 }, { v: '__stars', t: '★ ติดดาวขึ้นบนสุดเสมอ', on: S.settings.starsFirst }]);
      },
      onPick: function (v) {
        if (v === '__stars') S.settings.starsFirst = !S.settings.starsFirst;
        else { var s = SORTS.filter(function (x) { return x[0] === v; })[0]; if (!s) return false; S.settings.sort = v === 'name-desc' ? 'name' : v; S.settings.sortDir = s[2]; }
        sortedCache = null; saveSettings(); renderAll(); return v === '__stars';
      }
    });
    // ⚙ ตั้งค่า: (host) สวิตช์เปิดพร้อม Windows · ธีม ▸ · คีย์ลัด · ออก — นอกโหมด host = รายการธีมอย่างเดียว
    themeCombo = Combo($('c-set'), {
      noCaret: true, title: 'ตั้งค่า',
      label: function () { return icon('gear', 'pal'); },
      build: function () {
        var cur = S.settings.theme, curT = themeById(cur);
        var trashOpt = { raw: '<div class="opt" data-v="__trash">' + icon('trash', 'oic') + '<span class="nm2">ถังขยะ</span>' +
          (trashN ? '<span class="trn">' + trashN + '</span>' : '') + '</div>' };
        var xdOpt = { raw: '<div class="opt" data-v="__xd" title="เพิ่มโปรไฟล์ Chrome/Edge ที่บอทเปิดด้วยโฟลเดอร์ของตัวเอง"><span class="oic oemo">🤖</span><span class="nm2">เบราว์เซอร์อื่น / บอท</span>' +
          (S.extraDirs.length ? '<span class="cnt">' + S.extraDirs.length + '</span>' : '') + '</div>' };
        if (hub.host && setView === 'main') {
          var ao = S.settings.afterOpen;
          return [
            { raw: '<div class="opt swrow" data-v="__auto" role="switch" aria-checked="' + !!hostState.autostart + '">' + icon('power', 'oic') +
              '<span class="nm2">เปิดพร้อม Windows</span><span class="tgl' + (hostState.autostart ? ' on' : '') + '"></span></div>' },
            { raw: '<div class="opt segrow" data-v="__ao">' + icon('open', 'oic') + '<span class="nm2">หลังเปิดโปรไฟล์</span><div class="seg" id="ao-seg">' +
              AFTER_OPEN.map(function (x) { return '<button type="button" data-ao="' + x[0] + '"' + (x[0] === ao ? ' class="on"' : '') + '>' + esc(x[1]) + '</button>'; }).join('') + '</div></div>' },
            { raw: '<div class="opt" data-v="__themes">' + icon('palette', 'oic') + '<span class="nm2">ธีม</span>' +
              (curT ? '<span class="dot" style="background:' + esc((curT.colors || {}).accent || '') + '"></span><span class="cnt">' + esc(curT.name) + '</span>' : '') + icon('tri', 'oic sub-ar') + '</div>' },
            xdOpt,
            trashOpt,
            { sep: 1 },
            { raw: '<div class="opt-h hk">คีย์ลัดเปิด/ซ่อน<kbd>' + esc(hostState.hotkey || 'Ctrl+Alt+Space') + '</kbd></div>' },
            { raw: '<div class="opt" data-v="__quit">' + icon('x', 'oic') + '<span class="nm2">ออกจาก WCR Hub</span></div>' }
          ];
        }
        var mine = S.themes.filter(function (t) { return !t.builtin; });
        var opt = function (t) {
          if (themeAsk === t.id) return { raw: '<div class="opt ask" data-v="__ask">' + swatch(t) + '<span class="nm2">ลบธีม <b>' + esc(t.name) + '</b>?</span><button class="btn sm" data-tno>ยกเลิก</button><button class="btn danger sm" data-tyes="' + esc(t.id) + '">ลบ</button></div>' };
          return { v: t.id, t: t.name, on: t.id === cur, pre: swatch(t), post: t.builtin ? '' : '<button class="odel" title="ลบธีมนี้" data-tdel="' + esc(t.id) + '">' + icon('trash') + '</button>' };
        };
        var o = hub.host ? [{ raw: '<div class="opt back" data-v="__back">' + icon('tri', 'oic back-ar') + '<span class="nm2">ธีม</span></div>' }, { sep: 1 }] : [{ h: 'ธีม' }];
        o = o.concat(S.themes.filter(function (t) { return t.builtin; }).map(opt));
        if (mine.length) o = o.concat([{ sep: 1 }, { h: 'ธีมของฉัน / ทีม' }], mine.map(opt));
        o = o.concat([{ sep: 1 }, { v: '__new', t: 'สร้างธีมของฉัน…', pre: '<span class="sw new">+</span>' }]);
        return hub.host ? o : o.concat([{ sep: 1 }, xdOpt, trashOpt]);
      },
      onShow: function () { refreshTrashN(); },
      onClose: function () { themeAsk = null; setView = 'main'; },
      onPick: function (v, e) {
        if (v === '__ao') {
          var ab = e.target.closest('[data-ao]');
          if (ab) setAfterOpen(ab.dataset.ao, true);
          return true;
        }
        if (v === '__trash') { themeCombo.hide(); openTrash(); return false; }
        if (v === '__xd') { themeCombo.hide(); openXd(); return false; }
        var del = e.target.closest('[data-tdel]');
        if (del) { themeAsk = del.dataset.tdel; return true; }
        if (v === '__ask') {
          if (e.target.closest('[data-tno]')) { themeAsk = null; return true; }
          var y = e.target.closest('[data-tyes]'); if (y) { deleteTheme(y.dataset.tyes); return true; }
          return true;
        }
        if (v === '__themes') { setView = 'theme'; return true; }
        if (v === '__back') { setView = 'main'; themeAsk = null; return true; }
        if (v === '__new') { themeCombo.hide(); openThemeEditor(); return false; }
        if (v === '__auto') { hostState.autostart = !hostState.autostart; hub.hostPost({ cmd: 'autostart', on: hostState.autostart }); return true; }
        if (v === '__quit') { flushData(); hub.hostPost({ cmd: 'quit' }); return false; }
        var t = themeById(v); if (t) { setTheme(v); toast('ธีม: ' + t.name); }
        return false;
      }
    });
    mgCombo = Combo($('c-mgroup'), groupComboOpts(function () { return draft && draft.group; }, function (v) { draft.group = v || null; }));
    npCombo = Combo($('c-npgroup'), groupComboOpts(function () { return npGroup; }, function (v) { npGroup = v || null; }));
    npCombo.el.classList.add('right');
  }
  function groupComboOpts(get, set) {
    return {
      label: function () {
        var id = get(), g = id && G.get(id);
        return g ? '<svg class="gfold" style="color:' + esc(g.color) + '"><use href="#i-folder"/></svg><b>' + esc(g.name) + '</b>'
          : '<svg class="gfold" style="color:var(--ink3)"><use href="#i-folder-o"/></svg><b>ไม่มีกลุ่ม</b>';
      },
      build: function () {
        var id = get();
        return [{ v: '', t: 'ไม่มีกลุ่ม', on: !id, pre: '<svg class="gfold" style="color:var(--ink3)"><use href="#i-folder-o"/></svg>' }]
          .concat(treeOrder().length ? [{ sep: 1 }] : [])
          .concat(treeOrder().map(function (x) {
            return { v: x.g.id, t: x.g.name, on: id === x.g.id, style: 'padding-left:' + (10 + x.depth * 16) + 'px', pre: '<svg class="gfold" style="color:' + esc(x.g.color) + '"><use href="#i-folder"/></svg>' };
          }));
      },
      onPick: function (v) { set(v); return false; }
    };
  }
  // ให้ label ของ combo กลุ่มอัปเดตหลังเลือก
  function refreshGroupCombos() { if (mgCombo) mgCombo.setLabel(); if (npCombo) npCombo.setLabel(); }
  function curSortId() { return S.settings.sort === 'name' && S.settings.sortDir < 0 ? 'name-desc' : S.settings.sort; }

  /* ================= render ================= */
  function rowHtml(p, depth) {
    if (p.html !== null && p.hd === depth) return p.html;
    var em = p.emails, tree = depth >= 0;
    var links = p.urls.length ? '<span class="link">↗ ' + esc(p.urls.map(host).join(', ')) + '</span>' : '';
    // มีชื่อเล่น → บรรทัดรองบอกชื่อจริงใน browser แทนชื่อโฟลเดอร์
    var sub = p.alias ? 'ชื่อใน ' + brName(p) + ': ' + esc(p.bname) + (links ? ' · ' + links : '') : (links || esc(p.dir));
    var tags = p.tags.map(function (t) { return '<span class="tag" style="--c:' + esc(tagColor(t)) + '">' + esc(t) + '</span>'; }).join('');
    var h = '<tr data-k="' + esc(p.key) + '"' + (tree ? ' draggable="true"' : '') + '>' +
      '<td><button class="star' + (p.star ? ' on' : '') + '" title="ติดดาว (Ctrl+D)">' + (p.star ? '★' : '☆') + '</button></td>' +
      '<td><div class="who"' + (tree ? ' style="padding-left:' + (depth * 16) + 'px"' : '') + '><div class="' + p.avCls + '" style="background:' + esc(p.color) + '">' + esc(p.initial) +
      '<span class="b ' + (p.browser === 'edge' ? 'be' : 'bc') + '"></span></div>' +
      '<div><div class="nm"><span class="nmt" title="' + esc(p.name) + ' · คลิกเพื่อตั้งชื่อที่แสดง">' + esc(p.name) + '</span>' + botBadge(p) + '</div><div class="sub">' + sub + '</div></div></div></td>' +
      '<td class="em ed-cell" title="คลิกเพื่อแก้อีเมล">' + (em.length ? '<div class="emw"><span class="mail">' + esc(em[0]) + '</span>' +
        (em.length > 1 ? '<span class="more" title="' + esc(em.slice(1).join('\n')) + '">+' + (em.length - 1) + '</span>' : '') + '</div>' : '<span class="muted">—</span>') + '</td>' +
      '<td class="tg ed-cell" title="คลิกเพื่อแก้แท็ก"><div class="tgw">' + (tags || '<span class="muted">—</span>') + '</div></td>' +
      '<td class="pw">' + pwCell(p) + '</td>' +
      '<td class="when">' + p.whenTxt + '</td>' +
      '<td class="acts"><button class="ic ed" title="แก้ (F2)"></button><button class="ic go" title="เปิด (Enter)"></button></td></tr>';
    p.html = h; p.hd = depth;
    return h;
  }
  // ป้าย 🤖 ของโปรไฟล์จากโฟลเดอร์บอท (§21) · tooltip = ที่อยู่โฟลเดอร์
  function botBadge(p) {
    if (!p.src) return '';
    var x = XD.get(p.src.id);
    return '<span class="botb" title="' + esc('โฟลเดอร์บอท: ' + (x ? x.display || x.path : p.src.label) + '\nเปิดได้ · ลบโปรไฟล์/ลบรหัสจากที่นี่ไม่ได้') + '">🤖 ' + esc(p.src.label) + '</span>';
  }
  function pwCell(p) {
    var it = p.pw;
    if (it && it.count > 0) return '<button class="pwn" title="' + it.count + ' รหัส · ' + it.accounts + ' บัญชี — คลิกดูรายการ">' + it.count + '</button>';
    if (!it && !PWS.unavailable && (!PWS.loaded || PWS.pending)) return '<span class="pww" title="กำลังนับรหัสที่เซฟ…">…</span>';
    return '<span class="muted">—</span>';
  }
  function brName(p) { return p.browser === 'edge' ? 'Edge' : 'Chrome'; }
  function invalidateRows() { P.forEach(function (p) { p.html = null; }); }
  function subtreeAll(id) { // จำนวนโปรไฟล์ทั้งหมดในกลุ่ม (ไม่สนตัวกรอง) + มีกลุ่มย่อยไหม
    var ids = new Set([id]);
    var stack = [id];
    while (stack.length) { var c = stack.pop(); (KIDS.get(c) || []).forEach(function (g) { ids.add(g.id); stack.push(g.id); }); }
    var n = 0; P.forEach(function (p) { if (p.group && ids.has(p.group)) n++; });
    return { n: n, kids: (KIDS.get(id) || []).length };
  }
  function groupRowHtml(r) {
    var id = r.none ? '__none' : r.g.id, pad = r.depth * 16;
    if (!r.none && gAsk === id) {
      var st = subtreeAll(id);
      return '<tr class="grp ask" data-g="' + esc(id) + '"><td></td><td colspan="6" class="gc"><div class="gask" style="padding-left:' + pad + 'px">' +
        '<span>ลบกลุ่ม <b>' + esc(r.g.name) + '</b>?' + (st.n ? ' โปรไฟล์ ' + st.n + ' ตัวจะไปอยู่ "ไม่มีกลุ่ม"' : '') + (st.kids ? ' · กลุ่มย่อยขึ้นไปชั้นบน' : '') + '</span>' +
        '<span class="sp"></span><button class="btn sm" data-gno>ยกเลิก</button><button class="btn danger sm" data-gyes>ลบ</button></div></td></tr>';
    }
    var editing = !r.none && gEdit === id;
    var name = editing ? '<input class="inl g" data-gedit value="' + esc(r.g.name) + '" maxlength="60">' : '<span class="gname">' + (r.none ? 'ไม่มีกลุ่ม' : esc(r.g.name)) + '</span>';
    return '<tr class="grp' + (r.collapsed ? ' col' : '') + (r.none ? ' none' : '') + '" data-g="' + esc(id) + '"' + (r.none || editing ? '' : ' draggable="true"') + '>' +
      '<td></td><td colspan="3" class="gc"><div class="gw" style="padding-left:' + pad + 'px">' + icon('tri', 'tw') +
      '<svg class="gfold" style="color:' + (r.none ? 'var(--ink3)' : esc(r.g.color)) + '"><use href="#i-' + (r.none ? 'folder-o' : 'folder') + '"/></svg>' +
      name + '<span class="gcnt">' + r.count + '</span></div></td>' +
      '<td class="pw gc">' + (r.pw > 0 ? '<span class="gpw" title="รวมรหัสที่เซฟในกลุ่มนี้">' + r.pw + '</span>' : '') + '</td><td class="gc"></td>' +
      '<td class="acts gc">' + (r.none ? '' : '<span class="gacts"><button class="ic" data-ga="ren" title="เปลี่ยนชื่อ">' + icon('edit') + '</button>' +
        '<button class="ic" data-ga="sub" title="กลุ่มย่อย">' + icon('plus') + '</button><button class="ic del" data-ga="del" title="ลบกลุ่ม">' + icon('trash') + '</button></span>') + '</td></tr>';
  }
  function isCollapsed(gid) {
    if (isFiltering()) return tmpCollapsed.has(gid);
    if (gid === '__none') return noneCollapsed;
    var g = G.get(gid); return !!(g && g.collapsed);
  }
  function setCollapsed(gid, v) {
    if (isFiltering()) { if (v) tmpCollapsed.add(gid); else tmpCollapsed.delete(gid); return; }
    if (gid === '__none') { noneCollapsed = v; return; }
    var g = G.get(gid); if (g && g.collapsed !== v) { g.collapsed = v; saveData(); }
  }
  function buildTree(list) {
    var filtering = isFiltering();
    var byG = new Map();
    list.forEach(function (p) { var g = p.group || ''; var a = byG.get(g); if (!a) byG.set(g, a = []); a.push(p); });
    var cnt = new Map(), pws = new Map();
    function count(id) {
      if (cnt.has(id)) return cnt.get(id);
      var n = (byG.get(id) || []).length;
      (KIDS.get(id) || []).forEach(function (g) { n += count(g.id); });
      cnt.set(id, n); return n;
    }
    function pwSum(id) { // รวมรหัสที่เซฟของโปรไฟล์ในกลุ่ม (รวมกลุ่มย่อย · ตามตัวกรองเดียวกับจำนวน)
      if (pws.has(id)) return pws.get(id);
      var n = 0;
      (byG.get(id) || []).forEach(function (p) { n += p.pwN; });
      (KIDS.get(id) || []).forEach(function (g) { n += pwSum(g.id); });
      pws.set(id, n); return n;
    }
    rowsList = []; view = [];
    (function walk(pid, depth) {
      (KIDS.get(pid) || []).forEach(function (g) {
        var n = count(g.id);
        if (filtering && !n) return;
        var col = isCollapsed(g.id);
        rowsList.push({ g: g, depth: depth, count: n, collapsed: col, pw: pwSum(g.id) });
        if (col) return;
        walk(g.id, depth + 1);
        (byG.get(g.id) || []).forEach(function (p) { rowsList.push({ p: p, depth: depth + 1 }); view.push(p); });
      });
    })('', 0);
    var none = byG.get('') || [];
    if (!filtering || none.length) {
      var col = isCollapsed('__none');
      rowsList.push({ none: true, depth: 0, count: none.length, collapsed: col, pw: none.reduce(function (a, p) { return a + p.pwN; }, 0) });
      if (!col) none.forEach(function (p) { rowsList.push({ p: p, depth: 1 }); view.push(p); });
    }
  }
  /* ---------- tbody แบบ virtual: วาดเฉพาะแถวที่มองเห็น (+ เผื่อบน/ล่าง) · ความสูงแถวคงที่ ---------- */
  var items = [], offs = [0], itemIdx = new Map(), winA = 0, winB = 0, H_P = 52, H_G = 41, headH = 0, measured = { p: false, g: false };
  var OVER = 320, resetScroll = false, scrollPending = false;
  function computeView() {
    var f = isFiltering();
    if (f !== wasFiltering) { tmpCollapsed.clear(); wasFiltering = f; }
    var list = sorted().filter(match);
    matchCount = list.length;
    if (S.settings.view === 'tree') buildTree(list); else { rowsList = null; view = list; }
    viewIdx = new Map(); view.forEach(function (p, i) { viewIdx.set(p.key, i); });
    if (!viewIdx.has(selKey)) selKey = view.length ? view[0].key : null;
    items = rowsList || view.map(function (p) { return { p: p, depth: -1 }; });
    computeOffsets();
  }
  function computeOffsets() {
    var n = items.length, y = 0;
    offs = new Array(n + 1); itemIdx = new Map();
    for (var i = 0; i < n; i++) {
      var it = items[i]; offs[i] = y; y += it.p ? H_P : H_G;
      itemIdx.set(it.p ? it.p.key : 'g:' + (it.none ? '__none' : it.g.id), i);
    }
    offs[n] = y;
  }
  function idxAt(y) {
    if (y <= 0 || !items.length) return 0;
    var lo = 0, hi = items.length - 1;
    while (lo < hi) { var m = (lo + hi + 1) >> 1; if (offs[m] <= y) lo = m; else hi = m - 1; }
    return lo;
  }
  var spacer = function (h) { return '<tr class="spc"><td colspan="7" style="height:' + h + 'px"></td></tr>'; };
  function paintWindow() {
    if (!headH) headH = tblEl.querySelector('thead').offsetHeight || 36;
    var n = items.length, ch = tblEl.clientHeight || 700, st = tblEl.scrollTop;
    st = Math.max(0, Math.min(st, offs[n] + headH - ch));
    var a = idxAt(st - headH - OVER), b = n ? Math.min(n, idxAt(st - headH + ch + OVER) + 1) : 0;
    var h = a > 0 ? spacer(offs[a]) : '';
    for (var i = a; i < b; i++) { var r = items[i]; h += r.p ? rowHtml(r.p, r.depth) : groupRowHtml(r); }
    if (b < n) h += spacer(offs[n] - offs[b]);
    rowsEl.innerHTML = h; winA = a; winB = b;
    if (flashKeys.size) flashKeys.forEach(function (k) { var tr = trOf(k); if (tr) tr.classList.add('new'); });
    var s = trOf(selKey); if (s) s.classList.add('sel');
    if (gEdit) { var gi = rowsEl.querySelector('input[data-gedit]'); if (gi && document.activeElement !== gi) { gi.focus(); gi.select(); } }
    // วัดความสูงแถวจริงครั้งแรก (ฟอนต์/โหมด host ต่างกัน) แล้ววาดใหม่ถ้าไม่ตรง
    var fix = false;
    if (!measured.p) { var tp = rowsEl.querySelector('tr[data-k]'); if (tp) { measured.p = true; var hp = tp.getBoundingClientRect().height; if (hp && Math.abs(hp - H_P) > 0.5) { H_P = hp; fix = true; } } }
    if (!measured.g) { var tg = rowsEl.querySelector('tr.grp:not(.ask)'); if (tg) { measured.g = true; var hg = tg.getBoundingClientRect().height; if (hg && Math.abs(hg - H_G) > 0.5) { H_G = hg; fix = true; } } }
    if (fix) { computeOffsets(); paintWindow(); }
  }
  function onScroll() {
    if (pwPop) closePwPop();   // popover ผูกกับแถว → เลื่อนตารางแล้วปิด
    if (scrollPending) return;
    scrollPending = true;
    requestAnimationFrame(function () {
      scrollPending = false;
      if (!items.length || rowEditing() || drag) { if (drag) paintIfNeeded(); return; }
      paintIfNeeded();
    });
  }
  function paintIfNeeded() {
    var st = tblEl.scrollTop, ch = tblEl.clientHeight;
    var a = idxAt(st - headH), b = idxAt(st - headH + ch);
    if (a < winA || (b >= winB && winB < items.length)) paintWindow();
  }
  function trOf(key) { return key == null ? null : rowsEl.querySelector('tr[data-k="' + CSS.escape(key) + '"]'); }
  function rowEditing() { var a = document.activeElement; return !!(a && a.classList && a.classList.contains('inl') && rowsEl.contains(a)); }

  function renderRows(force) {
    rowsPending = false;
    if (!ready) return;
    if (!force && rowEditing()) { rowsPending = true; return; } // อย่าทำลายช่องที่กำลังพิมพ์
    var t0 = performance.now();
    computeView();
    if (resetScroll) { resetScroll = false; tblEl.scrollTop = 0; }
    paintWindow();
    var emp = $('empty');
    emp.hidden = items.length > 0;
    if (!emp.hidden) emp.textContent = P.length ? 'ไม่เจอโปรไฟล์ที่ตรงกับคำค้น' : 'ยังไม่พบโปรไฟล์ Chrome / Edge ในเครื่องนี้';
    $('count').textContent = matchCount === P.length ? P.length + ' โปรไฟล์' : matchCount + ' / ' + P.length;
    $('clear').hidden = !(qEl.value.trim() || S.settings.browser !== 'all' || tagF || starOnly || pwOnly);
    updateGoto();
    hub.perf.lastRows = performance.now() - t0;
  }
  function scheduleRows() {
    if (rowsPending) return;
    rowsPending = true;
    requestAnimationFrame(function () { if (rowsPending) renderRows(); });
  }
  function renderChrome() {
    var nC = 0, nE = 0, nS = 0, nP = 0, nB = 0;
    P.forEach(function (p) { if (p.browser === 'edge') nE++; else nC++; if (p.star) nS++; if (p.pwN > 0) nP++; if (p.src) nB++; });
    $('n-all').textContent = P.length; $('n-chrome').textContent = nC; $('n-edge').textContent = nE; $('n-star').textContent = nS;
    // ปุ่ม 🤖 (เฉพาะโปรไฟล์บอท) โผล่เมื่อมีโปรไฟล์บอท หรือกำลังกรองอยู่
    $('n-bot').textContent = nB; $('segbot').hidden = !(nB || S.settings.browser === 'bot');
    // ปุ่มกรอง 🔑 โผล่เฉพาะเมื่อมีโปรไฟล์ที่เซฟรหัสไว้ (ไม่มี = ไม่รก) · กดอยู่แล้วยังโชว์ไว้ให้กดออกได้
    $('n-pw').textContent = nP; $('pwF').hidden = !(nP || pwOnly); $('pwF').classList.toggle('on', pwOnly);
    document.body.classList.toggle('nopw', PWS.unavailable);
    var b = S.settings.browser;
    Array.prototype.forEach.call($('seg').children, function (x) { x.classList.toggle('on', x.dataset.b === b); });
    Array.prototype.forEach.call($('viewseg').children, function (x) { x.classList.toggle('on', x.dataset.v === S.settings.view); });
    $('starF').classList.toggle('on', starOnly);
    $('newgroup').hidden = S.settings.view !== 'tree';
    document.querySelectorAll('th.s').forEach(function (th) {
      var k = th.dataset.k; th.querySelector('.ar').textContent = k === S.settings.sort ? (S.settings.sortDir > 0 ? '↑' : '↓') : '';
    });
    tagCombo.setLabel(); sortCombo.setLabel();
  }
  function renderAll() { renderChrome(); renderRows(); }
  function updateGoto() {
    var p = PK.get(selKey);
    $('goto').textContent = p ? 'Enter → ' + p.name.slice(0, 28) + (p.urls.length ? ' + ' + p.urls.map(host).join(', ') : '') : '';
  }
  function ensureVisible(key) { // เลื่อนให้แถว (โปรไฟล์ หรือ 'g:<id>') อยู่ในจอ แล้ววาดช่วงใหม่ถ้าจำเป็น
    var i = itemIdx.get(key); if (i == null) return;
    var top = offs[i], bot = offs[i + 1], st = tblEl.scrollTop, ch = tblEl.clientHeight - headH;
    if (top < st) tblEl.scrollTop = top;
    else if (bot > st + ch) tblEl.scrollTop = bot - ch;
    if (tblEl.scrollTop !== st) paintIfNeeded();
  }
  function setSel(key, scroll) {
    var o = trOf(selKey); if (o) o.classList.remove('sel');
    selKey = key;
    if (scroll) ensureVisible(key);
    var n = trOf(key); if (n) n.classList.add('sel');
    updateGoto();
  }
  function moveSel(d) {
    if (!view.length) return;
    var i = viewIdx.has(selKey) ? viewIdx.get(selKey) : -1;
    i = Math.max(0, Math.min(view.length - 1, i + d));
    setSel(view[i].key, true);
  }
  function flash(keys) {
    keys.forEach(function (k) { flashKeys.add(k); });
    setTimeout(function () { keys.forEach(function (k) { flashKeys.delete(k); var tr = trOf(k); if (tr) tr.classList.remove('new'); }); }, 2300);
  }
  function revealKey(key) { // กางกลุ่มแม่ทั้งสายให้เห็นแถวนี้
    var p = PK.get(key); if (!p || S.settings.view !== 'tree') return;
    if (!p.group) { setCollapsed('__none', false); return; }
    var g = G.get(p.group), guard = 0;
    while (g && guard++ < 99) { setCollapsed(g.id, false); g = g.parent ? G.get(g.parent) : null; }
  }

  /* ================= actions ================= */
  function openProfile(p, withUrls) {
    var urls = withUrls ? p.urls.filter(function (u) { return URL_RE.test(u); }).slice(0, 10) : [];
    var body = { browser: p.browser, dir: p.dir, urls: urls };
    if (p.src) body.src = p.src.id;
    // โปรไฟล์บอท: บอทที่เปิดด้วย --remote-debugging-port เกาะหน้าต่างที่คนเปิดไม่ได้ → เตือนให้ปิดก่อนบอทใช้
    toast((withUrls ? 'เปิด ' : 'เปิดเปล่า ') + p.name + (urls.length ? ' + ' + urls.map(host).join(', ') : '') + (p.src ? ' · ถ้าบอทจะใช้โปรไฟล์นี้ ให้ปิดหน้าต่างนี้ก่อน' : ''), false, p.src ? 6000 : 0);
    return hub.api('POST', '/api/open', body)
      .then(function (r) { afterOpened(); return r; },
        function (e) { toast('เปิดไม่สำเร็จ: ' + e.message, true); throw e; });
  }
  // เปิด browser สำเร็จ (โปรไฟล์ · หน้าเปลี่ยนชื่อ · สร้างโปรไฟล์) → host ทำตาม afterOpen เอง (ย่อ/ซ่อน/ค้าง)
  // Esc / ✕ = ย่อลงแถบงาน ถ้าเลือก afterOpen = minimize · ไม่งั้นซ่อนไปที่ถาด
  function hideCmd() { return S.settings && S.settings.afterOpen === 'minimize' ? 'minimize' : 'hide'; }
  function afterOpened() { if (hub.host) { flushData(); hub.hostPost({ cmd: 'opened' }); } }
  function setAfterOpen(v, fromUser) {
    if (!isAfterOpen(v)) return;
    // โหมด host: host เป็นคนเก็บลง settings.json เอง แล้วตอบ {event:'state', afterOpen} → หน้าเว็บแค่จำค่าไว้ (PUT ทั้งก้อนครั้งถัดไปจะได้ค่าล่าสุด)
    if (v !== S.settings.afterOpen) { S.settings.afterOpen = v; if (!hub.host) saveSettings(); }
    if (fromUser) { hub.hostPost({ cmd: 'afterOpen', value: v }); toast('หลังเปิดโปรไฟล์: ' + AFTER_OPEN.filter(function (x) { return x[0] === v; })[0][1]); }
    if (hub.host) $('hidebtn').title = (v === 'minimize' ? 'ย่อลงแถบงาน (Esc)' : 'ซ่อนไปที่ถาด (Esc)') + ' · เรียกกลับด้วย ' + (hostState.hotkey || 'Ctrl+Alt+Space') + ' หรือไอคอนที่ถาด';
    if (themeCombo && themeCombo.open) themeCombo.fill();
  }
  function toggleStar(p) {
    patchU(p, { star: !p.star });
    renderRows();
    toast(p.star ? '★ ติดดาว ' + p.name : 'เอาดาวออก ' + p.name);
  }

  var lastReload = 0, reloading = false, pendingNew = null;
  function reload(manual) {
    if (reloading || !ready) return;
    reloading = true; lastReload = Date.now();
    var btn = $('reload'), t0 = Date.now();
    if (manual) btn.classList.add('spin');
    // ?user=1 = ผู้ใช้กด 🔄/F5 → server ค้นบอทใหม่เบื้องหลัง (§21 · ไม่ถี่กว่านาทีละครั้ง) → ถามผลอีกครั้งเดียวหลัง 7 วิ
    if (manual) setTimeout(checkBotNotice, 7000);
    hub.api('GET', '/api/profiles' + (manual ? '?user=1' : '')).then(function (r) {
      if (r && r.botNotice) takeBotNotice(r.botNotice, false);
      var raw = normRaw(r && r.profiles), sig = JSON.stringify(raw);
      if (sig === rawSig) { if (!showBotToast() && manual) toast('รีโหลดแล้ว · ไม่มีโปรไฟล์ใหม่'); return; }
      var old = new Set(P.map(function (p) { return p.key; }));
      rawSig = sig; rebuildAll(raw); refreshModal();
      var fresh = P.filter(function (p) { return !old.has(p.key); }).map(function (p) { return p.key; });
      if (fresh.length) flash(fresh);
      var target = pendingNew && PK.has(pendingNew) ? pendingNew : (fresh.length === 1 ? fresh[0] : null);
      if (pendingNew && PK.has(pendingNew)) pendingNew = null;
      if (target) { revealKey(target); selKey = target; }
      renderAll();
      if (target) { ensureVisible(target); var nt = trOf(target); if (nt) nt.classList.add('sel'); }
      hub.emit('profiles');
      if (showBotToast()) { /* บอทใหม่จาก auto-add (§21) แทน "เจอโปรไฟล์ใหม่" */ }
      else if (fresh.length) toast('เจอโปรไฟล์ใหม่ ' + fresh.length + ' ตัว');
      else if (manual) toast('รีโหลดแล้ว');
    }).catch(function (e) { if (manual) toast('รีโหลดไม่สำเร็จ: ' + e.message, true); })
      .then(function () {
        reloading = false;
        schedulePw(2600);   // server ตรวจไฟล์รหัสผ่านใหม่หลังว่าง 2 วิ (เฉพาะโปรไฟล์ที่ไฟล์เปลี่ยน)
        setTimeout(function () { btn.classList.remove('spin'); }, Math.max(0, 350 - (Date.now() - t0)));
      });
  }

  /* ================= inline edit: อีเมล ================= */
  function editEmail(p, td) {
    closeFloating();
    if (td.querySelector('.inl')) return;
    td.classList.remove('ed-cell');
    var orig = p.emails.join(', ');
    td.innerHTML = '<input class="inl" placeholder="อีเมล, คั่นด้วยจุลภาค">';
    var inp = td.querySelector('input'); inp.value = orig; inp.focus(); inp.select();
    var done = false;
    function finish(save) {
      if (done) return; done = true;
      var v = inp.value.trim();
      if (save && v !== orig) {
        patchU(p, { emails: v.split(/[,\s;]+/).map(function (s) { return s.trim(); }).filter(Boolean) });
        toast('บันทึกอีเมลแล้ว');
      }
      renderRows(true);
    }
    inp.addEventListener('keydown', function (e) {
      e.stopPropagation();
      if (e.key === 'Enter') { e.preventDefault(); finish(true); }
      else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
    });
    inp.addEventListener('blur', function () { finish(true); });
  }

  /* ================= inline edit: ชื่อที่แสดง (alias) ================= */
  function editName(p, tr) {
    closeFloating();
    var nm = tr.querySelector('.nm'); if (!nm || nm.querySelector('.inl')) return;
    var key = p.key, wasDrag = tr.draggable;
    tr.draggable = false; // แถวลากได้ (ต้นไม้) → ลากเลือกข้อความในช่องไม่ได้
    nm.classList.add('editing');
    nm.innerHTML = '<input class="inl n" maxlength="80">';
    var inp = nm.firstChild; inp.value = p.name; inp.placeholder = p.bname; inp.focus(); inp.select();
    var done = false;
    function finish(save) {
      if (done) return; done = true;
      var cur = PK.get(key) || p; // รายชื่ออาจรีโหลดระหว่างพิมพ์
      var v = normAlias(inp.value);
      if (v === cur.bname) v = null; // ว่าง หรือ ตรงกับชื่อใน browser = ไม่มีชื่อเล่น
      if (save && v !== cur.alias) {
        patchU(cur, { alias: v });
        toast(v ? 'ตั้งชื่อ ' + v + ' แล้ว' : 'ใช้ชื่อใน ' + brName(cur) + ': ' + cur.bname);
      }
      tr.draggable = wasDrag;
      renderRows(true);
    }
    inp.addEventListener('keydown', function (e) {
      e.stopPropagation();
      if (e.key === 'Enter') { e.preventDefault(); finish(true); }
      else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
    });
    inp.addEventListener('blur', function () { finish(true); });
  }

  /* ================= tag popover ================= */
  var tagPop = null;
  function closeTagPop() { if (tagPop) { tagPop.remove(); tagPop = null; } }
  function closeFloating() { closeTagPop(); closeNP(); closePwPop(); }
  function openTagPop(p, td) {
    closeFloating(); closeCombos();
    var r = td.getBoundingClientRect();
    tagPop = document.createElement('div'); tagPop.className = 'tagpop';
    tagPop.innerHTML = '<input class="tp-in" placeholder="ค้น / เพิ่มแท็ก…"><div class="tp-list"></div>';
    document.body.appendChild(tagPop);
    var top = r.bottom + 2, left = r.left + 6;
    var h = Math.min(320, 60 + allTags().length * 36);
    if (top + h > window.innerHeight - 8) top = Math.max(8, r.top - h - 2);
    left = Math.min(left, window.innerWidth - 238);
    tagPop.style.left = left + 'px'; tagPop.style.top = top + 'px';
    var inp = tagPop.querySelector('input'), key = p.key;
    function cur() { return PK.get(key) || p; }
    function draw() {
      var f = inp.value.trim(), fl = f.toLowerCase(), pp = cur();
      var all = tagChoices(f), cl = canonName(f).toLowerCase();
      var exact = f && all.some(function (t) { var l = t.toLowerCase(); return l === fl || l === cl; });
      tagPop.querySelector('.tp-list').innerHTML = all.map(function (t) {
        return '<div class="opt' + (pp.tags.indexOf(t) >= 0 ? ' on' : '') + '" data-v="' + esc(t) + '">' + CHK + '<span class="dot" style="background:' + esc(tagColor(t)) + '"></span><span class="nm2">' + esc(t) + '</span></div>';
      }).join('') + (f && !exact ? '<div class="opt newt" data-new="' + esc(f) + '">＋ สร้างแท็ก "' + esc(f) + '"</div>' : '') +
        (!all.length && !f ? '<div class="opt-h">ยังไม่มีแท็ก · พิมพ์เพื่อสร้าง</div>' : '');
    }
    function toggle(t, isNew) {
      var pp = cur(), tags = pp.tags.slice(), i = tags.indexOf(t);
      if (isNew) registerTag(t);
      if (i >= 0) tags.splice(i, 1); else tags.push(t);
      patchU(pp, { tags: tags }); renderRows(true); draw();
    }
    draw(); inp.focus();
    inp.addEventListener('input', draw);
    inp.addEventListener('keydown', function (e) {
      e.stopPropagation();
      if (e.key === 'Escape') { closeTagPop(); return; }
      if (e.key === 'Enter' && inp.value.trim()) {
        var v = canonName(inp.value.trim()), hit = allTags().filter(function (t) { return t.toLowerCase() === v.toLowerCase(); })[0];
        var pp = cur();
        if (hit) { if (pp.tags.indexOf(hit) < 0) toggle(hit); } else toggle(v, true);
        inp.value = ''; draw();
      }
    });
    tagPop.addEventListener('mousedown', function (e) { if (e.target !== inp) e.preventDefault(); });
    tagPop.addEventListener('click', function (e) {
      e.stopPropagation();
      var o = e.target.closest('.opt'); if (!o || (!o.dataset.v && !o.dataset.new)) return;
      if (o.dataset.new) toggle(canonName(o.dataset.new), true);
      else if (!S.data.tags[o.dataset.v] && channelOf(o.dataset.v)) toggle(o.dataset.v, true); // ช่องทางที่ยังไม่มีในทะเบียน → สร้างพร้อมสีแบรนด์
      else toggle(o.dataset.v);
      inp.value = ''; draw(); inp.focus();
    });
  }
  document.addEventListener('mousedown', function (e) {
    if (!e.target.closest) return;
    if (tagPop && !e.target.closest('.tagpop') && !e.target.closest('td.tg')) closeTagPop();
    if (pwPop && !e.target.closest('.pwpop') && !e.target.closest('.pwn') && !e.target.closest('#pd-scrim') && !e.target.closest('#toast')) closePwPop();
    if (!$('np').hidden && !e.target.closest('#np') && !e.target.closest('#newprof')) closeNP();
  });

  /* ================= รหัสผ่านที่เซฟ (DESIGN §19) ================= */
  // ตัวเลขต่อโปรไฟล์: GET /api/passwords (server สแกนตอนว่าง · pending = ยังนับไม่เสร็จ → ถามซ้ำทุก 1.5 วิ)
  function schedulePw(ms) { clearTimeout(pwT); pwTries = 0; pwT = setTimeout(loadPw, ms); }
  function loadPw() {
    clearTimeout(pwT); pwT = 0;
    hub.api('GET', '/api/passwords').then(function (r) {
      applyPw(r);
      if (r && r.pending && ++pwTries < 80) pwT = setTimeout(loadPw, 1500);
    }, function () { if (++pwTries < 10) pwT = setTimeout(loadPw, 5000); });
  }
  function applyPw(r) {
    r = r || {};
    var items = r.items && typeof r.items === 'object' && !Array.isArray(r.items) ? r.items : {};
    var sig = JSON.stringify(items) + '|' + !!r.pending + '|' + !!r.unavailable;
    PWS.loaded = true; PWS.pending = !!r.pending; PWS.unavailable = !!r.unavailable; PWS.items = items;
    if (sig === PWS.sig) return;
    PWS.sig = sig;
    P.forEach(function (p) { setPw(p); p.html = null; });
    sortedCache = null;
    if (ready) { renderChrome(); renderRows(); }
  }
  // popover รายการ: เว็บ · ชื่อผู้ใช้ · ใช้ล่าสุด (ไม่มีรหัสผ่าน — server ไม่ได้อ่านมาเลย) · โหลดใหม่ทุกครั้งที่เปิด ไม่เก็บค้าง
  var pwPop = null;
  var PW_STORE = {
    account: { chrome: 'เก็บในบัญชี Google ของโปรไฟล์นี้', edge: 'เก็บในบัญชี Microsoft ของโปรไฟล์นี้' },
    both: { chrome: 'เก็บทั้งในเครื่องนี้และในบัญชี Google', edge: 'เก็บทั้งในเครื่องนี้และในบัญชี Microsoft' },
    sync: { chrome: 'ซิงก์ขึ้นบัญชี Google ของโปรไฟล์นี้', edge: 'ซิงก์ขึ้นบัญชี Microsoft ของโปรไฟล์นี้' }
  };
  function pwCloud(x) { return x.store === 'account' || x.store === 'both' || x.sync; }
  function closePwPop() { if (pwPop) { pwPop.el.remove(); pwPop = null; } }
  function placePwPop() {
    if (!pwPop) return;
    var el = pwPop.el, r = pwPop.rect, w = el.offsetWidth, h = el.offsetHeight;
    var top = r.bottom + 2;
    if (top + h > window.innerHeight - 8) top = Math.max(8, r.top - h - 2);
    var left = Math.max(8, Math.min(r.right - w, window.innerWidth - w - 8));
    el.style.left = left + 'px'; el.style.top = top + 'px';
  }
  function openPwPop(p, td) {
    if (pwPop && pwPop.key === p.key) { closePwPop(); return; }
    closeFloating(); closeCombos();
    var el = document.createElement('div'); el.className = 'pop pwpop';
    el.innerHTML = '<div class="pp-h"><span class="pp-t">🔑 รหัสที่เซฟ</span><span class="pp-n"></span><button class="ic x" data-ppx title="ปิด (Esc)">' + icon('x') + '</button></div>' +
      '<div class="pp-sub">' + esc(p.name) + ' · ' + brName(p) + '</div>' +
      '<input class="pp-q" placeholder="ค้นเว็บ / ชื่อผู้ใช้…" autocomplete="off" spellcheck="false" hidden>' +
      '<div class="pp-cols"><span>เว็บ</span><span>ชื่อผู้ใช้</span><span></span><span>ใช้ล่าสุด</span><span></span></div>' +
      '<div class="pp-list"><div class="pp-empty">กำลังโหลด…</div></div>' +
      '<div class="pp-foot"><span>ไม่แสดงรหัสผ่าน · เห็นแค่เว็บและชื่อผู้ใช้' + (p.src ? ' · โปรไฟล์บอท ดูได้อย่างเดียว' : '') + '</span><button class="pp-all" type="button" hidden title="ลบรหัสที่เซฟทั้งหมดของโปรไฟล์นี้ (มีหน้ายืนยัน)">ลบทั้งหมด</button></div>';
    document.body.appendChild(el);
    var me = pwPop = { el: el, key: p.key, p: p, browser: p.browser, rect: td.getBoundingClientRect(), items: null };
    placePwPop();
    var q = el.querySelector('.pp-q');
    q.addEventListener('input', drawPwList);
    q.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); closePwPop(); } });
    el.addEventListener('click', function (e) {
      if (e.target.closest('[data-ppx]')) return closePwPop();
      var b = e.target.closest('.pp-del');
      if (b && me.items) { var x = me.items[+b.dataset.i]; if (x) openPwDel(me, [x]); return; }
      if (e.target.closest('.pp-all') && me.items && me.items.length) openPwDel(me, null);
    });
    loadPwPop(me);
  }
  // โหลดรายการของ popover (ตอนเปิด + หลังลบ/เลิกทำ)
  function loadPwPop(me) {
    var p = me.p, el = me.el, q = el.querySelector('.pp-q');
    hub.api('GET', '/api/passwords?key=' + encodeURIComponent(p.key)).then(function (r) {
      if (pwPop !== me) return;
      var it = (r && Array.isArray(r.items)) ? r.items : [];
      me.items = it.map(function (x) {
        var s = String(x.site || ''), u = String(x.username || '');
        return { site: s, realm: String(x.realm || ''), username: u, lastUsed: +x.lastUsed || 0, timesUsed: +x.timesUsed || 0, store: x.store, sync: !!x.sync, hay: (s + ' ' + u).toLowerCase() };
      });
      // ตัวเลขสดจากไฟล์ → อัปเดตช่องในตารางด้วยถ้าเปลี่ยน
      var users = new Set(); me.items.forEach(function (x) { if (x.username) users.add(x.username.toLowerCase()); });
      var cur = PWS.items[p.key], fresh = { count: me.items.length, accounts: users.size };
      if (!cur || cur.count !== fresh.count || cur.accounts !== fresh.accounts) {
        PWS.items[p.key] = fresh; PWS.sig = '';
        var pp = PK.get(p.key); if (pp) { setPw(pp); pp.html = null; sortedCache = null; renderChrome(); renderRows(); }
      }
      el.querySelector('.pp-n').textContent = fresh.count + ' รายการ · ' + fresh.accounts + ' บัญชี';
      var wasHidden = q.hidden;
      q.hidden = me.items.length <= 8;
      el.querySelector('.pp-all').hidden = !!p.src || !me.items.length || !me.items.some(function (x) { return x.realm; });
      drawPwList();
      placePwPop();
      if (!q.hidden && wasHidden && !anyModal()) q.focus();
    }, function (e) {
      if (pwPop !== me) return;
      el.querySelector('.pp-list').innerHTML = '<div class="pp-empty">โหลดไม่สำเร็จ: ' + esc(e.message) + '</div>';
      placePwPop();
    });
  }
  function drawPwList() {
    if (!pwPop || !pwPop.items) return;
    var el = pwPop.el, f = el.querySelector('.pp-q').value.trim().toLowerCase(), last = null, bn = pwPop.browser;
    var list = f ? pwPop.items.filter(function (x) { return x.hay.indexOf(f) >= 0; }) : pwPop.items;
    el.querySelector('.pp-list').innerHTML = list.map(function (x) {
      var same = x.site === last; last = x.site;
      var st = PW_STORE[x.store] || (x.sync ? PW_STORE.sync : null);
      return '<div class="pp-row' + (same ? ' cont' : '') + '"><span class="pp-site" title="' + esc(x.site) + '">' + (same ? '' : esc(x.site)) + '</span>' +
        '<span class="pp-user" title="' + esc(x.username) + '">' + (x.username ? esc(x.username) : '<i>(ไม่มีชื่อผู้ใช้)</i>') + '</span>' +
        '<span class="pp-st"' + (st ? ' title="' + esc(st[bn]) + '">☁' : '>') + '</span>' +
        '<span class="pp-when"' + (x.timesUsed ? ' title="ใช้ ' + x.timesUsed + ' ครั้ง"' : '') + '>' + fmtWhen(x.lastUsed) + '</span>' +
        (x.realm && !pwPop.p.src ? '<button class="pp-del" type="button" data-i="' + pwPop.items.indexOf(x) + '" title="ลบรายการนี้">' + icon('trash') + '</button>' : '<span></span>') + '</div>';
    }).join('') || '<div class="pp-empty">' + (f ? 'ไม่เจอที่ตรงกับคำค้น' : 'ไม่มีรหัสที่เซฟ') + '</div>';
  }

  /* ================= ลบรหัสที่เซฟ (ข้อ 20) ================= */
  // กติกาเดียวกับลบโปรไฟล์: browser ต้องปิดสนิท (เช็คสดทุก 2 วิ เฉพาะตอน modal เปิด) · server สำรองไฟล์ไว้ในถังขยะ 7 วัน
  var pdel = null, pdPoll = 0;
  function brImport(bn) { return bn === 'edge' ? 'Edge' : 'Chrome'; }
  function openPwDel(me, items) {
    var p = me.p, all = !items, list = all ? me.items : items;
    if (p.src) return;   // โปรไฟล์บอท: ลบรหัสจาก WCR Hub ไม่ได้ (server ก็ปฏิเสธ)
    closeCombos();
    pdel = { me: me, p: p, items: items, n: list.length, running: null, busy: false };
    paintAv($('pd-av'), p);
    $('pd-name').textContent = all ? 'ลบรหัสที่เซฟทั้งหมด ' + list.length + ' รายการ?' : 'ลบรหัสที่เซฟ 1 รายการ?';
    $('pd-sub').textContent = p.name + ' · ' + brName(p);
    var it = $('pd-item');
    it.hidden = all;
    if (!all) it.innerHTML = '<b>' + esc(items[0].site) + '</b><span>' + (items[0].username ? esc(items[0].username) : '<i>(ไม่มีชื่อผู้ใช้)</i>') + '</span>';
    $('pd-lpt').innerHTML = '<b>ย้ายเข้า LastPass ก่อนลบ</b> (LastPass → Import → ' + brImport(p.browser) + ') — ลบแล้วรหัสหายจากเบราว์เซอร์นี้';
    var cloud = list.some(pwCloud);
    $('pd-cloud').hidden = !cloud;
    if (cloud) $('pd-cloudt').textContent = p.browser === 'edge'
      ? 'รหัสที่มี ☁ เก็บในบัญชี Microsoft ด้วย อาจกลับมาหลังซิงก์ และเครื่องอื่นที่ล็อกอินบัญชีนี้ยังมีอยู่ · ลบให้หายจากบัญชี: เปิดโปรไฟล์ → Ctrl+Shift+Del → ช่วงเวลา "ตลอดเวลา" → ติ๊ก รหัสผ่าน'
      : 'รหัสที่มี ☁ เก็บในบัญชี Google ด้วย อาจกลับมาหลังซิงก์ และเครื่องอื่นที่ล็อกอินบัญชีนี้ยังมีอยู่ · ลบให้หายจากบัญชี: เปิดโปรไฟล์ → Ctrl+Shift+Del → ขั้นสูง → ช่วงเวลา "ตลอดเวลา" → ติ๊ก รหัสผ่าน';
    $('pd-runt').textContent = RUN_NOTE[p.browser];
    $('pd-go').textContent = all ? 'ลบทั้งหมด' : 'ลบ';
    drawPwDel();
    $('pd-scrim').classList.add('open');
    pdCheck();
    clearInterval(pdPoll); pdPoll = setInterval(pdCheck, 2000);
    setTimeout(function () { $('pd-cancel').focus(); }, 30);
  }
  function drawPwDel() {
    if (!pdel) return;
    var run = pdel.running === true, bn = brName(pdel.p), st = $('pd-st');
    $('pd-run').hidden = !run;
    st.textContent = pdel.busy ? 'กำลังลบ…' : pdel.running === null ? 'กำลังตรวจว่า ' + bn + ' ปิดอยู่ไหม…' : run ? 'รอ ' + bn + ' ปิด…' : '';
    st.classList.toggle('live', run && !pdel.busy);
    $('pd-go').disabled = pdel.busy || pdel.running !== false;
  }
  function pdCheck() {
    if (!pdel || pdel.busy) return;
    var d = pdel;
    hub.api('GET', '/api/browser-running?browser=' + d.p.browser).then(function (r) {
      if (pdel !== d || d.busy) return;
      d.running = !!(r && r.running); drawPwDel();
    }, function () { if (pdel === d) { d.running = false; drawPwDel(); } });
  }
  function closePwDel() {
    clearInterval(pdPoll); pdPoll = 0; pdel = null; $('pd-scrim').classList.remove('open');
    if (pwPop) { var q = pwPop.el.querySelector('.pp-q'); if (q && !q.hidden) q.focus(); }
  }
  // ตัวเลขใหม่จาก server → ช่องในตาราง + popover (ถ้ายังเปิดโปรไฟล์เดิม) · แล้วให้รอบสแกนตามลายเซ็นไฟล์ยืนยันอีกที
  function pwChanged(key, r) {
    if (r && typeof r.count === 'number') {
      PWS.items[key] = { count: r.count, accounts: +r.accounts || 0 }; PWS.sig = '';
      var pp = PK.get(key); if (pp) { setPw(pp); pp.html = null; sortedCache = null; renderChrome(); renderRows(); }
    }
    if (pwPop && pwPop.key === key) loadPwPop(pwPop);
    schedulePw(2600);
  }
  function doPwDel() {
    if (!pdel || pdel.busy || $('pd-go').disabled) return;
    var d = pdel, p = d.p;
    d.busy = true; drawPwDel();
    var body = { browser: p.browser, dir: p.dir };
    if (d.items) body.items = d.items.map(function (x) { return { realm: x.realm, username: x.username }; }); else body.all = true;
    hub.api('POST', '/api/delete-passwords', body).then(function (r) {
      closePwDel();
      pwChanged(p.key, r);
      var n = (r && r.deleted) || 0, tid = r && r.trashId;
      if (!n) { toast('ไม่มีรายการให้ลบ (อาจถูกลบไปแล้ว)'); return; }
      trashN++;
      toast('ลบรหัสที่เซฟ ' + n + ' รายการแล้ว', false, 10000, tid ? { label: 'เลิกทำ', fn: function () { restorePw(tid, p.key); } } : null);
    }).catch(function (e) {
      if (pdel !== d) return;
      d.busy = false;
      // 409 "ปิด Chrome/Edge…" = browser เปิดอยู่ (hub.js ไม่ส่ง body ของ error มา → ดูจากข้อความ)
      if (e.status === 409 && ((e.data && e.data.running) || /^ปิด (Chrome|Edge)/.test(e.message))) { d.running = true; drawPwDel(); return; }
      drawPwDel(); toast('ลบไม่สำเร็จ: ' + e.message, true, 4000);
    });
  }
  function restorePw(tid, key, onFail) {
    return hub.api('POST', '/api/restore-passwords', { trashId: tid }).then(function (r) {
      trashN = Math.max(0, trashN - 1);
      pwChanged((r && r.key) || key, r);
      toast('กู้คืนรหัสที่เซฟ ' + ((r && r.restored) || 0) + ' รายการแล้ว');
      return r;
    }).catch(function (e) {
      if (onFail) return onFail(e);
      toast(e.status === 409 ? e.message + ' · แล้วกู้คืนจาก ⚙ → ถังขยะ' : 'กู้คืนไม่สำเร็จ: ' + e.message, true, 5000);
    });
  }

  /* ================= groups: actions ================= */
  function createGroup(parent) {
    qEl.value = ''; qWords = []; tagF = null; starOnly = false; pwOnly = false; // ให้เห็นกลุ่มใหม่แน่ๆ
    var id = newGid();
    S.data.groups.push({ id: id, name: 'กลุ่มใหม่', parent: parent || null, collapsed: false, color: PALETTE[S.data.groups.length % PALETTE.length] });
    reindexGroups();
    if (parent) setCollapsed(parent, false);
    if (S.settings.view !== 'tree') { S.settings.view = 'tree'; saveSettings(); }
    gEdit = id; gAsk = null; saveData();
    renderAll(); ensureVisible('g:' + id);
  }
  function commitGroupName(inp, cancel) {
    var g = G.get(gEdit); gEdit = null;
    if (g && !cancel) {
      var v = inp.value.trim().slice(0, 60);
      if (v && v !== g.name) { g.name = v; reindexGroups(); saveData(); }
    }
    refreshGroupCombos();
    renderRows(true);
  }
  function deleteGroup(id) {
    var g = G.get(id); if (!g) return;
    Object.keys(S.data.profiles).forEach(function (k) { var u = S.data.profiles[k]; if (u.group === id) u.group = null; });
    S.data.groups.forEach(function (c) { if (c.parent === id) c.parent = g.parent; });
    S.data.groups = S.data.groups.filter(function (x) { return x.id !== id; });
    gAsk = null; reindexGroups(); remergeAll(); saveData(); renderRows();
    toast('ลบกลุ่ม ' + g.name + ' แล้ว');
  }

  /* ================= drag & drop (มุมมองต้นไม้) ================= */
  var drag = null, dropTr = null, hoverG = null, hoverT = 0;
  function canDrop(gid) {
    if (!drag || !gid) return false;
    if (drag.kind === 'p') return true;
    if (gid === '__none') return true;
    return gid !== drag.id && !isDescendant(gid, drag.id);
  }
  function setDropHi(tr) {
    if (dropTr === tr) return;
    if (dropTr) dropTr.classList.remove('drop');
    dropTr = tr; if (tr) tr.classList.add('drop');
  }
  function endDrag() {
    drag = null; setDropHi(null); clearTimeout(hoverT); hoverG = null;
    var d = rowsEl.querySelector('tr.dragging'); if (d) d.classList.remove('dragging');
  }
  function doDrop(gid) {
    var target = gid === '__none' ? null : gid;
    if (drag.kind === 'p') {
      var p = PK.get(drag.id);
      if (p && p.group !== target) { patchU(p, { group: target }); selKey = p.key; toast('ย้าย ' + p.name + ' → ' + gName(gid)); }
    } else {
      var g = G.get(drag.id);
      if (g && g.parent !== target) { g.parent = target; reindexGroups(); saveData(); toast('ย้ายกลุ่ม ' + g.name + ' → ' + (target ? gName(target) : 'ชั้นบนสุด')); }
    }
  }
  function bindDnD() {
    rowsEl.addEventListener('dragstart', function (e) {
      var tr = e.target.closest && e.target.closest('tr');
      if (S.settings.view !== 'tree' || !tr) { e.preventDefault(); return; }
      if (tr.dataset.k) drag = { kind: 'p', id: tr.dataset.k };
      else if (tr.dataset.g && tr.dataset.g !== '__none' && gEdit !== tr.dataset.g) drag = { kind: 'g', id: tr.dataset.g };
      else { e.preventDefault(); return; }
      closeFloating(); closeCombos();
      e.dataTransfer.effectAllowed = 'move';
      try { e.dataTransfer.setData('text/plain', drag.id); } catch (x) {}
      tr.classList.add('dragging');
    });
    rowsEl.addEventListener('dragover', function (e) {
      if (!drag) return;
      var tr = e.target.closest && e.target.closest('tr.grp');
      if (!tr || !canDrop(tr.dataset.g)) { setDropHi(null); clearTimeout(hoverT); hoverG = null; e.dataTransfer.dropEffect = 'none'; return; }
      e.preventDefault(); e.dataTransfer.dropEffect = 'move';
      setDropHi(tr);
      var gid = tr.dataset.g;
      if (hoverG !== gid) {
        hoverG = gid; clearTimeout(hoverT);
        if (tr.classList.contains('col')) {
          hoverT = setTimeout(function () {
            if (!drag || hoverG !== gid) return;
            setCollapsed(gid, false); dropTr = null; renderRows(true);
            var nt = rowsEl.querySelector('tr.grp[data-g="' + CSS.escape(gid) + '"]'); setDropHi(nt);
          }, 600);
        }
      }
    });
    rowsEl.addEventListener('dragleave', function (e) {
      if (!drag) return;
      if (!e.relatedTarget || !rowsEl.contains(e.relatedTarget)) { setDropHi(null); clearTimeout(hoverT); hoverG = null; }
    });
    rowsEl.addEventListener('drop', function (e) {
      if (!drag) return;
      e.preventDefault();
      var tr = e.target.closest && e.target.closest('tr.grp');
      if (tr && canDrop(tr.dataset.g)) doDrop(tr.dataset.g);
      endDrag(); renderRows(true);
    });
    document.addEventListener('dragend', function () { if (drag) { endDrag(); renderRows(true); } });
    window.addEventListener('mousemove', function () { if (drag) endDrag(); });
  }

  /* ================= rows: click ================= */
  function bindRows() {
    rowsEl.addEventListener('mousedown', function (e) { if (e.target.closest('button')) e.preventDefault(); });
    rowsEl.addEventListener('click', function (e) {
      var tr = e.target.closest('tr'); if (!tr) return;
      if (tr.dataset.g) return groupClick(tr, e);
      var p = PK.get(tr.dataset.k); if (!p) return;
      if (selKey !== p.key) setSel(p.key);
      if (e.target.closest('.star')) return toggleStar(p);
      if (e.target.closest('.pwn')) return openPwPop(p, e.target.closest('td'));
      if (e.target.closest('.nmt')) return editName(p, tr);
      if (e.target.closest('td.em')) return editEmail(p, e.target.closest('td'));
      if (e.target.closest('td.tg')) return openTagPop(p, e.target.closest('td'));
      if (e.target.closest('.ed')) return openModal(p);
      if (e.target.closest('.go')) return openProfile(p, true);
    });
    rowsEl.addEventListener('dblclick', function (e) {
      var tr = e.target.closest('tr'); if (!tr || e.target.closest('button,input,td.ed-cell')) return;
      if (tr.dataset.k) { var p = PK.get(tr.dataset.k); if (p) openProfile(p, true); }
      else if (tr.dataset.g && tr.dataset.g !== '__none' && e.target.closest('.gname')) { gEdit = tr.dataset.g; renderRows(true); }
    });
    rowsEl.addEventListener('keydown', function (e) {
      if (!e.target.matches('input[data-gedit]')) return;
      e.stopPropagation();
      if (e.key === 'Enter') { e.preventDefault(); commitGroupName(e.target); }
      else if (e.key === 'Escape') { e.preventDefault(); commitGroupName(e.target, true); }
    });
    rowsEl.addEventListener('focusout', function (e) { if (e.target.matches('input[data-gedit]') && gEdit) commitGroupName(e.target); });
  }
  function groupClick(tr, e) {
    var gid = tr.dataset.g;
    if (e.target.closest('input')) return;
    if (e.target.closest('[data-gno]')) { gAsk = null; return renderRows(); }
    if (e.target.closest('[data-gyes]')) return deleteGroup(gid);
    if (tr.classList.contains('ask')) return;
    var a = e.target.closest('[data-ga]');
    if (a) {
      if (a.dataset.ga === 'ren') { gEdit = gid; gAsk = null; return renderRows(true); }
      if (a.dataset.ga === 'sub') return createGroup(gid);
      if (a.dataset.ga === 'del') { gAsk = gid; gEdit = null; return renderRows(); }
      return;
    }
    setCollapsed(gid, !isCollapsed(gid));
    renderRows();
  }

  /* ================= keyboard ================= */
  function anyModal() { return document.querySelector('.scrim.open'); }
  function onKey(e) {
    var k = e.key, ctrl = e.ctrlKey || e.metaKey;
    // F5 / Ctrl+R = รีโหลดรายชื่อ (ห้ามรีโหลดทั้งหน้า → server จะได้ bye)
    if (k === 'F5' || (ctrl && (k === 'r' || k === 'R'))) { e.preventDefault(); if (!anyModal()) reload(true); return; }
    if (e.target.closest && e.target.closest('.inl,.tagpop,.pwpop')) return;
    if (tagPop && k === 'Escape') { closeTagPop(); return; }
    if (pwPop && k === 'Escape' && !anyModal()) { closePwPop(); return; }
    if (!$('np').hidden && k === 'Escape') { closeNP(); return; }
    if (k === 'Escape' && combos.some(function (c) { return c.open; })) { closeCombos(); return; }
    var m = anyModal();
    if (m) {
      if (k === 'Escape') {
        if (m.id === 'te-scrim') closeThemeEditor(false); else if (m.id === 'tm-scrim') closeTagManager();
        else if (m.id === 'dl-scrim') closeDelete(); else if (m.id === 'tr-scrim') closeTrash(); else if (m.id === 'xd-scrim') { if (!xdEscInline()) closeXd(); } else if (m.id === 'pd-scrim') closePwDel(); else closeModal();
      }
      return;
    }
    if (k === 'Escape' && hub.host && curTab !== 'hub') { hub.hostPost({ cmd: hideCmd() }); return; }
    if (curTab !== 'hub' || !ready) return;
    if (ctrl && (k === 'k' || k === 'K' || k === 'f' || k === 'F')) { e.preventDefault(); qEl.focus(); qEl.select(); return; }
    var t = e.target, inText = t !== qEl && t.matches && t.matches('input,textarea,select,[contenteditable]');
    if (inText) return;
    var p = PK.get(selKey);
    if (k === 'ArrowDown') { e.preventDefault(); moveSel(1); }
    else if (k === 'ArrowUp') { e.preventDefault(); moveSel(-1); }
    else if (k === 'PageDown') { e.preventDefault(); moveSel(10); }
    else if (k === 'PageUp') { e.preventDefault(); moveSel(-10); }
    else if (k === 'Enter') { if (t.tagName === 'BUTTON') return; if (p) { e.preventDefault(); openProfile(p, !e.shiftKey); } }
    else if (k === 'F2') { e.preventDefault(); if (p) openModal(p); }
    else if (ctrl && (k === 'd' || k === 'D')) { e.preventDefault(); if (p) toggleStar(p); }
    else if (k === 'Escape') { if (qEl.value) { qEl.value = ''; onQuery(); } else if (hub.host) { flushData(); hub.hostPost({ cmd: hideCmd() }); } }
    else if ((k === 'ArrowLeft' || k === 'ArrowRight') && S.settings.view === 'tree' && !(t === qEl && qEl.value)) {
      e.preventDefault(); treeKey(k === 'ArrowLeft');
    }
  }
  function treeKey(left) {
    var p = PK.get(selKey);
    if (left) {
      if (!p) return;
      var gid = p.group || '__none';
      if (isCollapsed(gid)) return;
      var oldView = view, idx = viewIdx.get(p.key);
      setCollapsed(gid, true); kbStack.push({ gid: gid, key: p.key });
      renderRows();
      var pick = null;
      for (var i = idx + 1; i < oldView.length && !pick; i++) if (viewIdx.has(oldView[i].key)) pick = oldView[i].key;
      for (var j = idx - 1; j >= 0 && !pick; j--) if (viewIdx.has(oldView[j].key)) pick = oldView[j].key;
      if (pick) setSel(pick, true);
      toast('พับกลุ่ม ' + gName(gid) + ' · กด → เพื่อกาง');
    } else {
      while (kbStack.length) {
        var s = kbStack.pop();
        if ((s.gid === '__none' || G.has(s.gid)) && isCollapsed(s.gid)) { setCollapsed(s.gid, false); renderRows(); if (PK.has(s.key)) setSel(s.key, true); return; }
      }
      if (p) { // กางกลุ่มย่อยที่พับอยู่ของกลุ่มปัจจุบัน
        var any = false;
        (KIDS.get(p.group || '') || []).forEach(function (g) { if (isCollapsed(g.id)) { setCollapsed(g.id, false); any = true; } });
        if (any) renderRows();
      }
    }
  }
  function onQuery() {
    qWords = qEl.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
    selKey = null; resetScroll = true;
    scheduleRows();
  }

  /* ================= modal: แก้โปรไฟล์ ================= */
  var editing = null, draft = null;
  function pills(box, arr, isTag) {
    box.querySelectorAll('.pill').forEach(function (x) { x.remove(); });
    var inp = box.querySelector('input');
    arr.forEach(function (v, i) {
      var s = document.createElement('span'); s.className = 'pill' + (isTag ? ' tag' : '');
      if (isTag) s.style.setProperty('--c', tagColor(v));
      s.textContent = v;
      var b = document.createElement('button'); b.className = 'rm'; b.title = 'ลบ'; b.textContent = '×';
      b.onclick = function () { arr.splice(i, 1); if (!isTag) draft.custom = true; drawModal(); };
      s.appendChild(b); box.insertBefore(s, inp);
    });
  }
  function syncUrls() { document.querySelectorAll('#m-urls input').forEach(function (x) { draft.urls[+x.dataset.i] = x.value; }); }
  function drawModal() {
    pills($('m-mails'), draft.emails, false); pills($('m-tags'), draft.tags, true);
    var auto = editing.autoEmails;
    $('m-mhint').innerHTML = draft.custom
      ? 'ตั้งเอง · <a data-auto>ใช้อีเมลอัตโนมัติ</a>' + (auto.length ? ' (' + esc(auto.join(', ')) + ')' : '')
      : 'ดึงจากบัญชีที่ล็อกอินในโปรไฟล์นี้ให้อัตโนมัติ · เพิ่ม/ลบเองได้';
    drawSugg();
    $('m-urls').innerHTML = draft.urls.map(function (u, i) {
      return '<div class="url"><span class="fav"></span><input value="' + esc(u) + '" data-i="' + i + '" placeholder="https://…"><button class="rm" data-i="' + i + '" title="ลบ">×</button></div>';
    }).join('') || '<div class="sub">ยังไม่มีลิงก์ · กด Enter จะเปิดโปรไฟล์เปล่า</div>';
    mgCombo.setLabel();
  }
  // แนะนำแท็ก: ช่องว่าง = เฉพาะแท็กที่มีอยู่ · พิมพ์ = กรอง + ช่องทางที่รู้จักที่ตรงคำค้น (รวมชื่อไทย)
  function drawSugg() {
    var v = $('m-tags').querySelector('input').value.trim();
    var sug = tagChoices(v).filter(function (t) { return draft.tags.indexOf(t) < 0; });
    $('m-sugg').innerHTML = sug.length ? '<span class="sub" style="align-self:center">แนะนำ:</span>' + sug.map(function (t) { return '<span class="tag" data-t="' + esc(t) + '" style="--c:' + esc(tagColor(t)) + '">+ ' + esc(t) + '</span>'; }).join('') : '';
  }
  function openModal(p) {
    closeFloating(); closeCombos();
    editing = p;
    draft = { emails: p.emails.slice(), custom: p.customEmails, tags: p.tags.slice(), urls: p.urls.slice(), group: p.group };
    paintAv($('m-av'), p);
    $('m-name').textContent = p.name; $('m-name').title = p.name;
    $('m-alias').value = p.alias || ''; $('m-alias').placeholder = p.bname;
    $('m-ren').textContent = 'เปลี่ยนชื่อใน ' + brName(p) + ' ↗';
    $('m-ren').title = 'เปิดโปรไฟล์นี้ใน ' + brName(p) + ' เพื่อเปลี่ยนชื่อจริง';
    $('m-ahint').hidden = true;
    // โปรไฟล์บอท (§21): ไม่มีปุ่มลบโปรไฟล์ / ลิงก์เปลี่ยนชื่อใน browser (บอทพึ่งโปรไฟล์นี้อยู่)
    $('m-ren').hidden = !!p.src; $('m-del').hidden = !!p.src;
    modalSub(p);
    $('m-dir').textContent = 'โฟลเดอร์: ' + p.dir + (p.src ? ' · 🤖 ' + p.src.label : ''); $('m-last').textContent = 'ใช้ล่าสุด: ' + p.whenTxt;
    $('m-mails').querySelector('input').value = ''; $('m-tags').querySelector('input').value = '';
    drawModal(); $('scrim').classList.add('open');
    setTimeout(function () { var a = $('m-alias'); a.focus(); a.select(); }, 30);
  }
  function modalSub(p) {
    $('m-sub').textContent = (p.browser === 'edge' ? 'Microsoft Edge' : 'Google Chrome') + (p.src ? ' · 🤖 ' + p.src.label : '') + (p.gaiaName ? ' · ' + p.gaiaName : '') +
      (p.alias ? ' · ชื่อใน ' + brName(p) + ': ' + p.bname : '');
  }
  // หลังรีโหลดรายชื่อ (เช่น กลับจากเปลี่ยนชื่อใน Chrome) → modal ที่เปิดค้างใช้ชื่อใหม่ของ browser
  function refreshModal() {
    if (!editing || !$('scrim').classList.contains('open')) return;
    var p = PK.get(editing.key); if (!p) return;
    editing = p; $('m-alias').placeholder = p.bname; modalSub(p);
    if (!$('m-alias').value.trim()) { $('m-name').textContent = p.bname; $('m-name').title = p.bname; }
  }
  // ปุ่ม "เปลี่ยนชื่อใน Chrome/Edge ↗" — server เปิดโปรไฟล์ (browser ไม่รับ chrome:// จาก command line → direct:false)
  var RENAME_HOW = {
    chrome: 'หรือคลิกรูปโปรไฟล์มุมขวาบน → ✎',
    edge: 'หรือคลิกรูปโปรไฟล์มุมซ้ายบน → จัดการการตั้งค่าโปรไฟล์'
  };
  function openBrowserRename(p) {
    var a = $('m-ren'); if (a.classList.contains('busy') || p.src) return;
    a.classList.add('busy');
    hub.api('POST', '/api/open-settings', { browser: p.browser, dir: p.dir }).then(function (r) {
      var page = r && typeof r.page === 'string' ? r.page : '', bn = brName(p), direct = !!(r && r.direct);
      if (!direct && page) copyText(page);
      // ขั้นตอนอยู่ใต้ช่องชื่อ (ค้างไว้จนปิด modal) · toast แค่สั้นๆ ไม่บังปุ่มบันทึก
      var h = $('m-ahint');
      h.textContent = direct ? 'เปลี่ยนชื่อใน ' + bn + ' เสร็จแล้วกลับมาที่นี่ ชื่อจะอัปเดตเอง'
        : 'ในหน้าต่าง ' + bn + ' ที่เพิ่งเปิด กด Ctrl+L → Ctrl+V → Enter (คัดลอกลิงก์ให้แล้ว) · ' + RENAME_HOW[p.browser];
      h.hidden = false;
      toast('เปิด ' + bn + ' แล้ว' + (direct ? '' : ' · คัดลอกลิงก์หน้าเปลี่ยนชื่อให้แล้ว'));
      // โหมด host: หลบให้เห็นหน้าต่าง browser ตาม afterOpen (modal ค้างไว้ · กลับมาแล้วรีโหลดชื่อเอง)
      afterOpened();
    }, function (e) { toast('เปิด ' + brName(p) + ' ไม่สำเร็จ: ' + e.message, true); })
      .then(function () { a.classList.remove('busy'); });
  }
  function closeModal() { $('scrim').classList.remove('open'); mgCombo.hide(); editing = null; }
  function normUrl(u) { u = u.trim(); if (!u) return ''; if (!/^[a-z]+:\/\//i.test(u)) u = 'https://' + u; return u; }
  function saveModal() {
    syncUrls();
    var mi = $('m-mails').querySelector('input'), ti = $('m-tags').querySelector('input');
    if (mi.value.trim()) { draft.emails.push(mi.value.trim()); draft.custom = true; }
    if (ti.value.trim()) draft.tags.push(canonName(ti.value.trim()));
    var urls = draft.urls.map(normUrl).filter(Boolean);
    var bad = urls.filter(function (u) { return !URL_RE.test(u); });
    if (bad.length) { toast('ลิงก์ไม่ถูกต้อง: ' + bad[0], true); return; }
    var tags = uniq(draft.tags); tags.forEach(registerTag);
    var p = editing;
    var alias = normAlias($('m-alias').value); if (alias === p.bname) alias = null;
    patchU(p, { emails: draft.custom ? uniq(draft.emails) : null, tags: tags, urls: urls, group: draft.group || null, alias: alias });
    closeModal(); renderAll(); toast('บันทึกแล้ว');
  }
  function bindModal() {
    // ช่อง "ชื่อที่แสดง" บนสุดของ modal (สร้างจาก JS · index.html ไม่ต้องแก้)
    var f = document.createElement('div'); f.className = 'fld';
    f.innerHTML = '<div class="lrow"><label for="m-alias">ชื่อที่แสดง</label><a class="m-ren" id="m-ren" tabindex="0" role="button"></a></div>' +
      '<input class="fin" id="m-alias" maxlength="80" autocomplete="off"><div class="hint" id="m-ahint" hidden></div>';
    var body = document.querySelector('#scrim .m-body'); body.insertBefore(f, body.firstChild);
    $('m-alias').addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); saveModal(); } });
    $('m-alias').addEventListener('input', function (e) { var v = e.target.value.trim() || (editing && editing.bname) || ''; $('m-name').textContent = v; $('m-name').title = v; });
    $('m-ren').addEventListener('mousedown', function (e) { e.preventDefault(); }); // โฟกัสค้างที่ช่องชื่อ → Enter ยังเป็น "บันทึก"
    $('m-ren').addEventListener('click', function () { if (editing) openBrowserRename(editing); });
    $('m-ren').addEventListener('keydown', function (e) { if ((e.key === 'Enter' || e.key === ' ') && editing) { e.preventDefault(); e.stopPropagation(); openBrowserRename(editing); } });
    $('m-x').onclick = closeModal; $('m-cancel').onclick = closeModal; $('m-save').onclick = saveModal;
    $('scrim').addEventListener('mousedown', function (e) { if (e.target === $('scrim')) closeModal(); });
    $('m-mails').querySelector('input').addEventListener('keydown', function (e) {
      var v = e.target.value.trim();
      if ((e.key === 'Enter' || e.key === ',') && v) { e.preventDefault(); e.stopPropagation(); draft.emails.push(v); draft.custom = true; e.target.value = ''; drawModal(); }
      else if (e.key === 'Backspace' && !e.target.value && draft.emails.length) { draft.emails.pop(); draft.custom = true; drawModal(); }
      else if (e.key === 'Enter' && e.ctrlKey) saveModal();
    });
    $('m-tags').querySelector('input').addEventListener('input', drawSugg);
    $('m-tags').querySelector('input').addEventListener('keydown', function (e) {
      var v = e.target.value.trim();
      if (e.key === 'Enter' && v) {
        e.preventDefault(); e.stopPropagation();
        var cv = canonName(v), hit = allTags().filter(function (t) { return t.toLowerCase() === cv.toLowerCase(); })[0] || cv;
        if (draft.tags.indexOf(hit) < 0) draft.tags.push(hit);
        e.target.value = ''; drawModal();
      } else if (e.key === 'Backspace' && !e.target.value && draft.tags.length) { draft.tags.pop(); drawModal(); }
    });
    $('m-mhint').addEventListener('click', function (e) { if (e.target.closest('[data-auto]')) { draft.custom = false; draft.emails = editing.autoEmails.slice(); drawModal(); } });
    $('m-sugg').addEventListener('click', function (e) { var t = e.target.closest('.tag'); if (t) { draft.tags.push(t.dataset.t); drawModal(); } });
    $('m-urls').addEventListener('click', function (e) { var b = e.target.closest('.rm'); if (b) { syncUrls(); draft.urls.splice(+b.dataset.i, 1); drawModal(); } });
    $('m-urls').addEventListener('keydown', function (e) { if (e.key === 'Enter' && e.target.matches('input')) { e.preventDefault(); saveModal(); } });
    $('m-addurl').onclick = function () {
      syncUrls(); draft.urls.push(''); drawModal();
      var ins = document.querySelectorAll('#m-urls input'); ins[ins.length - 1].focus();
    };
  }

  /* ================= จัดการแท็ก ================= */
  var tmConfirm = null;
  function tmMsg(html) { var m = $('tm-msg'); if (!html) { m.hidden = true; m.innerHTML = ''; return; } m.innerHTML = html; m.hidden = false; }
  function tagCount(t) { var n = 0; P.forEach(function (p) { if (p.tags.indexOf(t) >= 0) n++; }); return n; }
  function drawTagManager() {
    var tags = allTags();
    $('tm-list').innerHTML = tags.map(function (t) {
      var n = tagCount(t), c = tagColor(t), raw = tagRaw(t), ch = channelOf(t);
      var brand = ch && ch.color.toLowerCase() !== raw.toLowerCase()
        ? '<button class="ic pal" data-brand="' + esc(t) + '" title="ใช้สีของ ' + esc(ch.name) + '">' + icon('palette') + '</button>' : '';
      if (tmConfirm === t) return '<div class="tm-row confirm"><span class="dot" style="background:' + esc(c) + '"></span><span class="ask">ลบ <b>' + esc(t) + '</b>' + (n ? ' ออกจาก ' + n + ' โปรไฟล์' : '') + '?</span><button class="btn sm" data-no>ยกเลิก</button><button class="btn danger sm" data-yes="' + esc(t) + '">ลบ</button></div>';
      return '<div class="tm-row"><label class="tm-dot" style="background:' + esc(c) + '" title="เปลี่ยนสี"><input type="color" value="' + esc(raw) + '" data-t="' + esc(t) + '"></label>' +
        '<input class="tm-name" value="' + esc(t) + '" data-t="' + esc(t) + '"><span class="cnt">' + n + ' โปรไฟล์</span>' + brand +
        '<button class="ic del" data-del="' + esc(t) + '" title="ลบแท็ก">' + icon('trash') + '</button></div>';
    }).join('') || '<div class="tm-empty">ยังไม่มีแท็ก</div>';
  }
  // สีเริ่มต้นของช่อง "แท็กใหม่": ชื่อตรงช่องทางที่รู้จัก → สีแบรนด์ · ไม่ตรง → วนสีจาก PALETTE
  var tmTouched = false;   // ผู้ใช้เลือกสีในช่องแท็กใหม่เองแล้ว → ไม่ทับด้วยสีช่องทาง
  function newTagColor(name) {
    var ch = name && channelOf(name), c = ch ? ch.color : PALETTE[Object.keys(S.data.tags).length % PALETTE.length];
    $('tm-newc').value = c; $('tm-newdot').style.background = shade(c);
  }
  function openTagManager() {
    closeFloating(); tmConfirm = null; tmMsg(''); $('tm-new').value = '';
    tmTouched = false; newTagColor('');
    drawTagManager(); $('tm-scrim').classList.add('open');
    setTimeout(function () { $('tm-new').focus(); }, 30);
  }
  function closeTagManager() { $('tm-scrim').classList.remove('open'); invalidateRows(); renderAll(); }
  function renameTag(oldT, newT) {
    Object.keys(S.data.profiles).forEach(function (k) {
      var u = S.data.profiles[k];
      if (u.tags.indexOf(oldT) >= 0) u.tags = uniq(u.tags.map(function (x) { return x === oldT ? newT : x; }));
    });
    var reg = S.data.tags;
    if (!reg[newT]) reg[newT] = { color: tagRaw(oldT) };
    delete reg[oldT];
    if (tagF === oldT) tagF = newT;
    remergeAll(); saveData();
  }
  function tryRename(inp) {
    var oldT = inp.dataset.t, newT = inp.value.trim();
    if (!newT) { inp.value = oldT; return; }
    if (newT === oldT) return;
    var hit = allTags().filter(function (t) { return t !== oldT && t.toLowerCase() === newT.toLowerCase(); })[0];
    if (hit) {
      tmMsg('<span>มีแท็ก <b>' + esc(hit) + '</b> อยู่แล้ว · รวม <b>' + esc(oldT) + '</b> เข้าไปเป็นแท็กเดียวไหม?</span><button class="btn sm" id="tm-mno">ยกเลิก</button><button class="btn primary sm" id="tm-myes">รวม</button>');
      $('tm-mno').onclick = function () { tmMsg(''); inp.value = oldT; };
      $('tm-myes').onclick = function () { renameTag(oldT, hit); tmMsg(''); drawTagManager(); toast('รวม ' + oldT + ' → ' + hit + ' แล้ว'); };
      return;
    }
    renameTag(oldT, newT); drawTagManager(); toast('เปลี่ยนชื่อ ' + oldT + ' → ' + newT);
  }
  function addTag() {
    var v = canonName($('tm-new').value.trim()); if (!v) return;
    if (!tmTouched && channelOf(v)) newTagColor(v);
    if (allTags().some(function (t) { return t.toLowerCase() === v.toLowerCase(); })) { tmMsg('<span>มีแท็ก <b>' + esc(v) + '</b> อยู่แล้ว</span>'); setTimeout(function () { tmMsg(''); }, 1800); return; }
    S.data.tags[v] = { color: $('tm-newc').value }; saveData();
    $('tm-new').value = '';
    tmTouched = false; newTagColor('');
    drawTagManager(); toast('เพิ่มแท็ก ' + v);
  }
  function bindTagManager() {
    var list = $('tm-list');
    list.addEventListener('keydown', function (e) {
      if (!e.target.matches('.tm-name')) return;
      e.stopPropagation();
      var el = e.target;
      if (e.key === 'Enter') { el.dataset.done = '1'; tryRename(el); el.blur(); }
      if (e.key === 'Escape') { el.dataset.done = '1'; el.value = el.dataset.t; el.blur(); }
    });
    list.addEventListener('focusout', function (e) {
      if (!e.target.matches('.tm-name')) return;
      if (e.target.dataset.done) { delete e.target.dataset.done; return; }
      tryRename(e.target);
    });
    list.addEventListener('input', function (e) {
      if (e.target.type !== 'color') return;
      var t = e.target.dataset.t;
      S.data.tags[t] = { color: e.target.value };
      e.target.parentElement.style.background = shade(e.target.value);
      saveData();
    });
    list.addEventListener('click', function (e) {
      var br = e.target.closest('[data-brand]');
      if (br) { var bt = br.dataset.brand, bc = channelOf(bt); if (bc) { S.data.tags[bt] = { color: bc.color }; saveData(); invalidateRows(); drawTagManager(); toast('ใช้สีของ ' + bc.name + ' แล้ว'); } return; }
      var d = e.target.closest('[data-del]'); if (d) { tmConfirm = d.dataset.del; drawTagManager(); return; }
      if (e.target.closest('[data-no]')) { tmConfirm = null; drawTagManager(); return; }
      var y = e.target.closest('[data-yes]');
      if (y) {
        var t = y.dataset.yes;
        Object.keys(S.data.profiles).forEach(function (k) { var u = S.data.profiles[k]; u.tags = u.tags.filter(function (x) { return x !== t; }); });
        delete S.data.tags[t]; if (tagF === t) tagF = null;
        tmConfirm = null; remergeAll(); saveData(); drawTagManager(); toast('ลบแท็ก ' + t + ' แล้ว');
      }
    });
    $('tm-newc').addEventListener('input', function (e) { tmTouched = true; $('tm-newdot').style.background = shade(e.target.value); });
    $('tm-new').addEventListener('input', function (e) { if (!tmTouched) newTagColor(e.target.value.trim()); });
    $('tm-addbtn').onclick = addTag;
    $('tm-new').addEventListener('keydown', function (e) { e.stopPropagation(); if (e.key === 'Enter') addTag(); if (e.key === 'Escape') closeTagManager(); });
    $('tm-x').onclick = closeTagManager; $('tm-done').onclick = closeTagManager;
    $('tm-scrim').addEventListener('mousedown', function (e) { if (e.target === $('tm-scrim')) closeTagManager(); });
  }

  /* ================= สร้างธีม ================= */
  var EDITABLE = [['accent', 'สีหลัก (ปุ่ม/ไฮไลต์)'], ['win', 'พื้นหน้าต่าง'], ['ink', 'ตัวหนังสือ'], ['sel', 'แถวที่เลือก'], ['hover', 'แถวตอนชี้เมาส์'], ['surface', 'แถบหัว/ท้าย'], ['line2', 'เส้นขอบ'], ['star', 'สีดาว']];
  var tDraft = null, tBefore = null;
  function themeJson() { return JSON.stringify({ id: tDraft.id || 'my-…', name: tDraft.name, radius: tDraft.radius, tagStrength: tDraft.tagStrength, decoration: tDraft.decoration || null, colors: tDraft.colors }, null, 2); }
  function drawThemeEditor() {
    $('te-grid').innerHTML = EDITABLE.map(function (x) {
      var v = tDraft.colors[x[0]] || DEF_COLORS[x[0]];
      return '<div class="te-row"><input type="color" data-k="' + x[0] + '" value="' + esc(v) + '"><span class="k">' + esc(x[1]) + '</span><code>' + esc(v) + '</code></div>';
    }).join('');
    $('te-radius').value = tDraft.radius; $('te-rv').textContent = tDraft.radius + 'px'; $('te-json').textContent = themeJson();
  }
  function openThemeEditor() {
    closeFloating();
    tBefore = themeById(S.settings.theme) || S.themes[0];
    var c = {}; COLOR_KEYS.forEach(function (k) { c[k] = (tBefore.colors && tBefore.colors[k]) || DEF_COLORS[k]; });
    tDraft = { id: '', name: 'ธีมของฉัน', radius: isFinite(+tBefore.radius) ? +tBefore.radius : 10, tagStrength: tBefore.tagStrength == null ? 100 : tBefore.tagStrength, decoration: tBefore.decoration || null, colors: c };
    $('te-name').value = tDraft.name; drawThemeEditor(); $('te-scrim').classList.add('open');
    setTimeout(function () { $('te-name').focus(); $('te-name').select(); }, 30);
  }
  function closeThemeEditor(saved) { $('te-scrim').classList.remove('open'); if (!saved && tBefore) applyTheme(tBefore); }
  function saveTheme() {
    var id = 'my-' + Date.now().toString(36);
    var t = { id: id, name: (tDraft.name || 'ธีมของฉัน').trim() || 'ธีมของฉัน', radius: tDraft.radius, tagStrength: tDraft.tagStrength, decoration: tDraft.decoration || null, colors: tDraft.colors };
    var b = $('te-save'); b.disabled = true;
    hub.api('PUT', '/api/themes/' + id, t).then(function () {
      t.builtin = false; S.themes.push(t);
      closeThemeEditor(true); setTheme(id); toast('บันทึกธีม "' + t.name + '" แล้ว');
    }).catch(function (e) { toast('บันทึกธีมไม่สำเร็จ: ' + e.message, true); }).then(function () { b.disabled = false; });
  }
  function deleteTheme(id) {
    var t = themeById(id); if (!t || t.builtin) return;
    hub.api('DELETE', '/api/themes/' + id).then(function () {
      S.themes = S.themes.filter(function (x) { return x.id !== id; });
      themeAsk = null;
      if (S.settings.theme === id) setTheme('light');
      if (themeCombo.open) themeCombo.fill();
      toast('ลบธีม ' + t.name + ' แล้ว');
    }).catch(function (e) { toast('ลบธีมไม่สำเร็จ: ' + e.message, true); });
  }
  function bindThemeEditor() {
    $('te-grid').addEventListener('input', function (e) {
      var k = e.target.dataset.k; if (!k) return;
      tDraft.colors[k] = e.target.value;
      if (k === 'accent') tDraft.colors['accent-ink'] = lum(e.target.value) > 0.6 ? '#111111' : '#ffffff';
      e.target.parentElement.querySelector('code').textContent = e.target.value;
      $('te-json').textContent = themeJson(); applyTheme(tDraft);
    });
    $('te-radius').addEventListener('input', function (e) { tDraft.radius = +e.target.value; $('te-rv').textContent = tDraft.radius + 'px'; $('te-json').textContent = themeJson(); applyTheme(tDraft); });
    $('te-name').addEventListener('input', function (e) { tDraft.name = e.target.value; $('te-json').textContent = themeJson(); });
    $('te-name').addEventListener('keydown', function (e) { e.stopPropagation(); if (e.key === 'Escape') closeThemeEditor(false); });
    $('te-x').onclick = function () { closeThemeEditor(false); }; $('te-cancel').onclick = function () { closeThemeEditor(false); };
    $('te-scrim').addEventListener('mousedown', function (e) { if (e.target === $('te-scrim')) closeThemeEditor(false); });
    $('te-copy').onclick = function () { copyText(themeJson()); toast('คัดลอกไฟล์ธีมแล้ว'); };
    $('te-save').onclick = saveTheme;
  }

  /* ================= สร้างโปรไฟล์ใหม่ (popover) ================= */
  // ทางหลัก (ข้อ 18): ตั้งชื่อ (+สี) ใน WCR Hub → server เขียน Preferences ให้ก่อน → browser เปิดมาพร้อมชื่อนั้น ไม่มี "คนที่ 1"
  // ทางรอง (Chrome เท่านั้น): หน้า "Who's using Chrome?" ของ Chrome เอง → กด Add แล้วตั้งชื่อ/ธีมที่นั่น
  var NP_COLORS = ['#2563eb', '#0891b2', '#059669', '#65a30d', '#d97706', '#ea580c', '#dc2626', '#db2777', '#7c3aed', '#475569'];
  var npGroup = null, npBrowser = 'chrome', npColor = null, npBusy = false, pickerOff = false;
  function npDraw() {
    $('np-seg').querySelectorAll('button').forEach(function (b) {
      var ok = S.browsers[b.dataset.b] !== false;
      b.disabled = !ok; b.classList.toggle('on', b.dataset.b === npBrowser);
      b.title = ok ? 'สร้างใน ' + (b.dataset.b === 'edge' ? 'Edge' : 'Chrome') : 'ไม่ได้ติดตั้งในเครื่องนี้';
    });
    $('np-cols').innerHTML = '<button type="button" class="np-c none' + (npColor ? '' : ' on') + '" data-c="" title="ไม่เลือกสี (สีเริ่มต้นของ browser)">' + icon('x') + '</button>' +
      NP_COLORS.map(function (c) { return '<button type="button" class="np-c' + (npColor === c ? ' on' : '') + '" data-c="' + c + '" style="background:' + c + '" title="' + c + '"></button>'; }).join('');
    $('np-pick').hidden = npBrowser !== 'chrome' || pickerOff;
    $('np').classList.toggle('busy', npBusy);
    npCombo.setLabel();
  }
  function openNP() {
    closeCombos(); closeTagPop();
    var np = $('np'), r = $('newprof').getBoundingClientRect();
    // browser เริ่มต้น: ตามตัวกรองที่เลือกอยู่ (ถ้าติดตั้ง) ไม่งั้น Chrome → Edge
    var pref = S.settings.browser === 'edge' ? 'edge' : 'chrome';
    npBrowser = S.browsers[pref] !== false ? pref : (S.browsers.chrome !== false ? 'chrome' : 'edge');
    npColor = null; npBusy = false; $('np-name').value = '';
    npDraw();
    np.hidden = false;
    np.style.top = (r.bottom + 6) + 'px';
    np.style.left = Math.max(8, Math.min(r.right - np.offsetWidth, window.innerWidth - np.offsetWidth - 8)) + 'px';
    $('newprof').classList.add('on');
    setTimeout(function () { $('np-name').focus(); }, 0);
  }
  function closeNP() { var np = $('np'); if (np.hidden) return; np.hidden = true; npCombo.hide(); $('newprof').classList.remove('on'); }
  // หลังสร้าง: browser เขียน Local State ช้ากว่าการเปิดหน้าต่างนิดหน่อย → รีโหลดตามเอง 2 ครั้ง (นอกเหนือจากรีโหลดตอน focus)
  function reloadSoon() { [2500, 7000].forEach(function (ms) { setTimeout(function () { if (pendingNew) reload(false); }, ms); }); }
  function createProfile() {
    if (npBusy) return;
    var name = $('np-name').value.trim();
    if (!name) { toast('ตั้งชื่อโปรไฟล์ก่อน', true); $('np-name').focus(); return; }
    if (/[\u0000-\u001f\u007f]/.test(name)) { toast('ชื่อมีอักขระที่ใช้ไม่ได้', true); return; }
    var body = { browser: npBrowser, name: name.slice(0, 60) };
    if (npColor) body.color = npColor;
    npBusy = true; npDraw();
    hub.api('POST', '/api/new-profile', body).then(function (r) {
      if (r && r.key) {
        if (npGroup) { uOf(r.key, true).group = npGroup; saveData(); }
        pendingNew = r.key;
      }
      npBusy = false; closeNP();
      toast('สร้าง "' + body.name + '" แล้ว · เปิดหน้าต่างใหม่ใน ' + (body.browser === 'edge' ? 'Edge' : 'Chrome') + ' ให้', false, 2600);
      afterOpened(); reloadSoon();
    }).catch(function (e) { npBusy = false; npDraw(); toast('สร้างโปรไฟล์ไม่สำเร็จ: ' + e.message, true); });
  }
  function openChromePicker() {
    if (npBusy) return;
    npBusy = true; npDraw();
    hub.api('POST', '/api/new-profile', { browser: 'chrome', mode: 'picker' }).then(function () {
      npBusy = false; closeNP();
      toast('เปิดหน้าโปรไฟล์ของ Chrome แล้ว · กด Add → ตั้งชื่อ/ธีม แล้วกลับมาที่นี่', false, 4000);
      afterOpened();
    }).catch(function (e) {
      npBusy = false;
      if (e.status === 409) pickerOff = true;   // Chrome ปิด "Show on startup" → ใช้แบบตั้งชื่อใน WCR Hub แทน
      npDraw(); toast(e.message, true, 4500);
    });
  }
  function bindNP() {
    $('np-seg').addEventListener('click', function (e) { var b = e.target.closest('button'); if (b && !b.disabled) { npBrowser = b.dataset.b; npDraw(); $('np-name').focus(); } });
    $('np-cols').addEventListener('click', function (e) { var b = e.target.closest('.np-c'); if (b) { npColor = b.dataset.c || null; npDraw(); $('np-name').focus(); } });
    $('np-name').addEventListener('keydown', function (e) {
      if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); createProfile(); }
      else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeNP(); }
    });
    $('np-go').onclick = createProfile;
    $('np-pick').addEventListener('click', openChromePicker);
    $('np-pick').addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); e.stopPropagation(); openChromePicker(); } });
  }

  /* ================= ลบ / กู้คืนโปรไฟล์ (ข้อ 18) ================= */
  // browser ถือ Local State ไว้ตอนรัน → server ยอมลบ/กู้เฉพาะตอน browser นั้นปิดสนิท · หน้าเว็บเช็คสดทุก 2 วิ เฉพาะตอน modal เปิด
  var del = null, delPoll = 0, trashN = 0, trashItems = null;
  var RUN_NOTE = {
    // ปิดหน้าต่างหมดแล้วแต่ยังขึ้น = ค้างเบื้องหลัง (Edge Startup boost / Chrome แอปพื้นหลัง) — เจอจริงกับ Edge 2026-12-17
    chrome: 'ปิด Chrome ทุกหน้าต่างก่อน · ปิดหมดแล้วยังขึ้น = Chrome ค้างเบื้องหลัง: เปิด Task Manager (Ctrl+Shift+Esc) → คลิกขวา Google Chrome → End task · หรือสั่ง Claude ว่า "ปิด Chrome ที่ค้างเบื้องหลัง"',
    edge: 'ปิด Edge ทุกหน้าต่างก่อน · ปิดหมดแล้วยังขึ้น = Edge ค้างเบื้องหลัง: เปิด Task Manager (Ctrl+Shift+Esc) → คลิกขวา Microsoft Edge → End task · หรือสั่ง Claude ว่า "ปิด Edge ที่ค้างเบื้องหลัง" · กันค้างถาวร: Edge ตั้งค่า → ระบบและประสิทธิภาพ → ปิด Startup boost'
  };
  function openDelete(p) {
    closeModal(); closeFloating(); closeCombos();
    del = { p: p, running: null, busy: false, isDef: p.dir === 'Default' };
    paintAv($('dl-av'), p);
    $('dl-name').textContent = 'ลบโปรไฟล์ "' + p.name + '"?';
    $('dl-sub').textContent = brName(p) + ' · ' + p.dir + (p.alias ? ' · ชื่อใน ' + brName(p) + ': ' + p.bname : '');
    $('dl-what').textContent = 'ประวัติ · รหัสผ่าน · ส่วนขยายของโปรไฟล์นี้จะหายจาก ' + brName(p) + ' จนกว่าจะกู้คืน';
    $('dl-def').hidden = !del.isDef; $('dl-force').checked = false;
    $('dl-deft').textContent = 'นี่คือโปรไฟล์หลัก (Default) ของ ' + brName(p) + ' — มักเก็บข้อมูลเดิมไว้มากที่สุด';
    $('dl-runt').textContent = RUN_NOTE[p.browser];
    drawDelete();
    $('dl-scrim').classList.add('open');
    checkRunning();
    clearInterval(delPoll); delPoll = setInterval(checkRunning, 2000);
    setTimeout(function () { $('dl-cancel').focus(); }, 30);
  }
  function drawDelete() {
    if (!del) return;
    var run = del.running === true;
    $('dl-run').hidden = !run;
    var st = $('dl-st');
    st.textContent = del.busy ? 'กำลังลบ…' : del.running === null ? 'กำลังตรวจว่า ' + brName(del.p) + ' ปิดอยู่ไหม…' : run ? 'รอ ' + brName(del.p) + ' ปิด…' : '';
    st.classList.toggle('live', run && !del.busy);
    $('dl-go').disabled = del.busy || del.running !== false || (del.isDef && !$('dl-force').checked);
  }
  function checkRunning() {
    if (!del || del.busy) return;
    var d = del;
    hub.api('GET', '/api/browser-running?browser=' + d.p.browser).then(function (r) {
      if (del !== d || d.busy) return;
      d.running = !!(r && r.running); drawDelete();
    }, function () { if (del === d) { d.running = false; drawDelete(); } });   // เช็คไม่ได้ → ให้ server ตัดสินตอนกดลบ
  }
  function closeDelete() { clearInterval(delPoll); delPoll = 0; del = null; $('dl-scrim').classList.remove('open'); }
  function doDelete() {
    if (!del || del.busy || $('dl-go').disabled) return;
    var d = del, p = d.p, key = p.key;
    d.busy = true; drawDelete();
    var body = { browser: p.browser, dir: p.dir };
    if (d.isDef) body.force = true;
    // ส่งข้อมูลที่ค้างก่อน (server เก็บโน้ตของโปรไฟล์นี้ไว้ในถังขยะ) แล้วค่อยลบ
    flushData().then(function () { return hub.api('POST', '/api/delete-profile', body); }).then(function (r) {
      // ทิ้งโน้ตในหน่วยความจำก่อน PUT ครั้งถัดไป (ไม่งั้นจะเขียนกลับลง profiles.json)
      delete S.data.profiles[key];
      dropProfile(key);
      closeDelete();
      trashN++;
      var tid = r && r.trashId;
      toast('ลบ "' + p.name + '" แล้ว · อยู่ในถังขยะ 30 วัน', false, 10000, tid ? { label: 'เลิกทำ', fn: function () { restoreProfile(tid, p.name); } } : null);
    }).catch(function (e) {
      if (del !== d) return;
      d.busy = false;
      if (e.status === 409) { d.running = true; drawDelete(); return; }
      drawDelete(); toast('ลบไม่สำเร็จ: ' + e.message, true, 4000);
    });
  }
  // เอาโปรไฟล์ออกจากรายการทันที (ไม่ต้องรอรีโหลด)
  function dropProfile(key) {
    var raw = P.filter(function (x) { return x.key !== key; }).map(function (x) { return x.raw; });
    rebuildAll(raw); rawSig = JSON.stringify(raw);
    if (selKey === key) selKey = null;
    renderAll(); hub.emit('profiles');
  }
  // กู้คืน → server ใส่โน้ตกลับลง profiles.json เอง → โหลดข้อมูลชุดใหม่จาก server (กันหน้าเว็บเขียนทับด้วยข้อมูลเก่า)
  function restoreProfile(tid, name, onFail) {
    return flushData().then(function () { return hub.api('POST', '/api/restore-profile', { trashId: tid }); }).then(function (r) {
      trashN = Math.max(0, trashN - 1);
      return hub.boot().then(function (b) {
        S.data = normData(b.data); reindexGroups(); setExtraDirs(b.extraDirs);
        var raw = normRaw(b.profiles); rawSig = JSON.stringify(raw); rebuildAll(raw);
        var key = r && r.key;
        if (key && PK.has(key)) { flash([key]); revealKey(key); selKey = key; }
        renderAll();
        if (key && PK.has(key)) ensureVisible(key);
        hub.emit('profiles');
        toast('กู้คืน "' + name + '" แล้ว');
        return r;
      });
    }).catch(function (e) {
      if (onFail) return onFail(e);
      toast(e.status === 409 ? e.message + ' · แล้วกู้คืนจาก ⚙ → ถังขยะโปรไฟล์' : 'กู้คืนไม่สำเร็จ: ' + e.message, true, 5000);
    });
  }
  function refreshTrashN() {
    hub.api('GET', '/api/trash').then(function (r) {
      var items = (r && Array.isArray(r.items)) ? r.items : [];
      trashItems = items;
      if (items.length !== trashN) { trashN = items.length; if (themeCombo.open) themeCombo.fill(); }
    }, function () {});
  }
  function openTrash() {
    closeFloating(); closeCombos();
    $('tr-list').innerHTML = '<div class="tr-empty">กำลังโหลด…</div>';
    $('tr-scrim').classList.add('open');
    hub.api('GET', '/api/trash').then(function (r) {
      trashItems = (r && Array.isArray(r.items)) ? r.items : []; trashN = trashItems.length; drawTrash();
    }, function (e) { $('tr-list').innerHTML = '<div class="tr-empty">โหลดไม่สำเร็จ: ' + esc(e.message) + '</div>'; });
  }
  function drawTrash(msgFor, msg) {
    var it = trashItems || [], now = Date.now();
    $('tr-list').innerHTML = it.length ? it.map(function (x) {
      var left = Math.max(0, Math.ceil((+x.expiresAt - now) / 86400000)), bn = x.browser === 'edge' ? 'edge' : 'chrome', pw = x.type === 'pw', bot = x.type === 'bot';
      return '<div class="tr-row' + (pw ? ' pw' : '') + '" data-id="' + esc(x.trashId) + '"><svg class="bi"><use href="#i-' + bn + '"/></svg>' +
        '<div class="tr-t"><div class="tr-n">' + (pw ? '<span class="tr-k">🔑 รหัสที่เซฟ ' + (+x.count || 0) + ' รายการ</span> · ' : '') + (bot ? '🤖 ' : '') + esc(x.name || x.dir) + (bot ? ' <span class="tr-k">· บอททั้งโฟลเดอร์ ' + (+x.count || 0) + ' โปรไฟล์</span>' : '') + '</div>' +
        '<div class="sub"' + (bot ? ' title="' + esc(x.path || '') + '"' : '') + '>' + esc(bot ? (x.path || '') : (bn === 'edge' ? 'Edge' : 'Chrome') + ' · ' + x.dir) +
        ' · ลบเมื่อ ' + esc(fmtWhen(+x.deletedAt)) + ' · เหลือ ' + left + ' วัน</div>' +
        (msgFor === x.trashId ? '<div class="tr-msg">' + esc(msg) + '</div>' : '') + '</div>' +
        '<button class="btn sm" data-restore="' + esc(x.trashId) + '">' + icon('undo', 'bi') + 'กู้คืน</button></div>';
    }).join('') : '<div class="tr-empty">ถังขยะว่าง</div>';
  }
  function closeTrash() { $('tr-scrim').classList.remove('open'); }
  function bindDelete() {
    $('m-del').onclick = function () { if (editing && !editing.src) openDelete(editing); };
    $('dl-go').onclick = doDelete;
    $('dl-cancel').onclick = closeDelete; $('dl-x').onclick = closeDelete;
    $('dl-force').addEventListener('change', drawDelete);
    $('dl-scrim').addEventListener('mousedown', function (e) { if (e.target === $('dl-scrim')) closeDelete(); });
    $('pd-go').onclick = doPwDel; $('pd-cancel').onclick = closePwDel; $('pd-x').onclick = closePwDel;
    $('pd-scrim').addEventListener('mousedown', function (e) { if (e.target === $('pd-scrim')) closePwDel(); });
    $('tr-x').onclick = closeTrash; $('tr-done').onclick = closeTrash;
    $('tr-scrim').addEventListener('mousedown', function (e) { if (e.target === $('tr-scrim')) closeTrash(); });
    $('tr-list').addEventListener('click', function (e) {
      var b = e.target.closest('[data-restore]'); if (!b || b.disabled) return;
      var tid = b.dataset.restore, x = (trashItems || []).filter(function (i) { return i.trashId === tid; })[0];
      b.disabled = true;
      (x && x.type === 'pw' ? restorePw : function (t, n, f) { return restoreProfile(t, n, f); })(tid, x ? (x.type === 'pw' ? x.key : (x.name || x.dir)) : '', function (err) {
        b.disabled = false;
        drawTrash(tid, err.status === 409 ? err.message : 'กู้คืนไม่สำเร็จ: ' + err.message);
      }).then(function (r) {
        if (!r) return;
        trashItems = (trashItems || []).filter(function (i) { return i.trashId !== tid; }); drawTrash();
      });
    });
  }

  /* ================= เบราว์เซอร์อื่น / บอท (DESIGN §21) ================= */
  // โฟลเดอร์ user-data-dir ที่บอทเปิด Chrome/Edge ของตัวเอง · server เก็บทะเบียนใน data\extra-dirs.json
  // WCR Hub อ่าน/เปิดได้อย่างเดียว · server ค้นหาเบื้องหลัง (เปิดโปรแกรม ~15 วิ · กด 🔄/F5 · ปุ่มค้นหา) แล้วเพิ่มบอทใหม่ให้เอง (ปิดได้)
  // ✕ = เอาออกจากรายการ (จำไว้ ไม่เพิ่มกลับเอง) · 🗑 = ย้ายโฟลเดอร์บอททั้งก้อนลงถังขยะ (30 วัน · กู้คืนได้)
  var xd = { ask: null, askDel: null, delRun: false, delBusy: false, sug: null, busy: false, finding: false, meta: { auto: true, ignored: [] }, fresh: new Set() };
  var botToastN = null, findT = 0;
  function xdOpen() { return $('xd-scrim').classList.contains('open'); }
  function xdMsg(t, err) { var m = $('xd-msg'); m.hidden = !t; m.textContent = t || ''; m.classList.toggle('err', !!err); }
  function brIcon(b) { return '<svg class="bi"><use href="#i-' + (b === 'edge' ? 'edge' : 'chrome') + '"/></svg>'; }
  // คำตอบจาก /api/extra-dirs* : { items, auto, ignored, botNotice? }
  function applyXd(r) {
    if (!r) return;
    if (Array.isArray(r.items)) setExtraDirs(r.items);
    if (typeof r.auto === 'boolean') xd.meta.auto = r.auto;
    if (Array.isArray(r.ignored)) xd.meta.ignored = r.ignored;
    if (r.botNotice) takeBotNotice(r.botNotice, true);
  }
  function openXd() {
    closeFloating(); closeCombos();
    xd.ask = xd.askDel = null; xd.sug = null; xdMsg('');
    $('xd-path').value = '';
    $('xd-auto').checked = xd.meta.auto;
    drawXd(); drawSug(); $('xd-scrim').classList.add('open');
    hub.api('GET', '/api/extra-dirs').then(function (r) { applyXd(r); $('xd-auto').checked = xd.meta.auto; drawXd(); drawSug(); }, function () {});
    setTimeout(function () { $('xd-find').focus(); }, 30);
  }
  function closeXd() { clearTimeout(findT); xd.finding = false; $('xd-find').disabled = false; $('xd-scrim').classList.remove('open'); xd.ask = xd.askDel = null; xd.fresh.clear(); }
  function xdEscInline() { if (xd.ask || xd.askDel) { xd.ask = xd.askDel = null; drawXd(); return true; } return false; }
  function drawXd() {
    var list = S.extraDirs;
    $('xd-list').innerHTML = list.length ? list.map(function (x) {
      if (xd.ask === x.id) {
        return '<div class="xd-row confirm" data-id="' + esc(x.id) + '"><span class="ask">เอา <b>' + esc(x.label) + '</b> ออกจากรายการ?<br><span class="sub2">ไฟล์ของบอทไม่ถูกแตะ · ไม่เพิ่มกลับเองอีก · แท็ก/โน้ตเก็บไว้ เพิ่มกลับมาเมื่อไรก็กลับมาเอง</span></span>' +
          '<button class="btn sm" type="button" data-no>ยกเลิก</button><button class="btn danger sm" type="button" data-yes>เอาออก</button></div>';
      }
      var n = +x.profiles;
      if (xd.askDel === x.id) {
        return '<div class="xd-row confirm del" data-id="' + esc(x.id) + '"><div class="ask">' +
          '<b>ลบบอท ' + esc(x.label) + ' ทิ้ง?</b><div class="sub2" title="' + esc(x.path) + '">' + esc(x.display || x.path) + ' · ' + (n < 0 ? '?' : n) + ' โปรไฟล์</div>' +
          '<div class="sub2">ย้ายทั้งโฟลเดอร์ลงถังขยะ กู้คืนได้ 30 วัน · บอทที่ใช้โฟลเดอร์นี้จะหาโปรไฟล์ไม่เจอจนกว่าจะกู้คืน</div>' +
          (xd.delRun ? '<div class="xd-runw">' + icon('warn', 'bi') + '<span>' + esc(RUN_NOTE[x.browser === 'edge' ? 'edge' : 'chrome']) + '</span></div>' : '') +
          '</div><button class="btn sm" type="button" data-no>ยกเลิก</button><button class="btn danger sm" type="button" data-delyes' + (xd.delBusy ? ' disabled' : '') + '>' +
          (xd.delBusy ? 'กำลังลบ…' : xd.delRun ? 'ลองอีกครั้ง' : 'ลบทิ้ง') + '</button></div>';
      }
      return '<div class="xd-row" data-id="' + esc(x.id) + '">' +
        '<div class="seg ico xd-br">' + ['chrome', 'edge'].map(function (b) {
          return '<button type="button" data-b="' + b + '"' + (x.browser === b ? ' class="on"' : '') + ' title="เปิดด้วย ' + (b === 'edge' ? 'Edge' : 'Chrome') + '">' + brIcon(b) + '</button>';
        }).join('') + '</div>' +
        '<div class="xd-t"><input class="xd-lbl" value="' + esc(x.label) + '" maxlength="40" spellcheck="false" autocomplete="off" title="ชื่อป้าย 🤖 ในรายการ · คลิกเพื่อแก้">' +
        '<div class="sub" title="' + esc(x.path) + '">' + (xd.fresh.has(x.id) ? '<span class="xd-new" title="เพิ่มอัตโนมัติเมื่อกี้">ใหม่</span>' : '') + esc(x.display || x.path) + '</div></div>' +
        '<span class="xd-n' + (n < 0 ? ' bad' : '') + '" title="' + (n < 0 ? 'หาโฟลเดอร์หรือไฟล์ Local State ไม่เจอ' : 'จำนวนโปรไฟล์ในโฟลเดอร์นี้') + '">' + (n < 0 ? '⚠ ไม่พบ' : n + ' โปรไฟล์') + '</span>' +
        '<button class="ic xd-del" type="button" title="เอาออกจากรายการ (ไม่ลบไฟล์ของบอท · ไม่เพิ่มกลับเอง)">' + icon('x') + '</button>' +
        (n < 0 ? '' : '<button class="ic xd-trash" type="button" title="ลบบอทนี้ทิ้ง (ย้ายทั้งโฟลเดอร์ลงถังขยะ · กู้คืนได้ 30 วัน)">' + icon('trash') + '</button>') + '</div>';
    }).join('') : '<div class="xd-empty">ยังไม่มีโฟลเดอร์บอท · กด <b>ค้นหา</b> หรือวางที่อยู่โฟลเดอร์ด้านล่าง</div>';
  }
  function sugRow(x, i, kind) {
    var have = XD.has(x.id), names = (x.names || []).join(', ');   // สดจากรายการปัจจุบัน (เอาออกแล้วกดเพิ่มกลับได้)
    var sub = kind === 'ig' ? esc(x.display || x.path) + (x.exists === false ? ' · <span class="xd-gone" title="ถ้าลบทิ้งจาก WCR Hub กู้คืนได้ที่ ⚙ → ถังขยะ">ไม่พบโฟลเดอร์แล้ว</span>' : '')
      : esc(x.display || x.path) + ' · ' + (+x.profiles || 0) + ' โปรไฟล์ · ' + esc(fmtWhen(+x.modified));
    return '<div class="xd-srow' + (kind === 'ig' ? ' ig' : '') + '">' + brIcon(x.browser) +
      '<div class="xd-t"><div class="xd-sn">' + esc(x.label) + (x.running ? '<span class="xd-run" title="มี ' + (x.browser === 'edge' ? 'Edge' : 'Chrome') + ' ที่ใช้โฟลเดอร์นี้เปิดอยู่ตอนนี้">● เปิดอยู่</span>' : '') + '</div>' +
      '<div class="sub" title="' + esc(x.path + (names ? '\nโปรไฟล์: ' + names : '')) + '">' + sub + '</div></div>' +
      (have ? '<span class="xd-ok" title="อยู่ในรายการแล้ว">' + icon('check') + '</span>'
        : '<button class="btn sm" type="button" data-add="' + kind + ':' + i + '"' + (x.exists === false ? ' disabled' : '') + ' title="เพิ่มโฟลเดอร์นี้">' + icon('plus', 'bi') + 'เพิ่ม</button>') + '</div>';
  }
  // กล่องล่าง: ผลค้นหา (ไม่รวมที่เอาออกไว้) + "เอาออกไว้" (ไม่เพิ่มเอง · กด ＋ เพิ่ม เพื่อเอากลับ)
  function drawSug() {
    var r = xd.sug, el = $('xd-sug'), ig = xd.meta.ignored || [], h = '';
    if (xd.finding) h += '<div class="xd-empty"><span class="xd-spin"></span>กำลังค้นหาในเครื่อง… (ไม่เกิน ~5 วิ)</div>';
    else if (r) {
      var it = (Array.isArray(r.items) ? r.items : []).filter(function (x) { return !x.ignored || XD.has(x.id); });
      h += '<div class="xd-sh">' + (it.length ? 'เจอ ' + it.length + ' โฟลเดอร์ · ใช้ล่าสุดอยู่บน' : 'ไม่เจอโฟลเดอร์บอทใหม่ในเครื่อง · วางที่อยู่เองในช่องด้านบนได้') + (r.truncated ? ' · ค้นไม่ครบ (หมดเวลา)' : '') + '</div>' +
        it.map(function (x) { return sugRow(x, r.items.indexOf(x), 's'); }).join('');
    }
    if (ig.length) {
      h += '<div class="xd-sh' + (h ? ' xd-sh2' : '') + '" title="เอาออกด้วย ✕ หรือลบทิ้งแล้ว · ระบบไม่เพิ่มกลับเอง">เอาออกไว้ · ไม่เพิ่มอัตโนมัติ (' + ig.length + ')</div>' +
        ig.map(function (x, i) { return sugRow(x, i, 'ig'); }).join('');
    }
    el.hidden = !h; el.innerHTML = h;
  }
  // ค้นหา = ขอผลจากการค้นเบื้องหลังของ server (ไม่บล็อก) · pending → ถามซ้ำทุก 0.7 วิ เฉพาะตอน modal เปิด
  function findXd() {
    if (xd.finding) return;
    xd.finding = true; xdMsg(''); drawSug(); $('xd-find').disabled = true;
    var tries = 0, fresh = '?fresh=1';
    var done = function () { xd.finding = false; $('xd-find').disabled = false; drawSug(); };
    var ask = function () {
      if (!xdOpen()) { done(); return; }
      hub.api('GET', '/api/extra-dirs/suggest' + fresh).then(function (r) {
        applyXd(r); fresh = '';
        if (r && r.pending && ++tries < 30) { findT = setTimeout(ask, 700); return; }
        xd.sug = (r && r.sug) || { items: [] }; drawXd(); done();
      }, function (e) { xd.sug = null; xdMsg('ค้นหาไม่สำเร็จ: ' + e.message, true); done(); });
    };
    ask();
  }
  function afterXdChange(r, msg) {
    applyXd(r); drawXd(); drawSug();
    if (themeCombo.open) themeCombo.fill();
    if (msg) toast(msg);
    reload(false);   // รายชื่อโปรไฟล์ใหม่ (เพิ่ม → "เจอโปรไฟล์ใหม่ n ตัว" · เอาออก/เปลี่ยนป้าย → อัปเดตแถว)
  }
  function addXd(path, browser, btn) {
    if (xd.busy) return;
    var body = { path: path }; if (browser) body.browser = browser;
    xd.busy = true; if (btn) btn.disabled = true; xdMsg('');
    hub.api('POST', '/api/extra-dirs', body).then(function (r) {
      $('xd-path').value = '';
      var x = (r.items || []).filter(function (i) { return i.id === r.id; })[0];
      afterXdChange(r, x && x.profiles === 0 ? 'เพิ่ม 🤖 ' + x.label + ' แล้ว · ยังไม่มีโปรไฟล์ในโฟลเดอร์นี้' : null);
    }, function (e) { xdMsg(e.message, true); if (btn) btn.disabled = false; })
      .then(function () { xd.busy = false; });
  }
  // key ของโปรไฟล์บอทมีชื่อ browser อยู่ (chrome@id|dir) → เปลี่ยน browser = ย้ายแท็ก/โน้ต/ดาวไป key ใหม่
  function moveBotKeys(from, to) {
    var pr = S.data.profiles, moved = 0;
    Object.keys(pr).forEach(function (k) { if (k.indexOf(from) === 0) { var nk = to + k.slice(from.length); if (!pr[nk]) pr[nk] = pr[k]; delete pr[k]; moved++; } });
    if (moved) { saveData(); flushData(); }
  }
  function updXd(id, patch) {
    var old = XD.get(id); if (!old) return;
    xdMsg('');
    hub.api('PUT', '/api/extra-dirs/' + encodeURIComponent(id), patch).then(function (r) {
      if (patch.browser && patch.browser !== old.browser) moveBotKeys(old.browser + '@' + id + '|', patch.browser + '@' + id + '|');
      afterXdChange(r, patch.browser ? '🤖 ' + old.label + ' → เปิดด้วย ' + (patch.browser === 'edge' ? 'Edge' : 'Chrome') : null);
    }, function (e) { xdMsg(e.message, true); drawXd(); });
  }
  function botFilterReset(r) { if (S.settings.browser === 'bot' && !((r && r.items) || []).length) { S.settings.browser = 'all'; saveSettings(); } }
  function delXd(id) {
    var x = XD.get(id);
    hub.api('DELETE', '/api/extra-dirs/' + encodeURIComponent(id)).then(function (r) {
      xd.ask = null; botFilterReset(r);
      afterXdChange(r, 'เอา 🤖 ' + (x ? x.label : '') + ' ออกแล้ว · ไฟล์ของบอทไม่ถูกแตะ');
    }, function (e) { xdMsg(e.message, true); });
  }
  // 🗑 ลบบอททิ้ง: server ย้ายทั้งโฟลเดอร์ลงถังขยะ (เปิดอยู่ = 409 → ขึ้นวิธีปิด) · เลิกทำ = กู้คืนที่เดิม + ลงทะเบียนกลับ
  function trashXd(id) {
    var x = XD.get(id); if (!x || xd.delBusy) return;
    xd.delBusy = true; drawXd(); xdMsg('');
    hub.api('POST', '/api/delete-bot', { id: id }).then(function (r) {
      xd.askDel = null; xd.delBusy = false; xd.delRun = false; botFilterReset(r);
      trashN++;
      afterXdChange(r);
      var tid = r && r.trashId;
      toast('ลบบอท ' + x.label + ' แล้ว · อยู่ในถังขยะ 30 วัน', false, 10000, tid ? { label: 'เลิกทำ', fn: function () { restoreBot(tid, x.label); } } : null);
    }, function (e) {
      xd.delBusy = false;
      if (e.status === 409) xd.delRun = true; else { xd.askDel = null; xdMsg('ลบไม่สำเร็จ: ' + e.message, true); }
      drawXd();
    });
  }
  function restoreBot(tid, label, onFail) {
    return restoreProfile(tid, '🤖 ' + label, onFail).then(function (r) {
      if (r && xdOpen()) hub.api('GET', '/api/extra-dirs').then(function (q) { applyXd(q); drawXd(); drawSug(); }, function () {});
      return r;
    });
  }
  function setAutoXd(on) {
    hub.api('PUT', '/api/extra-dirs/auto', { on: on }).then(function (r) {
      applyXd(r); $('xd-auto').checked = xd.meta.auto;
      toast(on ? 'เปิดเพิ่มบอทใหม่อัตโนมัติ · กำลังค้นหา…' : 'ปิดเพิ่มบอทใหม่อัตโนมัติ · เพิ่มเองด้วยปุ่มค้นหา');
      if (on) setTimeout(checkBotNotice, 6000);
    }, function (e) { $('xd-auto').checked = !on; xdMsg(e.message, true); });
  }
  // server เพิ่มบอทใหม่อัตโนมัติ → แจ้งผ่าน boot / profiles / ping / extra-dirs (ส่งครั้งเดียว) · n = { n, ids, labels, items }
  function takeBotNotice(n, refresh) {
    if (!n || !(n.n > 0)) return;
    if (Array.isArray(n.items)) setExtraDirs(n.items);
    (n.ids || []).forEach(function (id) { xd.fresh.add(id); });
    botToastN = n;
    if (xdOpen()) { drawXd(); drawSug(); }
    if (themeCombo.open) themeCombo.fill();
    if (refresh) { if (reloading) setTimeout(function () { reload(false); }, 900); else reload(false); }   // reload โชว์ toast ตอนจบ
  }
  function showBotToast() {
    var n = botToastN; if (!n) return false;
    botToastN = null;
    var names = (n.labels || []).slice(0, 3).join(', ') + ((n.labels || []).length > 3 ? ' …' : '');
    toast('🤖 เจอบอทใหม่ ' + n.n + ' ตัว · ' + names, false, 8000, xdOpen() ? null : { label: 'ดู', icon: null, fn: openXd });
    return true;
  }
  // ถามครั้งเดียว (ไม่ใช่วนถาม) หลังเหตุที่ทำให้ server ค้น: เปิดหน้า · กด 🔄 · เปิดสวิตช์
  function checkBotNotice() { hub.api('GET', '/api/ping').then(function (r) { if (r && r.botNotice) takeBotNotice(r.botNotice, true); }, function () {}); }
  function bindXd() {
    hub._onBotNotice = function (n) { takeBotNotice(n, true); };
    $('xd-x').onclick = closeXd; $('xd-done').onclick = closeXd;
    $('xd-scrim').addEventListener('mousedown', function (e) { if (e.target === $('xd-scrim')) closeXd(); });
    $('xd-find').onclick = findXd;
    $('xd-auto').addEventListener('change', function (e) { setAutoXd(e.target.checked); });
    $('xd-addbtn').onclick = function () { var v = $('xd-path').value.trim(); if (v) addXd(v, null, $('xd-addbtn')); else $('xd-path').focus(); };
    $('xd-path').addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); $('xd-addbtn').click(); } });
    $('xd-path').addEventListener('input', function () { $('xd-addbtn').disabled = false; });
    $('xd-list').addEventListener('click', function (e) {
      var row = e.target.closest('.xd-row'); if (!row) return;
      var id = row.dataset.id;
      if (e.target.closest('[data-no]')) { xd.ask = xd.askDel = null; xd.delRun = false; drawXd(); return; }
      if (e.target.closest('[data-yes]')) { delXd(id); return; }
      if (e.target.closest('[data-delyes]')) { trashXd(id); return; }
      if (e.target.closest('.xd-del')) { xd.ask = id; xd.askDel = null; drawXd(); var y = $('xd-list').querySelector('[data-no]'); if (y) y.focus(); return; }
      if (e.target.closest('.xd-trash')) { xd.askDel = id; xd.ask = null; xd.delRun = false; drawXd(); var y2 = $('xd-list').querySelector('[data-no]'); if (y2) y2.focus(); return; }
      var b = e.target.closest('.xd-br button'); if (b && !b.classList.contains('on')) updXd(id, { browser: b.dataset.b });
    });
    $('xd-list').addEventListener('keydown', function (e) {
      if (!e.target.matches('.xd-lbl')) return;
      if (e.key === 'Enter') { e.preventDefault(); e.target.blur(); }
      else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); var x = XD.get(e.target.closest('.xd-row').dataset.id); e.target.value = x ? x.label : ''; e.target.blur(); }
    });
    $('xd-list').addEventListener('focusout', function (e) {
      if (!e.target.matches('.xd-lbl')) return;
      var id = e.target.closest('.xd-row').dataset.id, x = XD.get(id), v = e.target.value.trim();
      if (!x || v === x.label) return;
      if (!v) { e.target.value = x.label; return; }
      updXd(id, { label: v });
    });
    $('xd-sug').addEventListener('click', function (e) {
      var b = e.target.closest('[data-add]'); if (!b || b.disabled) return;
      var k = b.dataset.add.split(':'), src = k[0] === 'ig' ? xd.meta.ignored : (xd.sug && xd.sug.items) || [];
      var x = src[+k[1]]; if (x) addXd(x.path, x.browser, b);
    });
  }

  /* ================= แท็บแอป ================= */
  function buildTabs() {
    $('app-tabs').innerHTML = S.apps.map(function (a) {
      return '<button class="tab" data-tab="app:' + esc(a.id) + '" title="' + esc(a.name || a.id) + '">' + (a.icon ? '<span class="ti">' + esc(a.icon) + '</span>' : '') + esc(a.name || a.id) + '</button>';
    }).join('');
  }
  function showTab(id) {
    if (id === curTab) return;
    closeFloating(); closeCombos();
    curTab = id;
    document.querySelectorAll('#tabs .tab').forEach(function (x) { x.classList.toggle('on', x.dataset.tab === id); });
    $('hub').style.display = id === 'hub' ? '' : 'none';
    $('p-add').classList.toggle('on', id === 'add');
    var panels = $('app-panels');
    Array.prototype.forEach.call(panels.children, function (p) { p.classList.toggle('on', p.dataset.app === id); });
    if (id.indexOf('app:') === 0) {
      var aid = id.slice(4);
      if (!ID_RE.test(aid)) return;
      var panel = panels.querySelector('[data-app="' + id + '"]');
      if (!panel) { // โหลดครั้งแรกเท่านั้น แล้วเก็บไว้
        panel = document.createElement('section'); panel.className = 'panel app on'; panel.dataset.app = id;
        var f = document.createElement('iframe');
        f.src = '/apps/' + aid + '/index.html'; f.title = aid;
        panel.appendChild(f); panels.appendChild(panel);
      }
    }
    if (id === 'hub') setTimeout(function () { qEl.focus(); }, 0);
  }

  /* ================= โหมด host (หน้าต่างลอย WebView2 · DESIGN §16) ================= */
  function bindHost() {
    if (!hub.host) return;
    document.body.classList.add('host');
    $('winbtns').hidden = false;
    $('pin').onclick = function () {
      pinned = !pinned; this.classList.toggle('on', pinned);
      this.title = pinned ? 'ปักหมุดอยู่ · กดอีกครั้งเพื่อให้ซ่อนเองเมื่อคลิกข้างนอก' : 'ปักหมุด · ไม่ซ่อนเองเมื่อคลิกข้างนอก';
      hub.hostPost({ cmd: 'pin', on: pinned });
    };
    $('hidebtn').onclick = function () { flushData(); hub.hostPost({ cmd: hideCmd() }); };
    $('minbtn').onclick = function () { flushData(); hub.hostPost({ cmd: 'minimize' }); };
    // ขอบ/มุมสำหรับย่อขยายหน้าต่าง (host ส่งต่อให้ Windows ทำ native resize)
    $('rz').hidden = false;
    $('rz').addEventListener('mousedown', function (e) {
      var z = e.target.dataset && e.target.dataset.edge;
      if (e.button !== 0 || !z) return;
      e.preventDefault(); e.stopPropagation(); closeFloating(); closeCombos();
      hub.hostPost({ cmd: 'resize', edge: z });
    });
    // ลากหน้าต่าง: กดค้างบนพื้นที่ว่างของแถบแท็บ
    $('tabs').addEventListener('mousedown', function (e) {
      if (e.button !== 0 || e.target.closest('button,input,a,.combo,.winbtns')) return;
      e.preventDefault(); closeFloating(); closeCombos();
      hub.hostPost({ cmd: 'drag' });
    });
    hub.on('host:shown', function () {
      if (!ready) return;
      if (curTab === 'hub') {
        closeFloating();
        qEl.focus(); qEl.select();
        tblEl.scrollTop = 0;
        if (view.length) setSel(view[0].key, true);
      }
      if (Date.now() - lastReload >= 5000) reload(false);
    });
    hub.on('host:hidden', function () { closeFloating(); closeCombos(); flushData(); queueModal(); });
    // ตรวจหลังทุกการกด/คลิก/โฟกัส (ถูกมาก: querySelector ไม่กี่ตัว · ส่งเฉพาะตอนสถานะเปลี่ยน)
    ['click', 'mousedown', 'keydown', 'focusin', 'focusout', 'input', 'dragstart', 'dragend', 'drop'].forEach(function (t) {
      document.addEventListener(t, queueModal, true);
    });
    hub.on('host:shown', queueModal);
    hub.on('host:state', function (d) {
      if ('autostart' in d) hostState.autostart = !!d.autostart;
      if (d.hotkey) hostState.hotkey = String(d.hotkey);
      if (S.settings) setAfterOpen(isAfterOpen(d.afterOpen) ? d.afterOpen : S.settings.afterOpen, false);   // host เป็นเจ้าของค่า → คัดลอกจากทุก state (ไม่ PUT เอง)
      if (themeCombo && themeCombo.open) themeCombo.fill();
    });
  }

  /* host: บอกว่ามีอะไรค้างเปิดอยู่ (modal · popover · combo · ช่องแก้ในแถว · ลาก) → host จะไม่ซ่อนหน้าต่างตอนเสีย focus */
  var modalOn = false, modalQ = false;
  function busyNow() {
    return !!(drag || tagPop || pwPop || !$('np').hidden || document.querySelector('.scrim.open,.combo.open,#rows .inl,.cl.pin'));
  }
  function syncModal() {
    modalQ = false;
    var on = busyNow();
    if (on !== modalOn) { modalOn = on; hub.hostPost({ cmd: 'modal', on: on }); }
  }
  function queueModal() { if (!modalQ) { modalQ = true; setTimeout(syncModal, 0); } }

  /* ================= misc ================= */
  var toastT = 0;
  // act = { label, fn } → ปุ่มในตัว toast (เช่น "เลิกทำ") · กดแล้ว toast หายทันที
  var toastAct = null;
  function toast(t, err, ms, act) {
    var el = $('toast'), ab = $('toast-a'); $('toast-t').textContent = t; el.classList.toggle('err', !!err); el.classList.add('show');
    toastAct = act || null;
    ab.hidden = !toastAct; el.classList.toggle('act', !!toastAct);
    if (toastAct) ab.innerHTML = (toastAct.icon === undefined ? icon('undo', 'bi') : toastAct.icon ? icon(toastAct.icon, 'bi') : '') + esc(toastAct.label);
    clearTimeout(toastT); toastT = setTimeout(hideToast, ms || (err ? 3500 : 1800));
  }
  function hideToast() { clearTimeout(toastT); $('toast').classList.remove('show', 'act'); toastAct = null; }
  function copyText(s) {
    if (navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(s).catch(function () { fallbackCopy(s); });
    fallbackCopy(s);
  }
  function fallbackCopy(s) { var t = document.createElement('textarea'); t.value = s; document.body.appendChild(t); t.select(); try { document.execCommand('copy'); } catch (e) {} t.remove(); }
  function copyCmd(text) { copyText(('/wcr-hub ' + (text || '')).trim()); toast('คัดลอกแล้ว · วางใน Claude Code ได้เลย'); }

  function bindStatic() {
    qEl.addEventListener('input', onQuery);
    tblEl.addEventListener('scroll', onScroll, { passive: true });
    window.addEventListener('resize', function () { if (ready) paintWindow(); });
    $('seg').addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      S.settings.browser = b.dataset.b; saveSettings(); selKey = null; resetScroll = true; renderAll();
    });
    $('viewseg').addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b || b.dataset.v === S.settings.view) return;
      S.settings.view = b.dataset.v; saveSettings(); gEdit = gAsk = null; renderAll(); setSel(selKey, true);
    });
    $('starF').onclick = function () { starOnly = !starOnly; selKey = null; resetScroll = true; renderAll(); };
    $('pwF').onclick = function () { pwOnly = !pwOnly; selKey = null; resetScroll = true; renderAll(); };
    $('clear').onclick = function () {
      qEl.value = ''; qWords = []; tagF = null; starOnly = false; pwOnly = false; S.settings.browser = 'all'; saveSettings();
      selKey = null; renderAll(); qEl.focus();
    };
    $('newgroup').onclick = function () { createGroup(null); };
    document.querySelectorAll('th.s').forEach(function (th) {
      th.onclick = function () {
        var k = th.dataset.k, st = S.settings;
        if (st.sort === k) st.sortDir = -st.sortDir; else { st.sort = k; st.sortDir = k === 'last' || k === 'pw' ? -1 : 1; }
        sortedCache = null; saveSettings(); renderAll();
      };
    });
    $('reload').onclick = function () { reload(true); };
    $('newprof').onclick = function (e) { e.stopPropagation(); if ($('np').hidden) openNP(); else closeNP(); };
    $('toast-a').addEventListener('click', function () { var a = toastAct; hideToast(); if (a) a.fn(); });
    $('tabs').addEventListener('click', function (e) { var b = e.target.closest('.tab'); if (b) showTab(b.dataset.tab); });
    // มุม Claude
    $('cl-copy').onclick = function () { copyCmd($('cl-in').value); };
    $('cl-in').addEventListener('keydown', function (e) { e.stopPropagation(); if (e.key === 'Enter') copyCmd(e.target.value); if (e.key === 'Escape') e.target.blur(); });
    $('cl-in').addEventListener('focus', function () { $('cl').classList.add('pin'); });
    $('cl-in').addEventListener('blur', function () { setTimeout(function () { $('cl').classList.remove('pin'); }, 150); });
    $('cl-ex').addEventListener('click', function (e) { var s = e.target.closest('span'); if (s) copyCmd(s.textContent); });
    $('add-copy').onclick = function () { copyCmd($('add-in').value); };
    $('add-in').addEventListener('keydown', function (e) { if (e.key === 'Enter') copyCmd(e.target.value); });
    document.addEventListener('keydown', onKey);
    // หน้าต่างกลับมา focus → รีโหลดรายชื่อเอง (ห่างกัน ≥ 5 วิ)
    window.addEventListener('focus', function () { if (ready && Date.now() - lastReload >= 5000) reload(false); });
    window.addEventListener('resize', function () { closeFloating(); });
  }

  /* ================= boot ================= */
  var readyRes;
  window.__hubReady = new Promise(function (r) { readyRes = r; });

  function init(b) {
    hub.perf.bootData = performance.now();
    b = b || {};
    S.settings = normSettings(b.settings);
    S.data = normData(b.data);
    S.themes = normThemes(b.themes);
    if (!S.themes.length) S.themes = [{ id: 'light', name: 'สว่าง · ฟ้า', radius: 10, tagStrength: 100, decoration: null, colors: Object.assign({}, DEF_COLORS), builtin: true }];
    S.apps = normApps(b.apps);
    reindexGroups();
    setExtraDirs(b.extraDirs);
    var raw = normRaw(b.profiles);
    rawSig = JSON.stringify(raw);
    rebuildAll(raw);
    if (b.browsers && typeof b.browsers === 'object') S.browsers = { chrome: b.browsers.chrome !== false, edge: b.browsers.edge !== false };
    applyTheme(themeById(S.settings.theme) || themeById('light') || S.themes[0]);
    buildTabs();
    makeCombos();
    ready = true;
    if (hub.host) setAfterOpen(S.settings.afterOpen, false);   // ตั้ง tooltip ปุ่ม ✕
    renderChrome(); renderRows(true);
    hub.perf.firstRender = performance.now();
    lastReload = Date.now();
    qEl.focus();
    hub._startSession();
    schedulePw(2500);   // นับรหัสที่เซฟ: server เริ่มสแกนหลังว่าง 2 วิ → ถามทีหลัง ไม่ถ่วงการเปิดหน้า
    // บอทใหม่ (§21): server ค้นเบื้องหลัง ~15 วิหลังเปิด → แจ้งมากับ boot (ถ้ามีค้าง) หรือถามครั้งเดียวหลัง 24 วิ
    if (b.botNotice) { takeBotNotice(b.botNotice, false); showBotToast(); }
    setTimeout(checkBotNotice, 24000);
    readyRes(true);
  }
  function bootFail(e) {
    $('rows').innerHTML = '';
    var emp = $('empty'); emp.hidden = false;
    emp.innerHTML = '<div class="boot-err"><b>เชื่อมต่อ WCR Hub ไม่ได้</b><br>' + esc(e && e.message) + '<br><br><button class="btn" id="retry">ลองใหม่</button></div>';
    $('retry').onclick = function () { emp.hidden = true; start(); };
    readyRes(false);
  }
  function start() { hub.boot().then(init, bootFail); }

  // ให้แอปใน iframe ใช้
  hub._profiles = function () {
    return P.map(function (p) {
      return { key: p.key, browser: p.browser, dir: p.dir, src: p.src ? { id: p.src.id, label: p.src.label } : null, name: p.name, browserName: p.bname, alias: p.alias, color: p.color, emails: p.emails.slice(), autoEmails: p.autoEmails.slice(),
        tags: p.tags.slice(), urls: p.urls.slice(), star: p.star, lastUsed: p.lastUsed, group: p.group, groupName: p.group ? gName(p.group) : '' };
    });
  };
  hub._open = function (key, withUrls) {
    var p = PK.get(key);
    if (!p) P.forEach(function (x) { if (!p && x.dir === key && x.browser === 'chrome' && !x.src) p = x; });
    if (!p) return Promise.reject(new Error('ไม่พบโปรไฟล์ ' + key));
    return openProfile(p, withUrls !== false);
  };

  // จุดต่อสำหรับเทส (ไม่มีผลกับการใช้งาน)
  window.__hubDebug = {
    flush: function () { if (rowsPending) renderRows(); },
    renderRows: function () { renderRows(true); },
    state: function () { return { view: S.settings.view, selKey: selKey, visible: view.length, matches: matchCount, total: P.length, rowH: [H_P, H_G], win: [winA, winB, items.length] }; }
  };

  function boot() {
    rowsEl = $('rows'); tblEl = $('tbl'); qEl = $('q');
    bindStatic(); bindRows(); bindDnD(); bindModal(); bindTagManager(); bindThemeEditor(); bindNP(); bindDelete(); bindXd(); bindHost();
    start();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot); else boot();
})();
