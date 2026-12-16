/* WCR Hub — สะพานสำหรับแอปใน iframe
 * ใส่ <script src="/web/hub-bridge.js"></script> ใน <head> ของแอป แล้วได้:
 *   hub.profiles() · hub.open(key, withUrls=true) · hub.store.get(appId) / hub.store.set(appId, data) · hub.on('theme', fn)
 *   + ตัวแปรธีม CSS (--win --ink --accent … --radius) บน :root ของแอป เปลี่ยนตามเองเมื่อสลับธีม
 * เปิดไฟล์แอปตรงๆ (ไม่อยู่ใน WCR Hub) → ไม่ตั้ง window.hub ให้แอปใช้ตัวสำรองของตัวเอง
 */
(function () {
  'use strict';
  var P = null;
  try { if (window.parent !== window && window.parent.hub) P = window.parent.hub; } catch (e) { P = null; }
  if (!P) return;
  window.hub = P;

  var root = document.documentElement;
  var applied = {};
  function apply(vars) {
    if (!vars) return;
    for (var k in vars) {
      if (applied[k] !== vars[k]) { root.style.setProperty(k, vars[k]); applied[k] = vars[k]; }
    }
    if (vars['--scheme']) root.style.colorScheme = vars['--scheme'];
  }
  apply(P.themeVars());
  var off = P.on('theme', apply);
  window.addEventListener('pagehide', function (e) { if (!e.persisted && off) { off(); off = null; } });
})();
