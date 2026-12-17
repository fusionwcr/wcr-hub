/* WCR Hub — API client (window.hub)
 * หน้าหลักใช้ตรงๆ · แอปใน iframe ได้ตัวเดียวกันผ่าน /web/hub-bridge.js (window.hub = parent.hub)
 * ?mock=1 → ใช้ API ปลอมใน /web/mock-api.js (ไม่ต้องมี server)
 */
(function () {
  'use strict';
  var qs = new URLSearchParams(location.search);
  var MOCK = qs.get('mock') === '1';
  var TK = 'wcrhub.t';

  /* token: มาใน ?t= ครั้งแรก → เก็บในหน่วยความจำ (+ sessionStorage เผื่อหน้ารีโหลด) แล้วลบออกจาก URL */
  var token = qs.get('t') || '';
  try { if (token) sessionStorage.setItem(TK, token); else token = sessionStorage.getItem(TK) || ''; } catch (e) {}
  if (qs.has('t')) {
    qs.delete('t');
    var rest = qs.toString();
    history.replaceState(history.state, '', location.pathname + (rest ? '?' + rest : '') + location.hash);
  }

  /* ?host=1 = จำลอง WebView2 host (เทสโหมดหน้าต่างลอยในเบราว์เซอร์ธรรมดา) · ข้อความที่ส่งถึง host ไปอยู่ใน console + window.__hostLog */
  if (qs.get('host') === '1' && !(window.chrome && window.chrome.webview)) {
    var fl = [];
    window.__hostLog = [];
    window.chrome = window.chrome || {};
    window.chrome.webview = {
      fake: true,
      postMessage: function (m) { window.__hostLog.push(m); console.log('[host] <-', JSON.stringify(m)); },
      addEventListener: function (t, fn) { if (t === 'message') fl.push(fn); },
      removeEventListener: function (t, fn) { var i = fl.indexOf(fn); if (i >= 0) fl.splice(i, 1); },
      _send: function (data) { fl.slice().forEach(function (fn) { fn({ data: data }); }); }   // เทส: จำลอง host ส่ง {event:...}
    };
  }
  var HOST = !!(window.chrome && window.chrome.webview);

  var perf = { start: performance.now() };
  document.addEventListener('DOMContentLoaded', function () { perf.dcl = performance.now(); });

  var mockP = null;
  function loadMock() {
    return mockP || (mockP = new Promise(function (res, rej) {
      var s = document.createElement('script');
      s.src = '/web/mock-api.js';
      s.onload = function () { window.__hubMock ? res(window.__hubMock) : rej(new Error('mock-api.js ไม่มี __hubMock')); };
      s.onerror = function () { rej(new Error('โหลด mock-api.js ไม่ได้')); };
      document.head.appendChild(s);
    }));
  }

  function api(method, path, body, opt) {
    if (MOCK) {
      return loadMock().then(function (m) {
        return m.handle(method, path, body === undefined ? undefined : JSON.parse(JSON.stringify(body)));
      });
    }
    var init = { method: method, headers: { 'X-Hub-Token': token }, cache: 'no-store' };
    if (opt && opt.keepalive) init.keepalive = true;
    if (body !== undefined) {
      init.headers['Content-Type'] = 'application/json; charset=utf-8';
      init.body = JSON.stringify(body);
    }
    return fetch(path, init).then(function (r) {
      return r.text().then(function (txt) {
        var j = null;
        if (txt) { try { j = JSON.parse(txt); } catch (e) { j = null; } }
        if (!r.ok) {
          var err = new Error((j && j.error) || ('HTTP ' + r.status));
          err.status = r.status;
          throw err;
        }
        return j;
      });
    });
  }

  /* ---------- event bus ---------- */
  var L = {};
  function on(ev, fn) {
    (L[ev] || (L[ev] = [])).push(fn);
    return function () { off(ev, fn); };
  }
  function off(ev, fn) {
    var a = L[ev]; if (!a) return;
    var i = a.indexOf(fn); if (i >= 0) a.splice(i, 1);
  }
  function emit(ev, data) {
    var a = (L[ev] || []).slice();
    for (var i = 0; i < a.length; i++) {
      try { a[i](data); } catch (e) { off(ev, a[i]); console.warn('hub listener error (ถอดออก):', ev, e); }
    }
  }

  var themeVars = {};
  var themeId = '';

  var hub = {
    mock: MOCK,
    host: HOST,
    perf: perf,
    api: api,
    on: on,
    off: off,
    emit: emit,
    boot: function () { return api('GET', '/api/boot'); },

    /* ---- สำหรับแอป ---- */
    profiles: function () {
      if (hub._profiles) return Promise.resolve(hub._profiles());
      return api('GET', '/api/profiles').then(function (r) { return (r && r.profiles) || []; });
    },
    open: function (key, withUrls) {
      if (withUrls === undefined) withUrls = true;
      if (hub._open) return hub._open(key, withUrls);
      return Promise.reject(new Error('hub ยังไม่พร้อม'));
    },
    store: {
      get: function (appId) { return api('GET', '/api/store/' + encodeURIComponent(appId)); },
      set: function (appId, data) { return api('PUT', '/api/store/' + encodeURIComponent(appId), data === undefined ? null : data); }
    },
    themeVars: function () { var o = {}; for (var k in themeVars) o[k] = themeVars[k]; return o; },
    themeId: function () { return themeId; },

    /* ---- ใช้ภายในหน้าหลัก ---- */
    _setTheme: function (id, vars) { themeId = id; themeVars = vars; emit('theme', hub.themeVars()); },
    /* ส่งคำสั่งถึง host (.exe): hide · drag · size{w,h} · quit · autostart{on} · pin{on} */
    hostPost: function (msg) { if (HOST) { try { window.chrome.webview.postMessage(msg); } catch (e) {} } },
    _startSession: function () {
      if (hub._pingT || HOST) return; // โหมด host: server ไม่ปิดตัวเพราะขาด ping
      // ping อาจพ่วง botNotice (server เพิ่มบอทใหม่อัตโนมัติ · DESIGN §21) → ส่งให้หน้าหลัก
      hub._pingT = setInterval(function () { api('GET', '/api/ping').then(function (r) { if (r && r.botNotice && hub._onBotNotice) hub._onBotNotice(r.botNotice); }, function () {}); }, 30000);
    }
  };

  /* ปิดหน้าต่าง → ให้หน้าเว็บ flush ข้อมูลก่อน แล้วบอก server ให้ดับ (sendBeacon ใส่ header ไม่ได้ → token ใน body) */
  window.addEventListener('pagehide', function () {
    emit('pagehide');
    if (!MOCK && !HOST && token && navigator.sendBeacon) {
      try { navigator.sendBeacon('/api/bye', 't=' + token); } catch (e) {}
    }
  });

  /* host → หน้าเว็บ: {event:'shown'|'hidden'|'state', ...} → hub.emit('host:shown') ฯลฯ */
  if (HOST) {
    window.chrome.webview.addEventListener('message', function (e) {
      var d = e && e.data;
      if (typeof d === 'string') { try { d = JSON.parse(d); } catch (x) { d = null; } }
      if (d && typeof d.event === 'string') emit('host:' + d.event, d);
    });
  }
  window.hub = hub;
})();
