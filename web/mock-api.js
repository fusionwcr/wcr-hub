/* WCR Hub — API ปลอม (เปิดด้วย ?mock=1) ไว้เทส UI โดยไม่มี server
 *   ?mock=1&n=200   ขยายเป็น 200 โปรไฟล์ (เทสความเร็ว)
 *   ?mock=1&reset=1 ล้างข้อมูลที่ mock เคยบันทึก (localStorage)
 *   ?mock=1&lat=80  หน่วงทุกคำขอ 80 ms
 *   ?mock=1&running=chrome,edge  จำลอง browser เปิดอยู่ (ลบ/กู้คืนได้ 409) · &pickeroff=1 = Chrome ปิดหน้าเลือกโปรไฟล์
 *   รหัสที่เซฟ (DESIGN §19): ข้อมูลสมมติ example.com · ครั้งแรกตอบ pending (จำลองกำลังสแกน) · &pw=0 = ไม่มีโปรไฟล์ไหนเซฟรหัส · &pw=na = เครื่องอ่านไม่ได้
 *   โฟลเดอร์บอท (DESIGN §21): มีตัวอย่าง 2 โฟลเดอร์ (3 โปรไฟล์ 🤖) · &bots=0 = เริ่มแบบไม่มี · ค้นหา = pending ~1.2 วิ แล้วได้ผล
 *     เพิ่มอัตโนมัติ: กด 🔄 (?user=1) = จำลองค้นเจอแล้วเพิ่มเอง · &botnew=1 = เปิดหน้ามาเจอบอทใหม่เลย (toast) · ✕ = เข้ารายการ "เอาออกไว้" · 🗑 = ลงถังขยะ
 * ข้อมูลที่บันทึกเก็บใน localStorage (คีย์ขึ้นต้น wcrhub.mock.)
 */
(function () {
  'use strict';
  var qs = new URLSearchParams(location.search);
  var N = Math.max(0, Math.min(2000, parseInt(qs.get('n') || '0', 10) || 0));
  var LAT = Math.max(0, parseInt(qs.get('lat') || '0', 10) || 0);
  var LS = 'wcrhub.mock.' + (N ? 'n' + N + '.' : '');
  if (qs.get('reset') === '1') {
    Object.keys(localStorage).forEach(function (k) { if (k.indexOf('wcrhub.mock.') === 0) localStorage.removeItem(k); });
  }
  function lsGet(k, def) { try { var v = localStorage.getItem(LS + k); return v == null ? def : JSON.parse(v); } catch (e) { return def; } }
  function lsSet(k, v) { localStorage.setItem(LS + k, JSON.stringify(v)); }
  var clone = function (o) { return o == null ? o : JSON.parse(JSON.stringify(o)); };

  /* ---------- ธีมติดเครื่อง 6 แบบ (ค่าเดียวกับม็อคอัพ v3 / themes/*.json) ---------- */
  function T(id, name, radius, tagStrength, decoration, c) {
    return { id: id, name: name, radius: radius, tagStrength: tagStrength, decoration: decoration, colors: c, builtin: true };
  }
  var THEMES = [
    T('light', 'สว่าง · ฟ้า', 10, 100, null, { win: '#ffffff', surface: '#fafbfc', sunken: '#f1f3f7', input: '#fbfcfe', ink: '#1f2937', ink2: '#6b7280', ink3: '#9ca3af', line: '#e5e7eb', line2: '#d1d5db', accent: '#2563eb', 'accent-ink': '#ffffff', hover: '#f5f8ff', sel: '#dbe8fe', star: '#f59e0b' }),
    T('paper', 'ถนอมตา · กระดาษ', 14, 85, null, { win: '#fbf7ef', surface: '#f4eee2', sunken: '#ece4d4', input: '#fffdf8', ink: '#3b3226', ink2: '#7a6c58', ink3: '#a89a84', line: '#e6dccb', line2: '#d4c6ae', accent: '#b45309', 'accent-ink': '#ffffff', hover: '#f6efe1', sel: '#f1e2c6', star: '#d97706' }),
    T('dark', 'มืด · กลางคืน', 10, 45, null, { win: '#1e2128', surface: '#24272f', sunken: '#2c3039', input: '#191c22', ink: '#e5e7eb', ink2: '#a1a7b3', ink3: '#6b7280', line: '#2f333c', line2: '#3d424d', accent: '#60a5fa', 'accent-ink': '#0b1220', hover: '#262b35', sel: '#1e3a5f', star: '#fbbf24' }),
    T('forest', 'ต้นไม้ · ป่า', 14, 90, 'leaf', { win: '#f6faf4', surface: '#eef5ea', sunken: '#e2eddb', input: '#fbfdf9', ink: '#1f3326', ink2: '#5b7563', ink3: '#93a898', line: '#dce8d5', line2: '#c3d6ba', accent: '#2f7d4f', 'accent-ink': '#ffffff', hover: '#edf6e8', sel: '#d4ead0', star: '#d9a520' }),
    T('kitty', 'คิตตี้ · แมวเหมียว', 18, 90, 'paw', { win: '#fff7fa', surface: '#ffeef4', sunken: '#ffe3ec', input: '#fffbfd', ink: '#4a2a3a', ink2: '#9a6b80', ink3: '#c9a1b2', line: '#f8dbe6', line2: '#f0c3d4', accent: '#e85d9b', 'accent-ink': '#ffffff', hover: '#fff0f6', sel: '#ffd9e8', star: '#f59e0b' }),
    T('ninja', 'นินจา · ราตรี', 3, 45, 'shuriken', { win: '#16171b', surface: '#1c1d22', sunken: '#24252b', input: '#121317', ink: '#e8e6e3', ink2: '#9b9893', ink3: '#66635f', line: '#2a2b31', line2: '#3a3b42', accent: '#e0322f', 'accent-ink': '#ffffff', hover: '#1f2026', sel: '#3a1d1f', star: '#e0322f' })
  ];
  var BUILTIN_IDS = THEMES.map(function (t) { return t.id; });

  /* ---------- โปรไฟล์ตัวอย่าง (จากม็อคอัพ v3 · 20 Chrome + 3 Edge) ---------- */
  // d=dir b=browser n=name a=alias (ชื่อที่แสดงใน WCR Hub) m=autoEmails t=tags u=urls w=ใช้ล่าสุด c=สี s=ดาว g=กลุ่ม
  var SEED = [
    { d: 'Profile 26', b: 'chrome', n: 'TikTok Center', m: ['creator@example.com'], t: ['TikTok'], u: [], w: 'วันนี้ 13:39', c: '#e11d48', g: 'g-tikt01' },
    { d: 'Profile 13', b: 'chrome', n: 'ร้านขนมบ้านสวน', m: [], t: [], u: [], w: 'วันนี้ 13:34', c: '#ea580c', s: 1, g: 'g-shop01' },
    { d: 'Profile 19', b: 'chrome', n: 'ช่องทำอาหาร / 7.7K', m: [], t: ['TikTok'], u: ['https://www.tiktok.com'], w: '15/12/26', c: '#d97706', g: 'g-tikt01' },
    { d: 'Profile 20', b: 'chrome', n: 'TT เล่าข่าวตอนเช้า', m: [], t: ['TikTok'], u: ['https://www.tiktok.com'], w: '15/12/26', c: '#0891b2', g: 'g-tikt01' },
    { d: 'Profile 24', b: 'chrome', n: 'somchai.dev', m: [], t: [], u: [], w: '15/12/26', c: '#64748b' },
    { d: 'Profile 1', b: 'chrome', n: 'Claude 02', m: ['ai.team02@example.com'], t: ['Claude'], u: ['https://claude.ai'], w: '15/12/26', c: '#c2410c', s: 1, g: 'g-aiai01' },
    { d: 'Profile 4', b: 'chrome', n: 'Claude 01 - สูตร', m: ['ai.team01@example.com', 'marketing@example.com'], t: ['Claude'], u: ['https://claude.ai'], w: '15/12/26', c: '#b45309', s: 1, g: 'g-aiai01' },
    { d: 'Profile 14', b: 'chrome', n: 'ร้านขนม-shop.sweet@example.com', m: ['shop.sweet@example.com'], t: [], u: [], w: '15/12/26', c: '#f59e0b', g: 'g-shop01' },
    { d: 'Profile 17', b: 'chrome', n: 'design03@example.com', m: ['design03@example.com', 'design.backup@example.com'], t: ['Adobe'], u: [], w: '13/12/26', c: '#dc2626', g: 'g-adob01' },
    { d: 'Profile 18', b: 'chrome', n: 'design01@example.com', m: ['design01@example.com', 'art.toy@example.com'], t: ['Adobe'], u: [], w: '12/12/26', c: '#9333ea', g: 'g-adob01' },
    { d: 'Profile 25', b: 'chrome', n: 'SH Aff - สมหญิง', m: [], t: ['Shopee Affiliate'], u: ['https://affiliate.shopee.co.th'], w: '12/12/26', c: '#f97316', g: 'g-shop01' },
    { d: 'Profile 21', b: 'chrome', n: 'mali.content@example.com', m: ['mali.content@example.com'], t: [], u: [], w: '12/12/26', c: '#db2777' },
    { d: 'Profile 11', b: 'chrome', n: 'hr.', m: ['hr@example.com'], t: ['HR'], u: [], w: '08/12/26', c: '#059669', g: 'g-team01' },
    { d: 'Profile 7', b: 'chrome', n: 'owner@บริษัท', m: ['owner@example.com'], t: [], u: [], w: '08/12/26', c: '#2563eb', s: 1, g: 'g-team01' },
    { d: 'Profile 6', b: 'chrome', n: 'it@บริษัท', m: ['it.nas@example.com', 'it.data@example.com', 'it.support@example.com'], t: ['IT'], u: [], w: '07/12/26', c: '#4f46e5', g: 'g-team01' },
    { d: 'Profile 9', b: 'chrome', n: 'Suda Jaidee', m: [], t: [], u: [], w: '07/12/26', c: '#0d9488' },
    { d: 'Profile 22', b: 'chrome', n: 'Tool Box', m: ['toolbox@example.com'], t: [], u: [], w: '06/12/26', c: '#7c3aed' },
    { d: 'Profile 16', b: 'chrome', n: 'PC08', m: [], t: [], u: [], w: '04/12/26', c: '#475569' },
    { d: 'Default', b: 'chrome', n: 'Chrome ที่บ่งบอกความเป็นคุณ', m: [], t: [], u: [], w: '21/11/26', c: '#d3e3fd' },
    { d: 'Profile 10', b: 'chrome', n: 'Meta AI เบอร์มือถือ', m: [], t: ['Meta'], u: ['https://www.meta.ai'], w: '03/10/26', c: '#1d4ed8', g: 'g-aiai01' },
    { d: 'Profile 3', b: 'edge', n: 'Profile 3', m: ['edge.user@example.com'], t: [], u: [], w: '02/12/26', c: '#0284c7' },
    { d: 'Default', b: 'edge', n: 'Profile 1', a: 'Edge งานบัญชี', m: [], t: [], u: [], w: '20/11/26', c: '#0369a1' },
    { d: 'Profile 1', b: 'edge', n: 'Profile 2', m: [], t: [], u: [], w: '14/11/26', c: '#0e7490' }
  ];
  var TAGS = { TikTok: '#000000', Claude: '#d97757', Adobe: '#fa0f00', 'Shopee Affiliate': '#ee4d2d', Shopee: '#ee4d2d', HR: '#059669', IT: '#4f46e5', Meta: '#0081fb', 'แอด': '#7c3aed', 'บัญชีสำรอง': '#64748b' };
  var GROUPS = [
    { id: 'g-shop01', name: 'ร้านค้า', parent: null, collapsed: false, color: '#ea580c' },
    { id: 'g-tikt01', name: 'TikTok', parent: 'g-shop01', collapsed: false, color: '#db2777' },
    { id: 'g-aiai01', name: 'AI', parent: null, collapsed: false, color: '#c2410c' },
    { id: 'g-team01', name: 'ทีมงาน', parent: null, collapsed: false, color: '#059669' },
    { id: 'g-adob01', name: 'Adobe', parent: 'g-team01', collapsed: true, color: '#dc2626' }
  ];

  var now = new Date();
  function whenToMs(w, i) {
    var m = /^วันนี้ (\d+):(\d+)$/.exec(w);
    if (m) { var d = new Date(now); d.setHours(+m[1], +m[2], 0, 0); return d.getTime(); }
    m = /^(\d+)\/(\d+)\/(\d+)$/.exec(w);
    if (m) return new Date(2000 + (+m[3]), +m[2] - 1, +m[1], 12, 0, 0).getTime() - i * 60000;
    return 0;
  }

  /* ขยายเป็น N โปรไฟล์ (สุ่มแบบกำหนดผล ได้ชุดเดิมทุกครั้ง) */
  var seed = 12345;
  function rnd() { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; }
  function pick(a) { return a[Math.floor(rnd() * a.length)]; }
  if (N > SEED.length) {
    var W1 = ['ร้าน', 'แอด', 'Shop', 'TikTok', 'ไลฟ์', 'Claude', 'Page', 'บัญชี', 'Studio', 'ทีม', 'Aff', 'Media'];
    var W2 = ['ขนมหวาน', 'ของฝาก', 'shop', 'team', 'ขนมไทย', 'สูตร', 'สำรอง', 'ของเล่น', 'toy', 'ข่าวเช้า', 'tools', 'นาฬิกา', 'ครีม', 'กาแฟ'];
    var TT = ['TikTok', 'Claude', 'Adobe', 'Shopee Affiliate', 'HR', 'IT', 'Meta', 'แอด', 'บัญชีสำรอง'];
    var CC = ['#e11d48', '#ea580c', '#d97706', '#0891b2', '#64748b', '#c2410c', '#9333ea', '#059669', '#2563eb', '#4f46e5', '#0d9488', '#7c3aed', '#db2777'];
    var GG = [null, null, 'g-shop01', 'g-tikt01', 'g-aiai01', 'g-team01', 'g-adob01'];
    for (var k = SEED.length, num = 100; k < N; k++, num++) {
      var nm = pick(W1) + ' ' + pick(W2) + ' ' + num;
      var em = rnd() < 0.6 ? [nm.toLowerCase().replace(/[^a-z0-9]+/g, '.').replace(/^\.|\.$/g, '') + num + '@example.com'] : [];
      if (em.length && rnd() < 0.3) em.push('backup' + num + '@example.com');
      var tg = rnd() < 0.55 ? [pick(TT)] : [];
      if (tg.length && rnd() < 0.2) { var t2 = pick(TT); if (tg.indexOf(t2) < 0) tg.push(t2); }
      SEED.push({ d: 'Profile ' + num, b: rnd() < 0.85 ? 'chrome' : 'edge', n: nm, m: em, t: tg, u: rnd() < 0.2 ? ['https://www.tiktok.com'] : [],
        w: '', ts: now.getTime() - Math.floor(rnd() * 90 * 86400000), c: pick(CC), s: rnd() < 0.08 ? 1 : 0, g: pick(GG) });
    }
  }

  var BASE = SEED.map(function (p, i) {
    return { key: p.b + '|' + p.d, browser: p.b, dir: p.d, name: p.n, color: p.c,
      lastUsed: p.ts || whenToMs(p.w, i), autoEmails: p.m.slice(), gaiaName: '' };
  });

  function seedData() {
    var prof = {};
    SEED.forEach(function (p) {
      if (p.t.length || p.u.length || p.s || p.g || p.a) {
        prof[p.b + '|' + p.d] = { emails: null, tags: p.t.slice(), urls: p.u.slice(), star: !!p.s, group: p.g || null, alias: p.a || null };
      }
    });
    prof['chrome@a1b2c3d4e5|Default'] = { emails: null, tags: ['Shopee'], urls: [], star: false, group: null, alias: null };
    var tags = {}; Object.keys(TAGS).forEach(function (t) { tags[t] = { color: TAGS[t] }; });
    return { version: 2, profiles: prof, tags: tags, groups: clone(GROUPS) };
  }
  var DEFAULT_SETTINGS = { theme: 'light', sort: 'last', sortDir: -1, starsFirst: true, browser: 'all', view: 'list', afterOpen: 'minimize' };

  /* ลบ/กู้คืน (DESIGN §18) · ?running=chrome,edge = จำลอง browser เปิดอยู่ (เปลี่ยนสดได้ที่ window.__mockRunning) */
  var RUN = { chrome: false, edge: false };
  String(qs.get('running') || '').split(',').forEach(function (b) { if (b in RUN) RUN[b] = true; });
  window.__mockRunning = RUN;
  var DAY = 86400000;
  function seedTrash() {
    var t = now.getTime() - 3 * DAY;
    return [{ trashId: 'chrome-Profile_8-20261213-101500', browser: 'chrome', dir: 'Profile 8', key: 'chrome|Profile 8', name: 'บัญชีทดลอง แอด 05', deletedAt: t,
      raw: { key: 'chrome|Profile 8', browser: 'chrome', dir: 'Profile 8', name: 'บัญชีทดลอง แอด 05', color: '#7c3aed', lastUsed: t - DAY, autoEmails: ['ads05@example.com'], gaiaName: '' },
      notes: { emails: null, tags: ['แอด'], urls: [], star: false, group: null, alias: null } }];
  }
  function trash() { return lsGet('trash', null) || seedTrash(); }

  /* ---------- โฟลเดอร์บอท (DESIGN §21) · path สมมติทั้งหมด ---------- */
  var LAD = 'C:\\Users\\user\\AppData\\Local';
  // ทุกโฟลเดอร์ที่ "มีอยู่ในเครื่อง" ของ mock (ค้นเจอ/วาง path ได้) · p = โปรไฟล์ข้างใน
  var BOT_DIRS = [
    { id: 'a1b2c3d4e5', label: 'my-bot', path: LAD + '\\my-bot\\chrome-profile', browser: 'chrome', running: true, ago: 0.02,
      p: [{ d: 'Default', n: 'Bot ร้านขนม', c: '#0f766e', m: ['bot.shop@example.com'] }, { d: 'Profile 1', n: 'Bot แอด 01', c: '#7c3aed', m: [] }] },
    { id: 'f6e5d4c3b2', label: 'ads-bot', path: 'D:\\bots\\ads-bot\\profile', browser: 'edge', running: false, ago: 1.5,
      p: [{ d: 'Default', n: 'Ads Edge', c: '#0369a1', m: ['ads.bot@example.com'] }] },
    { id: '0c0ffee123', label: 'line-helper', path: LAD + '\\line-helper\\edge-data', browser: 'edge', running: false, ago: 6,
      p: [{ d: 'Default', n: 'LINE OA', c: '#16a34a', m: [] }, { d: 'Profile 3', n: 'LINE สำรอง', c: '#65a30d', m: [] }] },
    { id: '7a7a7a7a7a', label: 'report-bot', path: LAD + '\\report-bot\\User Data', browser: 'chrome', running: false, ago: 21,
      p: [{ d: 'Default', n: 'Report', c: '#475569', m: ['report@example.com'] }] }
  ];
  function botDisplay(path) { return path.indexOf(LAD) === 0 ? '%LOCALAPPDATA%' + path.slice(LAD.length) : path; }
  function botById(id) { return lsGet('xdgone', []).indexOf(id) >= 0 ? null : BOT_DIRS.filter(function (b) { return b.id === id; })[0] || null; }
  function xdList() { return lsGet('xd', null) || (qs.get('bots') === '0' ? [] : [{ id: 'a1b2c3d4e5', label: 'my-bot', browser: 'chrome' }, { id: 'f6e5d4c3b2', label: 'ads-bot', browser: 'edge' }]); }
  function xdOut() {
    return xdList().map(function (x) { var b = botById(x.id); return { id: x.id, label: x.label, path: b ? b.path : '', display: b ? botDisplay(b.path) : '', browser: x.browser, profiles: b ? b.p.length : -1 }; });
  }
  // เพิ่มอัตโนมัติ (สวิตช์) · รายการข้าม (id ที่กด ✕/ลบทิ้ง) · โฟลเดอร์ที่อยู่ในถังขยะ (ไม่มีในเครื่องแล้ว)
  function xdAuto() { return lsGet('xdauto', true); }
  function xdIg() { return lsGet('xdig', qs.get('bots') === '0' ? [] : ['7a7a7a7a7a']); }
  function xdGone() { return lsGet('xdgone', []); }
  function xdIgOut() {
    return xdIg().map(function (id) { var b = BOT_DIRS.filter(function (q) { return q.id === id; })[0]; if (!b) return null;
      return { id: id, path: b.path, display: botDisplay(b.path), label: b.label, browser: b.browser, exists: xdGone().indexOf(id) < 0 }; }).filter(Boolean);
  }
  var botNotice = null;
  // จำลอง server ค้นเจอแล้วเพิ่มเอง (ไม่รวมที่เอาออกไว้/อยู่ในถังขยะ · สูงสุด 20)
  function xdAutoScan() {
    if (!xdAuto()) return;
    var xl = xdList(), ig = xdIg(), gone = xdGone(), add = [];
    BOT_DIRS.forEach(function (b) {
      if (xl.length >= 20 || ig.indexOf(b.id) >= 0 || gone.indexOf(b.id) >= 0 || xl.some(function (x) { return x.id === b.id; })) return;
      xl.push({ id: b.id, label: b.label, browser: b.browser }); add.push(b.id);
    });
    if (!add.length) return;
    lsSet('xd', xl);
    var ids = (botNotice ? botNotice.ids : []).concat(add);
    botNotice = { n: ids.length, ids: ids, labels: ids.map(function (id) { return botById(id).label; }) };
  }
  function takeNotice() { var n = botNotice; botNotice = null; if (n) n.items = xdOut(); return n; }
  function xdResp(o) { o = o || {}; o.items = xdOut(); o.auto = xdAuto(); o.ignored = xdIgOut(); var n = takeNotice(); if (n) o.botNotice = n; return o; }
  var sugReadyAt = 0;
  function botProfiles() {
    var out = [];
    xdList().forEach(function (x, i) {
      var b = botById(x.id); if (!b) return;
      b.p.forEach(function (q, j) {
        out.push({ key: x.browser + '@' + x.id + '|' + q.d, browser: x.browser, dir: q.d, name: q.n, color: q.c, lastUsed: now.getTime() - (i * 3 + j + 1) * 3600000,
          autoEmails: q.m.slice(), gaiaName: '', src: { id: x.id, label: x.label } });
      });
    });
    return out;
  }
  function noBot(body) { if (body && body.src != null) fail(400, 'โปรไฟล์ของบอท/โฟลเดอร์อื่น ทำแบบนี้จาก WCR Hub ไม่ได้ (เปิดได้อย่างเดียว)'); }
  function curData() { return lsGet('data', null) || seedData(); }
  function scan() {
    var extra = lsGet('extra', []), gone = lsGet('deleted', []);
    return BASE.concat(extra).filter(function (p) { return gone.indexOf(p.key) < 0; }).map(clone).concat(botProfiles());
  }
  function runningFail(b) {
    var e = new Error('ปิด ' + (b === 'edge' ? 'Edge' : 'Chrome') + ' ทุกหน้าต่างก่อน แล้วลองอีกครั้ง'); e.status = 409; e.data = { running: true, browser: b }; throw e;
  }
  function userThemes() { return lsGet('themes', []); }

  function fail(status, msg) { var e = new Error(msg); e.status = status; throw e; }

  /* ---------- รหัสที่เซฟ (ข้อมูลสมมติ · ไม่มีรหัสผ่านเหมือน server จริง) ---------- */
  var PW_SITES = ['www.example.com', 'shop.example.com', 'mail.example.org', 'ads.example.net', 'seller.example.com', 'bank.example.co.th', 'android: com.example.app', 'login.example.io', 'cms.example.org', 'pay.example.com'];
  var PW_N = { 'chrome@a1b2c3d4e5|Default': 3, 'chrome|Profile 4': 14, 'chrome|Profile 6': 9, 'chrome|Profile 7': 6, 'chrome|Profile 1': 3, 'chrome|Profile 25': 2, 'chrome|Profile 14': 1, 'edge|Default': 4, 'chrome|Profile 17': 2 };
  var pwCalls = 0;
  // รายการที่ลบไปแล้ว (ข้อ 20): localStorage 'pwgone' = { key: ["realm\nuser", …] }
  function pwGone() { return lsGet('pwgone', {}); }
  function pwItems(key) {
    var gone = pwGone()[key] || [];
    return pwAll(key).filter(function (x) { return gone.indexOf(x.realm + '\n' + x.username) < 0; });
  }
  function pwCounts(key) { var it = pwItems(key), us = {}; it.forEach(function (x) { if (x.username) us[x.username] = 1; }); return { count: it.length, accounts: Object.keys(us).length }; }
  function pwAll(key) {
    var n = PW_N[key] || 0;
    if (!n && N) { var h = 0; for (var i = 0; i < key.length; i++) h = (h * 31 + key.charCodeAt(i)) | 0; h = Math.abs(h); if (h % 3 === 0) n = 1 + h % 12; }
    var out = [], base = now.getTime();
    for (var j = 0; j < n; j++) {
      var site = PW_SITES[(j * 7 + key.length) % PW_SITES.length];
      out.push({ site: site, realm: site.indexOf('android: ') === 0 ? 'android://hash@' + site.slice(9) + '/' : 'https://' + site + '/', username: j % 5 === 4 ? '' : 'user' + ((j * 3 + key.length) % 6 + 1) + '@example.com',
        lastUsed: j % 4 === 3 ? 0 : base - (j * 5 + 1) * 86400000 * 0.7, timesUsed: (j * 13) % 40, store: j % 3 === 0 ? 'account' : j % 5 === 1 ? 'both' : 'local', sync: j % 3 === 0 || j % 5 === 1 });
    }
    // ไม่ซ้ำ (เว็บ+ชื่อผู้ใช้) แบบ server · เรียงตามเว็บ
    var seen = {}; out = out.filter(function (x) { var k = x.site + '\n' + x.username; if (seen[k]) return false; seen[k] = 1; return true; });
    return out.sort(function (a, b) { return a.site.localeCompare(b.site) || a.username.localeCompare(b.username); });
  }

  function route(method, path, body) {
    var m;
    if (method === 'GET' && path === '/api/boot') {
      if (qs.get('botnew') === '1' && !window.__mockBootDone) xdAutoScan();
      window.__mockBootDone = true;
      return {
        version: 'mock', profiles: scan(), data: lsGet('data', null) || seedData(),
        settings: lsGet('settings', null) || clone(DEFAULT_SETTINGS),
        themes: clone(THEMES).concat(userThemes().map(function (t) { t.builtin = false; return t; })),
        apps: [{ id: 'kanban', name: 'To-do', icon: '✅', order: 10, builtin: true }],
        extraDirs: xdOut(), botNotice: takeNotice(),
        browsers: { chrome: true, edge: true }
      };
    }
    if (method === 'GET' && (path === '/api/profiles' || path === '/api/profiles?user=1')) {
      if (path.indexOf('user=1') > 0) xdAutoScan();
      var pn = takeNotice(); return pn ? { profiles: scan(), botNotice: pn } : { profiles: scan() };
    }
    if (method === 'GET' && path === '/api/ping') { var gn = takeNotice(); return gn ? { ok: true, botNotice: gn } : { ok: true }; }
    if (method === 'GET' && path === '/api/passwords') {
      if (qs.get('pw') === 'na') return { items: {}, scannedAt: 0, pending: false, unavailable: true };
      if (pwCalls++ === 0) return { items: {}, scannedAt: 0, pending: true };
      var items = {};
      if (qs.get('pw') !== '0') scan().forEach(function (p) { items[p.key] = pwCounts(p.key); });
      return { items: items, scannedAt: Date.now(), pending: false };
    }
    if (method === 'GET' && (m = /^\/api\/passwords\?key=([^&]*)$/.exec(path))) {
      var pk = decodeURIComponent(m[1]);
      if (!scan().some(function (p) { return p.key === pk; })) fail(400, 'ไม่พบโปรไฟล์นี้');
      return { key: pk, items: qs.get('pw') === '0' ? [] : pwItems(pk) };
    }
    /* ลบ/กู้รหัสที่เซฟ (ข้อ 20) · browser เปิดอยู่ = 409 เหมือนลบโปรไฟล์ */
    if (method === 'POST' && path === '/api/delete-passwords') {
      noBot(body);
      if (!body || (body.browser !== 'chrome' && body.browser !== 'edge')) fail(400, 'browser ไม่ถูกต้อง');
      var pv = scan().filter(function (p) { return p.browser === body.browser && p.dir === body.dir; })[0];
      if (!pv) fail(400, 'ไม่พบโปรไฟล์นี้');
      if (!(body.all === true) && !(Array.isArray(body.items) && body.items.length)) fail(400, 'items ต้องเป็น array 1–500 รายการ (หรือส่ง all:true)');
      if (RUN[body.browser]) runningFail(body.browser);
      var want = body.all === true ? null : body.items.map(function (x) { return x.realm + '\n' + x.username; });
      var hit = pwItems(pv.key).filter(function (x) { return !want || want.indexOf(x.realm + '\n' + x.username) >= 0; });
      if (!hit.length) return { ok: true, key: pv.key, deleted: 0, trashId: null };
      var g = pwGone(), ks = hit.map(function (x) { return x.realm + '\n' + x.username; });
      g[pv.key] = (g[pv.key] || []).concat(ks); lsSet('pwgone', g);
      var t3 = new Date(), p3 = function (n) { return (n < 10 ? '0' : '') + n; };
      var ptid = 'pw-' + pv.browser + '-' + pv.dir.replace(/[^A-Za-z0-9_.-]/g, '_') + '-' + t3.getFullYear() + p3(t3.getMonth() + 1) + p3(t3.getDate()) + '-' + p3(t3.getHours()) + p3(t3.getMinutes()) + p3(t3.getSeconds()) + '-' + (t3.getMilliseconds() % 900 + 1);
      var trp = trash(); trp.unshift({ trashId: ptid, kind: 'pw', browser: pv.browser, dir: pv.dir, key: pv.key, name: pv.name, deletedAt: Date.now(), count: hit.length, all: body.all === true, gone: ks }); lsSet('trash', trp);
      console.info('[mock] delete-passwords', pv.key, hit.length);
      var c3 = pwCounts(pv.key);
      return { ok: true, dryRun: true, key: pv.key, deleted: hit.length, trashId: ptid, count: c3.count, accounts: c3.accounts, synced: hit.some(function (x) { return x.sync; }) };
    }
    if (method === 'POST' && (path === '/api/restore-passwords' || (path === '/api/restore-profile' && body && /^pw-/.test(body.trashId || '')))) {
      var trq = trash(), pit = trq.filter(function (x) { return body && x.trashId === body.trashId && x.kind === 'pw'; })[0];
      if (!pit) fail(404, 'ไม่พบรายการในถังขยะ');
      if (RUN[pit.browser]) runningFail(pit.browser);
      var g2 = pwGone(); g2[pit.key] = (g2[pit.key] || []).filter(function (k) { return pit.gone.indexOf(k) < 0; }); lsSet('pwgone', g2);
      lsSet('trash', trq.filter(function (x) { return x !== pit; }));
      var c4 = pwCounts(pit.key);
      console.info('[mock] restore-passwords', pit.key, pit.count);
      return { ok: true, dryRun: true, key: pit.key, restored: pit.count, mode: 'file', count: c4.count, accounts: c4.accounts };
    }
    if (method === 'POST' && path === '/api/bye') return { ok: true };
    if (method === 'POST' && path === '/api/open') {
      if (!body || (body.browser !== 'chrome' && body.browser !== 'edge')) fail(400, 'browser ไม่ถูกต้อง');
      if (!scan().some(function (p) { return p.browser === body.browser && p.dir === body.dir && (p.src ? p.src.id : null) === (body.src || null); })) fail(400, 'ไม่พบโปรไฟล์ ' + body.dir);
      var urls = body.urls || [];
      if (urls.length > 10 || urls.some(function (u) { return !/^https?:\/\/[^\s"]+$/.test(u); })) fail(400, 'ลิงก์ไม่ถูกต้อง');
      console.info('[mock] open', body.browser, body.dir, body.src ? 'src=' + body.src : '', urls.join(' '));
      var bd = body.src ? botById(body.src) : null;
      return { ok: true, dryRun: true, args: (bd ? ['--user-data-dir="' + bd.path + '"'] : []).concat(['--profile-directory="' + body.dir + '"'], urls.map(function (u) { return '"' + u + '"'; })) };
    }
    if (method === 'POST' && path === '/api/open-settings') {
      noBot(body);
      if (!body || (body.browser !== 'chrome' && body.browser !== 'edge')) fail(400, 'browser ไม่ถูกต้อง');
      if (!scan().some(function (p) { return p.browser === body.browser && p.dir === body.dir; })) fail(400, 'ไม่พบโปรไฟล์ ' + body.dir);
      console.info('[mock] open-settings', body.browser, body.dir);
      // เหมือน server: browser ไม่รับ chrome:// จาก command line → เปิดแค่โปรไฟล์ (direct:false)
      return { ok: true, dryRun: true, page: body.browser === 'edge' ? 'edge://settings/profiles' : 'chrome://settings/manageProfile', direct: false };
    }
    if (method === 'POST' && path === '/api/new-profile') {
      if (!body || (body.browser !== 'chrome' && body.browser !== 'edge')) fail(400, 'browser ไม่ถูกต้อง');
      if (body.mode === 'picker') {
        if (body.browser !== 'chrome') fail(400, 'Edge ไม่มีหน้าเลือกโปรไฟล์ที่เปิดจากภายนอกได้');
        if (qs.get('pickeroff') === '1') fail(409, 'Chrome ปิด "แสดงหน้าเลือกโปรไฟล์ตอนเปิด" ไว้ → ใช้แบบตั้งชื่อใน WCR Hub แทน');
        console.info('[mock] new-profile picker');
        return { ok: true, dryRun: true, mode: 'picker' };
      }
      var nm0 = body.name;
      if (nm0 != null && (typeof nm0 !== 'string' || !nm0.trim() || nm0.trim().length > 60 || /[\u0000-\u001f\u007f]/.test(nm0))) fail(400, 'ชื่อโปรไฟล์ต้องยาว 1–60 ตัว และไม่มีอักขระควบคุม');
      if (body.color != null && !/^#[0-9a-fA-F]{6}$/.test(body.color)) fail(400, 'สีต้องเป็น #rrggbb');
      var all = scan(), max = 0;
      all.concat(trash().map(function (x) { return x.raw; })).forEach(function (p) { var mm = /^Profile (\d+)$/.exec(p.dir); if (p.browser === body.browser && mm) max = Math.max(max, +mm[1]); });
      var dir = 'Profile ' + (max + 1), key = body.browser + '|' + dir;
      var extra = lsGet('extra', []);
      var nm = nm0 ? nm0.trim() : (body.browser === 'edge' ? 'Profile ' + (max + 2) : 'บุคคล ' + (extra.length + 1));
      extra.push({ key: key, browser: body.browser, dir: dir, name: nm, color: body.color ? body.color.toLowerCase() : (body.browser === 'edge' ? '#0e7490' : '#d3e3fd'), lastUsed: Date.now(), autoEmails: [], gaiaName: '' });
      lsSet('extra', extra);
      console.info('[mock] new-profile', body.browser, dir, nm, body.color || '');
      return { ok: true, dryRun: true, key: key, dir: dir, name: nm, color: body.color || null, mode: nm0 ? 'named' : 'plain' };
    }
    if (method === 'GET' && (m = /^\/api\/browser-running\?browser=(chrome|edge)$/.exec(path))) return { browser: m[1], running: !!RUN[m[1]] };
    if (method === 'POST' && path === '/api/delete-profile') {
      noBot(body);
      if (!body || (body.browser !== 'chrome' && body.browser !== 'edge')) fail(400, 'browser ไม่ถูกต้อง');
      var victim = scan().filter(function (p) { return p.browser === body.browser && p.dir === body.dir; })[0];
      if (!victim) fail(400, 'ไม่พบโปรไฟล์นี้');
      if (body.dir === 'Default' && body.force !== true) { var ef = new Error('นี่คือโปรไฟล์หลัก (Default) ของ browser — ยืนยันอีกครั้งถ้าจะลบจริง'); ef.status = 409; throw ef; }
      if (RUN[body.browser]) runningFail(body.browser);
      var d0 = curData(), notes = d0.profiles[victim.key] || null;
      if (notes) { delete d0.profiles[victim.key]; lsSet('data', d0); }
      var ts = new Date(), p2 = function (n) { return (n < 10 ? '0' : '') + n; };
      var tid = victim.browser + '-' + victim.dir.replace(/[^A-Za-z0-9_.-]/g, '_') + '-' + ts.getFullYear() + p2(ts.getMonth() + 1) + p2(ts.getDate()) + '-' + p2(ts.getHours()) + p2(ts.getMinutes()) + p2(ts.getSeconds());
      var tr = trash(); tr.unshift({ trashId: tid, browser: victim.browser, dir: victim.dir, key: victim.key, name: victim.name, deletedAt: Date.now(), raw: victim, notes: notes }); lsSet('trash', tr);
      var gone = lsGet('deleted', []); gone.push(victim.key); lsSet('deleted', gone);
      console.info('[mock] delete-profile', victim.key, '→', tid);
      return { ok: true, dryRun: true, key: victim.key, trashId: tid, trashPath: 'data\\trash\\' + tid };
    }
    if (method === 'POST' && path === '/api/restore-profile' && body && /^bot-/.test(body.trashId || '')) {
      var trb = trash(), bit = trb.filter(function (x) { return x.trashId === body.trashId; })[0];
      if (!bit) fail(404, 'ไม่พบรายการในถังขยะ');
      var xlr = xdList();
      if (xlr.length >= 20) fail(400, 'รายการบอทเต็ม 20 โฟลเดอร์ — เอาออกก่อน 1 ตัว');
      lsSet('xdgone', xdGone().filter(function (i) { return i !== bit.botId; }));
      lsSet('xdig', xdIg().filter(function (i) { return i !== bit.botId; }));
      if (!xlr.some(function (x) { return x.id === bit.botId; })) { xlr.push({ id: bit.botId, label: bit.name, browser: bit.browser }); lsSet('xd', xlr); }
      lsSet('trash', trb.filter(function (x) { return x !== bit; }));
      return xdResp({ ok: true, dryRun: true, id: bit.botId, key: null });
    }
    if (method === 'POST' && path === '/api/restore-profile') {
      var tr2 = trash(), item = tr2.filter(function (x) { return body && x.trashId === body.trashId; })[0];
      if (!item) fail(404, 'ไม่พบรายการในถังขยะ');
      if (RUN[item.browser]) runningFail(item.browser);
      if (scan().some(function (p) { return p.key === item.key; })) fail(409, "มีโปรไฟล์โฟลเดอร์ '" + item.dir + "' อยู่แล้ว กู้คืนทับไม่ได้");
      var gone2 = lsGet('deleted', []), gi = gone2.indexOf(item.key);
      if (gi >= 0) { gone2.splice(gi, 1); lsSet('deleted', gone2); }
      if (!scan().some(function (p) { return p.key === item.key; })) { var ex = lsGet('extra', []); ex.push(item.raw); lsSet('extra', ex); }
      if (item.notes) { var d1 = curData(); if (!d1.profiles[item.key]) { d1.profiles[item.key] = item.notes; lsSet('data', d1); } }
      lsSet('trash', tr2.filter(function (x) { return x !== item; }));
      console.info('[mock] restore-profile', item.key);
      return { ok: true, dryRun: true, key: item.key, dir: item.dir };
    }
    if (method === 'GET' && path === '/api/trash') {
      return { items: trash().map(function (x) {
        var pw = x.kind === 'pw', o = { trashId: x.trashId, type: pw ? 'pw' : x.kind === 'bot' ? 'bot' : 'profile', browser: x.browser, dir: x.dir || '', key: x.key || '', name: x.name, deletedAt: x.deletedAt, expiresAt: x.deletedAt + (pw ? 7 : 30) * DAY };
        if (pw) { o.count = x.count; o.all = x.all; }
        if (x.kind === 'bot') { o.count = x.count; o.path = x.path; }
        return o;
      }) };
    }
    /* โฟลเดอร์บอท (§21) */
    if (method === 'GET' && path === '/api/extra-dirs') return xdResp();
    if (method === 'GET' && /^\/api\/extra-dirs\/suggest(\?fresh=1)?$/.test(path)) {
      // จำลองค้นเบื้องหลัง: fresh = เริ่มค้น → pending ~1.2 วิ → ได้ผล (เปิด "อัตโนมัติ" = เพิ่มให้เองด้วย)
      if (/fresh=1/.test(path) && !sugReadyAt) sugReadyAt = Date.now() + 1200;
      if (sugReadyAt && Date.now() < sugReadyAt) return xdResp({ pending: true });
      if (sugReadyAt) { sugReadyAt = 0; xdAutoScan(); }
      var have = xdList().map(function (x) { return x.id; }), ig = xdIg(), gone = xdGone();
      return xdResp({ pending: false, sug: { items: BOT_DIRS.filter(function (b) { return gone.indexOf(b.id) < 0; }).map(function (b) {
        return { id: b.id, path: b.path, display: botDisplay(b.path), browser: b.browser, label: b.label, profiles: b.p.length, names: b.p.map(function (q) { return q.n; }).slice(0, 3),
          modified: now.getTime() - b.ago * 86400000, running: b.running, added: have.indexOf(b.id) >= 0, ignored: ig.indexOf(b.id) >= 0 };
      }), scanned: 824, candidates: 6, ms: 900, truncated: false } });
    }
    if (method === 'PUT' && path === '/api/extra-dirs/auto') {
      if (!body || typeof body.on !== 'boolean') fail(400, 'on ต้องเป็น true/false');
      lsSet('xdauto', body.on); if (body.on) xdAutoScan();
      return xdResp({ ok: true });
    }
    if (method === 'POST' && path === '/api/delete-bot') {
      var dl = xdList(), dx = dl.filter(function (x) { return body && x.id === body.id; })[0], db = dx && botById(dx.id);
      if (!body || !/^[0-9a-f]{10}$/.test(body.id || '')) fail(400, 'id ไม่ถูกต้อง');
      if (!dx) fail(404, 'ไม่พบโฟลเดอร์นี้ในรายการ');
      if (!db) fail(400, 'ไม่พบโฟลเดอร์นี้ในเครื่องแล้ว — กด ✕ เอาออกจากรายการแทน');
      if (db.running) { var er = new Error('มี Chrome/Edge ของบอทนี้เปิดอยู่ — ปิดทุกหน้าต่างของบอทนี้ก่อน แล้วลองอีกครั้ง'); er.status = 409; er.data = { running: true, browser: dx.browser }; throw er; }
      var t5 = new Date(), p5 = function (n) { return (n < 10 ? '0' : '') + n; };
      var btid = 'bot-' + dx.browser + '-' + dx.id + '-' + t5.getFullYear() + p5(t5.getMonth() + 1) + p5(t5.getDate()) + '-' + p5(t5.getHours()) + p5(t5.getMinutes()) + p5(t5.getSeconds());
      var trd = trash(); trd.unshift({ trashId: btid, kind: 'bot', botId: dx.id, browser: dx.browser, name: dx.label, path: botDisplay(db.path), count: db.p.length, deletedAt: Date.now() }); lsSet('trash', trd);
      lsSet('xd', dl.filter(function (x) { return x !== dx; }));
      lsSet('xdgone', xdGone().concat([dx.id])); if (xdIg().indexOf(dx.id) < 0) lsSet('xdig', xdIg().concat([dx.id]));
      console.info('[mock] delete-bot', dx.id, '→', btid);
      return xdResp({ ok: true, dryRun: true, id: dx.id, trashId: btid });
    }
    if (method === 'POST' && path === '/api/extra-dirs') {
      if (!body || typeof body.path !== 'string') fail(400, 'ต้องใส่ที่อยู่โฟลเดอร์');
      var pth = body.path.trim().replace(/^"|"$/g, '').replace(/\\+$/, '').replace(/^%LOCALAPPDATA%/i, LAD);
      if (!/^[a-z]:\\[^\\]/i.test(pth)) fail(400, 'ที่อยู่โฟลเดอร์ไม่ถูกต้อง (ต้องเป็นแบบ C:\\...\\ชื่อโฟลเดอร์ บนเครื่องนี้)');
      if (/\\(Google\\Chrome|Microsoft\\Edge)\\User Data$/i.test(pth)) fail(400, 'นี่คือโฟลเดอร์หลักของ Chrome/Edge (หรือของ WCR Hub) — มีในรายการอยู่แล้ว ไม่ต้องเพิ่ม');
      var bd2 = BOT_DIRS.filter(function (b) { return b.path.toLowerCase() === pth.toLowerCase(); })[0];
      if (!bd2) fail(400, 'ไม่พบโฟลเดอร์นี้ (mock รู้จักเฉพาะโฟลเดอร์ที่ค้นหาเจอ)');
      var xl = xdList();
      if (xdGone().indexOf(bd2.id) >= 0) fail(400, 'ไม่พบโฟลเดอร์นี้ (อยู่ในถังขยะ — กู้คืนจาก ⚙ → ถังขยะ)');
      if (xl.some(function (x) { return x.id === bd2.id; })) fail(409, 'เพิ่มโฟลเดอร์นี้ไว้แล้ว');
      if (xl.length >= 20) fail(400, 'เพิ่มได้สูงสุด 20 โฟลเดอร์');
      var xb = body.browser == null ? (/edge/i.test(pth) ? 'edge' : 'chrome') : body.browser;
      if (xb !== 'chrome' && xb !== 'edge') fail(400, 'browser ต้องเป็น chrome หรือ edge');
      xl.push({ id: bd2.id, label: typeof body.label === 'string' && body.label.trim() ? body.label.trim().slice(0, 40) : bd2.label, browser: xb }); lsSet('xd', xl);
      lsSet('xdig', xdIg().filter(function (i) { return i !== bd2.id; }));
      return xdResp({ ok: true, id: bd2.id });
    }
    if ((m = /^\/api\/extra-dirs\/([^/]*)$/.exec(path))) {
      var xid = decodeURIComponent(m[1]), xl2 = xdList(), xi = xl2.filter(function (x) { return x.id === xid; })[0];
      if (!/^[0-9a-f]{10}$/.test(xid)) fail(400, 'id ไม่ถูกต้อง');
      if (!xi) fail(404, 'ไม่พบโฟลเดอร์นี้ในรายการ');
      if (method === 'DELETE') { lsSet('xd', xl2.filter(function (x) { return x !== xi; })); if (xdIg().indexOf(xid) < 0) lsSet('xdig', xdIg().concat([xid])); return xdResp({ ok: true }); }
      if (method === 'PUT') {
        if (body.label != null && (typeof body.label !== 'string' || !body.label.trim() || body.label.trim().length > 40)) fail(400, 'ชื่อเรียกต้องยาว 1–40 ตัว');
        if (body.browser != null && body.browser !== 'chrome' && body.browser !== 'edge') fail(400, 'browser ต้องเป็น chrome หรือ edge');
        if (body.label != null) xi.label = body.label.trim();
        if (body.browser != null) xi.browser = body.browser;
        lsSet('xd', xl2); return xdResp({ ok: true });
      }
    }
    if (method === 'PUT' && path === '/api/data') {
      if (!body || typeof body !== 'object') fail(400, 'ข้อมูลไม่ถูกต้อง');
      var pr = body.profiles || {};
      Object.keys(pr).forEach(function (k) {
        var a = pr[k] && pr[k].alias;
        if (a != null && (typeof a !== 'string' || a.length > 80)) fail(400, 'ชื่อที่แสดง (alias) ต้องเป็นข้อความไม่เกิน 80 ตัว หรือ null');
      });
      lsSet('data', body); return { ok: true };
    }
    if (method === 'PUT' && path === '/api/settings') { lsSet('settings', body || {}); return { ok: true }; }
    if ((m = /^\/api\/themes\/([^/]+)$/.exec(path))) {
      var id = decodeURIComponent(m[1]);
      if (!/^[a-z0-9-]{1,40}$/.test(id)) fail(400, 'id ธีมไม่ถูกต้อง');
      if (BUILTIN_IDS.indexOf(id) >= 0) fail(400, 'ธีมติดเครื่องแก้/ลบไม่ได้');
      var list = userThemes().filter(function (t) { return t.id !== id; });
      if (method === 'PUT') { var t = clone(body); t.id = id; delete t.builtin; list.push(t); lsSet('themes', list); return { ok: true }; }
      if (method === 'DELETE') { lsSet('themes', list); return { ok: true }; }
    }
    if ((m = /^\/api\/store\/([^/]+)$/.exec(path))) {
      var aid = decodeURIComponent(m[1]);
      if (!/^[a-z0-9-]{1,40}$/.test(aid)) fail(400, 'appId ไม่ถูกต้อง');
      if (method === 'GET') return lsGet('store.' + aid, null);
      if (method === 'PUT') { lsSet('store.' + aid, body); return { ok: true }; }
    }
    fail(404, 'ไม่มี ' + method + ' ' + path);
  }

  window.__hubMock = {
    handle: function (method, path, body) {
      return new Promise(function (res, rej) {
        var run = function () { try { res(clone(route(method, path, body))); } catch (e) { rej(e); } };
        var lat = LAT;   // ค้นหาโฟลเดอร์บอท = pending แล้วถามซ้ำ (แบบ server จริง)
        if (lat) setTimeout(run, lat); else Promise.resolve().then(run);
      });
    }
  };
})();
