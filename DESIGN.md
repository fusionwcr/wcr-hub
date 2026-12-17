# WCR Hub — DESIGN (สเปกกลาง · ทุก agent ต้องยึดไฟล์นี้)

> หน้าตาอ้างอิง: `web/index.html?mock=1` (ม็อคอัพ v3 ต้นฉบับอยู่นอก repo · ใช้หน้า mock แทน — ทุกฟีเจอร์/สี/ธีม/ข้อความ UI ให้ยึดตามนี้)
> แผน+คำตัดสิน: `PLAN.md` · ภาษาใน UI = ไทย · UI ต้อง **คลีน ไม่รก** (ไอคอน+tooltip, ตัวหนังสือน้อย)
> **ความเร็ว/ความเบาสำคัญที่สุด** — กระตุกนิดเดียวทีมเลิกใช้

## 1. ภาพรวม
- ชื่อโปรแกรม **WCR Hub** (`<title>WCR Hub</title>`) · สกิลสำหรับต่อยอด: `/wcr-hub`
- กดช็อตคัท → `server/hub.ps1` (PowerShell 5.1) เปิด HTTP server เล็กบน `127.0.0.1:<พอร์ตสุ่ม>` → สั่ง **Edge `--app=`** เปิดหน้าต่างแอป → หน้าเว็บคุยกับ server ผ่าน `/api/*`
- ปิดหน้าต่าง → server ดับเอง (ไม่ค้างเบื้องหลัง · ไม่ autostart)

## 2. โครงไฟล์
ต้นฉบับ (`pc-tuning/chrome-hub/`) = โครงเดียวกับโฟลเดอร์ `app\` ตอนติดตั้ง
```
server/hub.ps1            ← 2a  launcher + HTTP server (ไฟล์เดียว)
web/index.html            ← 2b  หน้าหลัก
web/app.css  web/app.js   ← 2b
web/hub.js                ← 2b  API client (window.hub) — หน้าหลักใช้
web/hub-bridge.js         ← 2b  ให้แอปใน iframe ใช้ (window.hub = parent.hub + ซิงก์ธีม)
web/mock-api.js           ← 2b  API ปลอม (เปิดด้วย ?mock=1) ไว้เทส UI โดยไม่มี server
themes/<id>.json          ← 2c  ธีมติดเครื่อง 6 ไฟล์
themes/deco/<name>.svg    ← 2c  ลายตกแต่ง leaf / paw / shuriken
apps/kanban/app.json      ← 2c
apps/kanban/index.html    ← 2c  (+ .js/.css ในโฟลเดอร์เดียวกันได้)
install/install.ps1       ← 2d
brand/logo.svg  brand/wcr-hub.ico  brand/options/*   ← 2e
```
ตอนติดตั้ง:
```
%LOCALAPPDATA%\WCR-Hub\app\    ← แทนที่ทั้งหมดทุกครั้งที่อัปเดต (server web themes apps brand)
%LOCALAPPDATA%\WCR-Hub\data\   ← ข้อมูลผู้ใช้ ห้ามทับ/ห้ามลบตอนอัปเดต
    profiles.json   settings.json   cache.json   run.json   extra-dirs.json (§21)
    themes\<id>.json   themes\deco\*.svg      ← ธีมที่ผู้ใช้สร้าง
    apps\<id>\...                             ← แอปที่ผู้ใช้/ทีมทำเอง
    store\<appId>.json                        ← ข้อมูลของแต่ละแอป (เช่น kanban)
    edge\                                      ← user-data-dir ของหน้าต่าง Edge (แยกจาก Edge จริงของผู้ใช้)
```
ไฟล์ .ps1 ทุกไฟล์ที่มีภาษาไทย → **UTF-8 with BOM** · ไฟล์ web/json → UTF-8 ไม่มี BOM

## 3. hub.ps1 — พารามิเตอร์ + วงจรชีวิต
```
hub.ps1 [-AppRoot <dir>] [-DataRoot <dir>] [-NoBrowser] [-Port <n>]
  AppRoot  ค่าเริ่ม = โฟลเดอร์แม่ของ server\ (ใช้ได้ทั้งในต้นฉบับและตอนติดตั้ง)
  DataRoot ค่าเริ่ม = %LOCALAPPDATA%\WCR-Hub\data (สร้างถ้าไม่มี)
  NoBrowser = ไม่เปิด Edge · พิมพ์ `URL=http://127.0.0.1:<port>/?t=<token>` บรรทัดเดียวลง stdout แล้วรันค้าง (ไว้เทส)
```
1. **single instance:** อ่าน `data\run.json` {pid,port,token} → ถ้า pid ยังอยู่และเป็น powershell → `(New-Object -ComObject WScript.Shell).AppActivate('WCR Hub')` แล้วจบทันที
2. หาพอร์ตว่าง (TcpListener 127.0.0.1:0 → อ่านพอร์ต → ปิด) · token = 32 ไบต์สุ่ม (RNGCryptoServiceProvider) เป็น hex
3. เปิด `System.Net.HttpListener` prefix `http://127.0.0.1:<port>/` — **ถ้า non-admin โดน Access denied** ให้ลอง `http://localhost:<port>/` · ยังไม่ได้ → เปลี่ยนเป็น TcpListener + HTTP/1.1 ขั้นต่ำเอง (รายงานว่าใช้ทางไหน)
4. เขียน `run.json` แล้วเปิด Edge:
   `msedge.exe --app="http://127.0.0.1:<port>/?t=<token>" --user-data-dir="<DataRoot>\edge" --no-first-run --no-default-browser-check --disable-extensions --disable-sync --window-size=1120,760`
   (หา msedge.exe: `${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe` แล้ว `$env:ProgramFiles\...`)
5. วนรับ request แบบ **ไม่กิน CPU ตอนว่าง**: `BeginGetContext` + `AsyncWaitHandle.WaitOne(1000)` · ระหว่างรอทุก ~1 วิ เช็คเงื่อนไขปิด
6. **เงื่อนไขปิด** (อันไหนเกิดก่อน): ได้ `POST /api/bye` (sendBeacon ตอนปิดหน้าต่าง) · process เบราว์เซอร์หลักของ user-data-dir นั้นจบ (หา pid ครั้งเดียวหลังเปิด ~2 วิ ด้วย CIM: msedge.exe ที่ CommandLine มี `--user-data-dir="<DataRoot>\edge"` และ **ไม่มี** `--type=`) · ไม่มี `/api/ping` นานเกิน 3 นาที
7. ปิด: หยุด listener · ลบ run.json · exit
- ห้าม `Add-Type` คอมไพล์ C# (ช้า 0.5–1 วิตอนเปิด) ยกเว้นจำเป็นจริง · ใช้ .NET ที่มีอยู่แล้ว
- log สั้นๆ ลง `data\hub.log` (ทับทุกครั้งที่เปิด · ไม่เกิน ~200 บรรทัด)

## 4. ความปลอดภัย (ห้ามหย่อน)
- ฟังเฉพาะ 127.0.0.1 · ทุก `/api/*` ต้องมี header `X-Hub-Token: <token>` ตรงเป๊ะ (เทียบแบบ constant-time) ไม่งั้น 403
- เช็ค `Host` header = `127.0.0.1:<port>` หรือ `localhost:<port>` เท่านั้น (กัน DNS rebinding) ไม่งั้น 403
- ถ้ามี `Origin` header ต้องเท่ากับ `http://127.0.0.1:<port>` หรือ `http://localhost:<port>` · **ไม่ตอบ CORS / ไม่รับ OPTIONS** (405)
- `POST /api/open`: `browser` ∈ {chrome, edge} · `dir` ต้องตรงกับ key ใน `profile.info_cache` ของ Local State ของ browser นั้น **ตอนนั้น** (match เป๊ะ) · `urls` สูงสุด 10 ตัว แต่ละตัวต้อง match `^https?://[^\s"]+$` · ไม่ผ่าน = 400 · สร้าง argument เป็น array: `--profile-directory="<dir>"` + `"<url>"` ทีละตัว → `Start-Process -FilePath <exe> -ArgumentList $arr`
- ไฟล์ static: แปลง path → ต้องอยู่ใต้ root ที่อนุญาตหลัง `GetFullPath` (กัน `..`) · ไม่ list directory
- id ของธีม/แอป/store: `^[a-z0-9-]{1,40}$` · body สูงสุด 2 MB · เขียนไฟล์แบบ atomic (เขียน `.tmp` แล้ว `Move-Item -Force` / `[IO.File]::Replace`) + เก็บ `.bak` 1 ชุดสำหรับ profiles.json
- static ไม่ต้องใช้ token (หน้าเว็บ/แอป/ธีมไม่ใช่ความลับ) · token อยู่ใน URL ครั้งแรก → หน้าเว็บเก็บในหน่วยความจำแล้ว `history.replaceState` ลบออกจาก URL

## 5. เส้นทาง static
| URL | ไฟล์ |
|---|---|
| `/` | `app\web\index.html` |
| `/web/*` | `app\web\*` |
| `/brand/*` | `app\brand\*` |
| `/themes/deco/<n>.svg` | `data\themes\deco\` ก่อน แล้ว `app\themes\deco\` |
| `/apps/<id>/*` | `app\apps\<id>\` ก่อน ไม่มีค่อย `data\apps\<id>\` |
Content-Type: html css js json svg png ico woff2 · `Cache-Control: no-cache` · ส่ง gzip ไม่ต้อง (localhost)

## 6. API (JSON UTF-8 ทั้งหมด · error = `{ "error": "ข้อความ" }`)
| Method | Path | ทำอะไร |
|---|---|---|
| GET | `/api/boot` | **ครั้งเดียวตอนเปิด** คืนทุกอย่าง: `{ version, profiles, data, settings, themes, apps }` |
| GET | `/api/profiles` | สแกนโปรไฟล์ใหม่ (ปุ่มรีโหลด) → `{ profiles }` |
| POST | `/api/open` | `{ browser, dir, urls: [] }` → `{ ok: true }` |
| POST | `/api/new-profile` | `{ browser, name, color? }` → `{ ok, key, dir, name, color, mode:"named" }` · `{ browser:"chrome", mode:"picker" }` → `{ ok, mode:"picker" }` · `{ browser }` (แบบเดิม) → `{ ok, key, dir, mode:"plain" }` (ดูข้อ 13, 18) |
| GET | `/api/browser-running?browser=chrome` | `{ browser, running }` (ข้อ 18) |
| POST | `/api/delete-profile` | `{ browser, dir, force? }` → `{ ok, key, trashId, trashPath }` · browser รันอยู่ = 409 `{ error, running:true }` (ข้อ 18) |
| POST | `/api/restore-profile` | `{ trashId }` → `{ ok, key, dir }` (ข้อ 18) |
| GET | `/api/trash` | `{ items:[{ trashId, type:"profile"\|"pw"\|"bot", browser, dir, key, name, deletedAt, expiresAt, count?, path? }] }` ใหม่สุดก่อน |
| PUT | `/api/data` | บันทึก profiles.json ทั้งก้อน (schema ข้อ 7) → `{ ok }` |
| PUT | `/api/settings` | บันทึก settings.json → `{ ok }` |
| PUT | `/api/themes/<id>` | บันทึกธีมผู้ใช้ลง `data\themes\<id>.json` (id ห้ามชนธีมติดเครื่อง) |
| DELETE | `/api/themes/<id>` | ลบธีมผู้ใช้ (ธีมติดเครื่องลบไม่ได้ → 400) |
| GET/PUT | `/api/store/<appId>` | ข้อมูลของแอป (ไม่มีไฟล์ → `null`) |
| GET | `/api/passwords` | จำนวนรหัสที่เซฟต่อโปรไฟล์ `{ items:{ "chrome\|Profile 4":{ count, accounts } }, scannedAt, pending, unavailable? }` (ข้อ 19) |
| GET | `/api/passwords?key=<key>` | รายการ `{ key, items:[{ site, realm, username, lastUsed, timesUsed, store, sync }] }` เรียงตามเว็บ · ไม่มีรหัสผ่าน (ข้อ 19, 20) |
| POST | `/api/delete-passwords` | `{ browser, dir, items:[{ realm, username }] }` หรือ `{ browser, dir, all:true }` → `{ ok, key, deleted, trashId, count, accounts, synced }` · browser รันอยู่ = 409 (ข้อ 20) |
| POST | `/api/restore-passwords` | `{ trashId }` (`pw-…`) → `{ ok, key, restored, mode:"file"\|"merge", count, accounts }` (ข้อ 20) |
| GET/POST | `/api/extra-dirs` | โฟลเดอร์บอท: GET `{ items, auto, ignored }` · POST `{ path, browser?, label? }` → `{ ok, id, items, auto, ignored }` (ข้อ 21) |
| PUT/DELETE | `/api/extra-dirs/<id>` | `{ label?, browser? }` → `{ ok, items, auto, ignored }` · DELETE = เอาออกจากรายการ + จดลงรายการข้าม (ไม่แตะโฟลเดอร์) (ข้อ 21) |
| GET | `/api/extra-dirs/suggest[?fresh=1]` | ผลค้นเบื้องหลังล่าสุด → `{ pending:false, sug:{ items, scanned, candidates, ms, truncated, at }, items, auto, ignored }` · ยังไม่มี/fresh เก่ากว่า 10 วิ = เริ่มค้น → `{ pending:true, … }` (ข้อ 21) |
| PUT | `/api/extra-dirs/auto` | `{ on: bool }` เพิ่มบอทใหม่อัตโนมัติ → `{ ok, items, auto, ignored }` (ข้อ 21) |
| POST | `/api/delete-bot` | `{ id }` → ย้ายโฟลเดอร์บอททั้งก้อนลงถังขยะ `{ ok, id, trashId, items, auto, ignored }` · เปิดอยู่ = 409 `{ running:true }` (ข้อ 21) |
| GET | `/api/ping` | `{ ok, botNotice? }` (หน้าเว็บเรียกทุก 30 วิ · โหมด host ไม่เรียก) |
| POST | `/api/bye` | ปิด server (รับจาก sendBeacon — **sendBeacon ใส่ header ไม่ได้** → ให้ส่ง token ใน body `t=<token>` แบบ text/plain แทน และ server รับเฉพาะ path นี้แบบนี้) |

**Profile object** (จาก /api/boot, /api/profiles):
```json
{ "key": "chrome|Profile 4", "browser": "chrome", "dir": "Profile 4",
  "name": "Claude 01", "color": "#b45309",
  "lastUsed": 1797315436280, "autoEmails": ["ai.team01@example.com","marketing@example.com"],
  "gaiaName": "Media Team" }
```
- อ่านจาก `%LOCALAPPDATA%\Google\Chrome\User Data\Local State` และ `%LOCALAPPDATA%\Microsoft\Edge\User Data\Local State` → `profile.info_cache`
- `lastUsed` = `active_time` (วินาที float) × 1000 · ไม่มี = 0
- `color` = `profile_highlight_color` (int ARGB มีเครื่องหมาย → เอา RGB) ถ้าไม่มีใช้ `default_avatar_fill_color` ถ้าไม่มีอีก = สีจาก hash ชื่อ (ชุดสีสวยๆ ~12 สี)
- `autoEmails` = `user_name` (ถ้ามี) + อีเมลใน `account_info[].email` ของไฟล์ `<User Data>\<dir>\Preferences` — **ห้าม ConvertFrom-Json ไฟล์ Preferences ทั้งก้อน (ใหญ่ ช้า)** · ให้หา `"account_info":[` แล้วตัดถึง `]` ที่ปิดคู่ แล้ว regex `"email":"([^"]+)"` · แคชผลใน `data\cache.json` คีย์ด้วย path+LastWriteTimeUtc → เปิดครั้งถัดไปไม่ต้องอ่านซ้ำถ้าไฟล์ไม่เปลี่ยน
- browser ไหนไม่ได้ติดตั้ง/ไม่มี Local State → ข้ามเงียบๆ
- โปรไฟล์จากโฟลเดอร์บอท (ข้อ 21): `key = "chrome@<id>|Default"` · `browser` = browser ที่เปิด · มี `src: { id, label }` · boot มี `extraDirs` เพิ่ม

**themes** (ใน boot) = array ของธีมติดเครื่อง (`app\themes\*.json`, `builtin:true`) + ธีมผู้ใช้ (`data\themes\*.json`, `builtin:false`)
**apps** (ใน boot) = array `{ id, name, icon, order, builtin }` จาก `app\apps\*\app.json` + `data\apps\*\app.json` เรียงตาม order

## 7. ไฟล์ข้อมูล
`data\profiles.json`
```json
{ "version": 2,
  "profiles": { "chrome|Profile 4": { "emails": null, "tags": ["Claude"], "urls": ["https://claude.ai"], "star": true } },
  "tags": { "Claude": { "color": "#c2410c" }, "TikTok": { "color": "#db2777" } } }
```
- `emails: null` = ใช้ autoEmails · array (แม้ว่าง) = ผู้ใช้ตั้งเอง
- `tags` = ทะเบียนแท็ก (มีแท็กที่ยังไม่มีโปรไฟล์ใช้ได้) · แท็กใน profile ที่ไม่อยู่ในทะเบียน → UI เติมสีจาก hash
- **สีแท็กตามช่องทาง (2026-12-16):** `CHANNELS` ใน `web/app.js` (ที่เดียว · เพิ่มช่องทางได้ที่นั่น) = ชื่อช่องทาง → สีแบรนด์ + ชื่อเรียกอื่น/ไทย (TikTok · Shopee · LINE · ไลน์ ฯลฯ · ไม่สนตัวพิมพ์) · ลำดับสี: `tags[name].color` ที่ตั้งไว้ → สีช่องทาง → hash · สร้างแท็กใหม่ที่ชื่อตรงช่องทาง = เก็บสีแบรนด์ลงทะเบียน · พิมพ์ในช่องแท็กแล้วเสนอช่องทางที่ตรง (ช่องว่าง = ไม่เสนอ) · พิมพ์ชื่อไทย/alias แล้วสร้าง → ใช้ชื่อมาตรฐาน (ไลน์ → LINE) · จัดการแท็ก: ปุ่มจานสีตอนชี้แถว "ใช้สีของช่องทาง" (เฉพาะแถวที่สีต่างจากแบรนด์) · สีมืด/สว่างจัดที่กลืนพื้นธีม แสดงผสม `--ink` (ค่าที่เก็บยังเป็นสีแบรนด์)
`data\settings.json` = `{ "theme": "light", "sort": "last", "sortDir": -1, "starsFirst": true, "browser": "all", "view": "list" }`
`profiles.json` ยังมี `"groups": [...]` และโปรไฟล์มี `"group"` — ดูข้อ 12
ไฟล์ไม่มี/พัง → ใช้ค่าเริ่มต้น (profiles.json พัง → ลองอ่าน `.bak`)

## 8. ธีม (`themes/<id>.json`)
```json
{ "id": "forest", "name": "ต้นไม้ · ป่า", "radius": 14, "tagStrength": 90, "decoration": "leaf",
  "colors": { "win":"", "surface":"", "sunken":"", "input":"", "ink":"", "ink2":"", "ink3":"",
              "line":"", "line2":"", "accent":"", "accent-ink":"", "hover":"", "sel":"", "star":"" } }
```
- ค่าสีทั้ง 6 ธีม เอาจาก `THEMES` ในม็อคอัพตรงๆ · `decoration` = ชื่อไฟล์ใน `themes/deco/` (ไม่มี = null)
- UI ใส่ลาย deco ด้วย `<img src="/themes/deco/<n>.svg">` เท่านั้น (ห้าม innerHTML ของ SVG จากไฟล์ — กันสคริปต์ในไฟล์ธีม)
- ธีมเริ่มต้น = `light`

## 9. แอป (แท็บ)
- `apps/<id>/app.json` = `{ "id": "kanban", "name": "To-do", "icon": "✅", "order": 10 }`
- แท็บแรกเสมอ = "สารบัญ" (ในตัว) · แท็บแอปเรียงตาม order · ปุ่ม `＋` = หน้าแนะนำวิธีเพิ่มแอป (ตามม็อคอัพ แต่ชื่อคำสั่งเป็น `/wcr-hub`)
- แอปโหลดใน `<iframe src="/apps/<id>/index.html">` **ตอนกดแท็บครั้งแรกเท่านั้น** (lazy) แล้วเก็บไว้ไม่โหลดซ้ำ
- แอปใส่ `<script src="/web/hub-bridge.js"></script>` แล้วได้:
  - `hub.profiles()` → Promise<array ของ profile ที่รวมข้อมูลผู้ใช้แล้ว `{key,browser,dir,name,color,emails,tags,urls,star,lastUsed}`>
  - `hub.open(key, withUrls = true)` → เปิดโปรไฟล์ (+ลิงก์ประจำ)
  - `hub.store.get(appId)` / `hub.store.set(appId, data)` → Promise
  - ตัวแปรธีม CSS (`--win --ink --accent ...` ทั้งชุด + `--radius`) ถูกตั้งบน `:root` ของ iframe อัตโนมัติ และเปลี่ยนตามเมื่อสลับธีม
  - `hub.on('theme', fn)`
- แอปห้ามดึงเน็ตวนตลอดเวลา / ห้าม setInterval ถี่กว่า 30 วิ

## 10. หน้าบ้าน — กติกาความเร็ว (บังคับ)
- ไม่มี library ภายนอก · ไม่มีฟอนต์จากเน็ต (ใช้ Segoe UI Variable / Leelawadee UI) · ไม่มี build step
- เปิดหน้า: เรียก `/api/boot` ครั้งเดียว → render ทันที · เป้า: หน้าโผล่ครบ < 150 ms หลัง HTML โหลด
- พิมพ์ค้นหา: render เฉพาะ `<tbody>` (ห้าม rebuild combo/ส่วนอื่นทุก keystroke) · ใช้ `requestAnimationFrame` รวมการ render · เป้า < 16 ms ที่ 200 โปรไฟล์
- combo box สร้างเนื้อหาตอน**เปิด**เท่านั้น
- **ห้าม** `backdrop-filter` · ห้าม `transition` บน `*` ทั้งหน้า (ใส่เฉพาะ element ที่ต้องการ) · animation สั้น (≤150 ms) ใช้ transform/opacity เท่านั้น
- บันทึกข้อมูล: debounce 400 ms แล้ว `PUT /api/data` ทั้งก้อน (ไฟล์เล็ก)
- ping ทุก 30 วิ (โหมด host ไม่ ping) · ถามครั้งเดียว (ไม่วน) หลังเปิดหน้า 24 วิ / หลังกด 🔄 7 วิ / หลังเปิดสวิตช์บอท 6 วิ เพื่อรับ `botNotice` (§21) · `pagehide` → `navigator.sendBeacon('/api/bye', 't='+token)`
- คีย์ลัดตามม็อคอัพ: ↑↓ · Enter · Shift+Enter · F2 · Ctrl+D · F5 · Ctrl+K · Esc
- ทุกฟีเจอร์ในม็อคอัพ v3 + จัดการแท็ก + มุม ✳ Claude (คำสั่ง `/wcr-hub`) ต้องอยู่ครบ

## 11. ตัวติดตั้ง `install/install.ps1`
```
install.ps1 [-Source <โฟลเดอร์ต้นฉบับ>] [-Uninstall] [-RemoveData] [-NoShortcut]
```
- Source ค่าเริ่ม = โฟลเดอร์แม่ของ `install\` · ไม่ต้องใช้ Admin
- ติดตั้ง/อัปเดต: ถ้า hub กำลังรันอยู่ (run.json + pid) → ปิดก่อน (`/api/bye` หรือ Stop-Process เฉพาะ pid นั้น) · คัดลอก `server web themes apps brand` ไป `app\` (ลบ `app\` เดิมทิ้งก่อน — **เฉพาะ app\ เท่านั้น**) · สร้าง `data\` ถ้ายังไม่มี · **ห้ามแตะไฟล์ใน data\ ที่มีอยู่แล้ว**
- ย้ายข้อมูลจากสารบัญตัวเก่า: ถ้า `data\profiles.json` ยังไม่มี และมี `%LOCALAPPDATA%\chrome-hub\profiles.json` (รูปแบบเก่า: `{ "Profile 1": { "email": "a, b", "tags": "Claude", "url": "https://x https://y" } }`) → แปลงเป็น v2: key `chrome|<dir>` · emails แยกด้วย `,` (ว่าง = null) · tags แยกด้วย `,` (แท็กมีเว้นวรรคได้ เช่น "Shopee Affiliate") · urls แยกด้วยช่องว่าง · **ไม่แก้/ไม่ลบไฟล์เก่า**
- (2026-12-17) คัดลอก `CLAUDE.md` + `DESIGN.md` ไป `app\docs\` · ลงสกิล `skill\wcr-hub\SKILL.md` → `%USERPROFILE%\.claude\skills\wcr-hub\` เฉพาะเครื่องที่มีโฟลเดอร์ `.claude` (`-NoSkill` ข้าม · `-SkillDir` ไว้เทส) · ถอนแล้วลบสกิลเฉพาะไฟล์ที่มีคำว่า `fusionwcr/wcr-hub` · ลงเสร็จเปิดหน้าต่างให้เห็นเลย (หลังถามนโยบายรหัสผ่าน)
- ช็อตคัท `WCR Hub.lnk` ที่ Start Menu (`[Environment]::GetFolderPath('Programs')`) + Desktop (`GetFolderPath('Desktop')` — บางเครื่อง Desktop อยู่ใน path ภาษาไทย เช่น `...\OneDrive\เดสก์ท็อป` → WScript.Shell เซฟตรงไม่ได้ ต้องเซฟที่ temp ชื่ออังกฤษแล้ว `Copy-Item -LiteralPath` ไป)
  - Target `%WINDIR%\System32\conhost.exe` · Args `--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "<app>\server\hub.ps1"` · Icon `<app>\brand\wcr-hub.ico`
- ถอน: ลบช็อตคัท 2 อัน + `app\` · เก็บ `data\` ไว้ เว้นแต่ `-RemoveData`
- จบแล้วพิมพ์สรุปสั้น (ติดตั้งที่ไหน · ย้ายข้อมูลเก่ากี่โปรไฟล์ · ช็อตคัทอยู่ไหน)
- **ไม่แตะ** ของสารบัญตัวเก่า (`%LOCALAPPDATA%\chrome-hub\`, ช็อตคัท "Chrome สารบัญ") — ตัวหลักจะจัดการเองหลังฟิวส์ตกลง

## 12. กลุ่ม (Tree view) — ฟีเจอร์เพิ่ม (ไม่มีในม็อคอัพ ออกแบบให้เข้าสไตล์ม็อคอัพ)
- ข้อมูลใน `profiles.json`: `"groups": [ { "id": "g-ab12", "name": "ร้านค้า", "parent": null, "collapsed": false, "color": "#2563eb" } ]` · ในโปรไฟล์: `"group": "g-ab12"` (null = ไม่มีกลุ่ม) · id = `g-` + สุ่ม 6 ตัว · ซ้อนกลุ่มได้ (parent) **ห้ามวนลูป**
- ปุ่มสลับมุมมอง (ไอคอน ☰ รายการ / 🌳 ต้นไม้ · tooltip) ข้าง combo เรียง · จำค่าใน settings `"view": "list" | "tree"`
- มุมมองต้นไม้: แถวกลุ่ม = ▸/▾ + ไอคอนโฟลเดอร์สีกลุ่ม + ชื่อ + จำนวน · โปรไฟล์ย่อหน้าตามความลึก (16 px/ชั้น) · คอลัมน์อื่นเหมือนเดิม · ท้ายสุดมีกลุ่มเทียม "ไม่มีกลุ่ม" (ลากออกไปวางได้ · ลบ/เปลี่ยนชื่อไม่ได้)
- ชี้เมาส์แถวกลุ่ม → ไอคอน ✎ เปลี่ยนชื่อ (แก้ในแถว) · ＋ กลุ่มย่อย · 🗑 ลบ (ถามยืนยันในแถว · โปรไฟล์ในกลุ่มย้ายไป "ไม่มีกลุ่ม" · กลุ่มย่อยขึ้นไปอยู่ชั้นแม่) · ปุ่ม 📁＋ "กลุ่มใหม่" โผล่ในแถวตัวกรองเฉพาะตอนมุมมองต้นไม้
- **ลากวาง** (HTML5 drag & drop): ลากแถวโปรไฟล์ไปวางบนแถวกลุ่ม = ย้ายเข้ากลุ่ม · วางบน "ไม่มีกลุ่ม" = เอาออก · ลากกลุ่มไปวางบนกลุ่ม = ซ้อน (ห้ามวางกลุ่มลงบนกลุ่มลูกหลานของตัวเอง) · ขณะลากแถวปลายทางไฮไลต์ด้วยสี accent · กลุ่มที่ปิดอยู่ ลากค้างทับ 600 ms → กางออก
- ทางเลือกไม่ต้องลาก: modal ✏️ มีช่อง "กลุ่ม" (combo)
- ค้นหา/กรองในมุมมองต้นไม้: แสดงเฉพาะกลุ่มที่มีผลลัพธ์ (รวมกลุ่มแม่) และกางให้อัตโนมัติระหว่างค้น (ไม่เขียนทับค่า collapsed ที่บันทึก) · การเรียงใช้ภายในแต่ละกลุ่ม · ติดดาวขึ้นบนในแต่ละกลุ่ม
- ↑↓ เดินเฉพาะแถวโปรไฟล์ที่มองเห็น · ← พับกลุ่มของแถวปัจจุบัน · → กาง

## 13. สร้างโปรไฟล์ใหม่ — ฟีเจอร์เพิ่ม
- ปุ่มไอคอน 👤＋ (tooltip "สร้างโปรไฟล์ใหม่") ในแถวแท็บ ข้างปุ่มรีโหลด → popover เล็ก: ปุ่มใหญ่ 2 ปุ่ม **Chrome** / **Edge** (โลโก้ + ชื่อ · ปุ่มของ browser ที่ไม่ได้ติดตั้งให้ disabled) + combo "ใส่กลุ่ม" (ไม่บังคับ)
- `POST /api/new-profile` `{ "browser": "chrome" }` → server หาชื่อโฟลเดอร์ว่าง `Profile N` (N = เลขมากสุดจากทั้ง key ใน info_cache และโฟลเดอร์ `Profile *` บนดิสก์ + 1) → `Start-Process <exe> --profile-directory="Profile N"` (Chrome/Edge สร้างโปรไฟล์ใหม่เองเมื่อโฟลเดอร์ยังไม่มี แล้วเปิดหน้าต่างของโปรไฟล์นั้น) → `{ ok, key, dir }`
- UI: บันทึก group ที่เลือกไว้ให้ key นั้นทันที · toast "เปิดหน้าสร้างโปรไฟล์แล้ว · ตั้งชื่อเสร็จกลับมาที่นี่ได้เลย" · พอหน้าต่าง WCR Hub กลับมา focus → รีโหลดรายชื่อเอง แล้วแถวใหม่กะพริบเขียว
- **รีโหลดอัตโนมัติตอนหน้าต่างได้ focus** (ทุกกรณี ไม่ใช่แค่หลังสร้าง) · ห่างกันอย่างน้อย 5 วิ · server ต้องแคชผลอ่าน Local State ตาม LastWriteTime (ไม่เปลี่ยน = ตอบจากแคชทันที)
- **แก้ 2026-12-16:** ฟิวส์ไม่อยากให้ได้ "คนที่ 1" ทันที → ตั้งชื่อ (+สี) ก่อนสร้าง · ดูข้อ 18
- 2a ต้องทดลองพฤติกรรมจริงด้วย `--user-data-dir` ชั่วคราวใน scratchpad (ห้ามสร้างโปรไฟล์จริงใน Chrome/Edge ของฟิวส์) แล้วรายงานว่าเปิดแล้วเจอหน้าอะไร

## 14. โหมดทดสอบของ server
- `hub.ps1 -DryRun` → `/api/open` และ `/api/new-profile` ไม่เปิดอะไรจริง แค่คืน `{ ok, dryRun: true, exe, args }` และเขียน log (ไว้ให้ agent/ตัวตรวจเทสโดยไม่เปิดโปรไฟล์จริงของฟิวส์)
- `-DryRun` กับข้อ 18: new-profile ไม่สร้างโฟลเดอร์ (คืน `prefs` ที่จะเขียน) · delete/restore ตรวจทุกอย่าง (รวมเช็ค browser รันอยู่) แล้วคืนแผน `{ dryRun, trashId, moveFrom, ... }` ไม่แตะไฟล์ · ล้างถังขยะแค่ log
- **ชี้ server ไปที่ user-data-dir ทดสอบ:** env `WCRHUB_CHROME_USERDATA` / `WCRHUB_EDGE_USERDATA` = โฟลเดอร์ (เช่นใน scratchpad) → อ่าน/เขียน Local State ที่นั่น · เช็ค "รันอยู่" เทียบกับโฟลเดอร์นั้น · **ทุกคำสั่งเปิด browser ใส่ `--user-data-dir="<โฟลเดอร์นั้น>"` ให้อัตโนมัติ** (ไม่มีทางเผลอเปิด/แก้ของจริง) · log บรรทัด `TEST override ...` · ใช้คู่กับ `-DataRoot` ชั่วคราว
- **ค้นโฟลเดอร์บอทในโฟลเดอร์ทดสอบ (§21):** env `WCRHUB_SCAN_ROOT` = โฟลเดอร์ → สแกนใต้โฟลเดอร์นั้นแทน `%LOCALAPPDATA%` · process ที่รันอยู่นับเฉพาะ path ใต้โฟลเดอร์นั้น (ไม่ดึงบอทจริงเข้ามา) · log `TEST override scan root=…`

## 16. โหมดหน้าต่างลอย (Host .exe) — **ทางหลัก** (ฟิวส์เคาะ 2026-12-16 แทนการเปิด Edge --app)
เหตุผล: วัดแล้ว Edge --app แยกตัว = เปิด ~1.5 วิ + RAM ~400 MB ทุกครั้ง · ฟิวส์อยากได้ "โปรแกรมเล็กลอยกลางจอ" · ยอม RAM ค้างราว 150–250 MB แลกกับเด้งทันที
- `host/WcrHub.cs` → ตัวติดตั้งคอมไพล์บนเครื่องผู้ใช้ด้วย `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` (มีในทุก Windows) → `app\host\WcrHub.exe` (ไม่มี Mark-of-the-Web → ไม่ขึ้น SmartScreen) · ไอคอน exe = `brand\wcr-hub.ico` (`/win32icon`)
- ใช้ WebView2 (WinForms) — DLL จาก NuGet `Microsoft.Web.WebView2` เก็บใน `host/lib/`: `Microsoft.Web.WebView2.Core.dll`, `Microsoft.Web.WebView2.WinForms.dll` (net462) + `WebView2Loader.dll` (win-x64) · WebView2 Runtime มีในทุก Win11 อยู่แล้ว
- หน้าต่าง: ไม่มีกรอบ · มุมโค้ง Win11 (DWMWA_WINDOW_CORNER_PREFERENCE) · เงา · ขนาดเริ่ม 980×640 กลางจอที่เมาส์อยู่ · TopMost ระหว่างแสดง · ไม่โชว์ใน taskbar (ShowInTaskbar=false) · user data ของ WebView2 = `data\webview2\`
- **ถาด (NotifyIcon มุมขวาล่าง)** ไอคอนโลโก้ · tooltip "WCR Hub" · คลิกซ้าย = แสดง/ซ่อน · คลิกขวา = เมนู: เปิด WCR Hub · รีโหลดรายชื่อ · ✓ เปิดพร้อม Windows · ออก
- **คีย์ลัดทั้งเครื่อง** `Ctrl+Alt+Space` (RegisterHotKey) แสดง/ซ่อน · ถ้าจองไม่ได้ (ชนโปรแกรมอื่น) → แจ้งบอลลูนครั้งเดียว ใช้ถาดแทน · ตั้งค่าคีย์ใน settings.json `"hotkey"`
- **เปิดพร้อม Windows**: ค่า `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` ชื่อ `WCR Hub` = `"<exe>" --background` · ตัวติดตั้งเปิดให้เป็นค่าเริ่มต้น · สลับได้จากเมนูถาด · `--background` = เริ่มแบบซ่อน โหลดหน้าไว้รอ
- ซ่อนเมื่อ: Esc (ตอนช่องค้นว่างและไม่มี popup/modal) · คลิกนอกหน้าต่าง (Deactivate) เว้นแต่กำลังมี modal/ลาก/แท็บแอปเปิดอยู่ · หลังเปิดโปรไฟล์สำเร็จ
- ตอนซ่อน: `CoreWebView2.MemoryUsageTargetLevel = Low` · ตอนแสดง: `Normal` (ลด RAM ตอนซ่อน)
- single instance: named Mutex · เปิดซ้ำ (กดช็อตคัท) → ส่งสัญญาณให้ตัวแรกแสดงหน้าต่าง (named EventWaitHandle) แล้วจบ
- **server**: host เริ่ม `powershell.exe -NoProfile -ExecutionPolicy Bypass -File app\server\hub.ps1 -NoBrowser -HostPid <pid ของ host>` แบบซ่อนหน้าต่าง · อ่านบรรทัด `URL=...` จาก stdout → `webView.Source = URL` · ออกจากโปรแกรม → ปิด server (ส่ง /api/bye หรือ kill pid ของมัน)
- **hub.ps1 โหมด `-HostPid <n>`**: ไม่เปิด Edge · ไม่ปิดตัวเพราะ bye/ping (bye จาก sendBeacon ไม่มีในโหมดนี้) · ปิดตัวเมื่อ host pid หายไป (เช็คทุก ~2 วิ ใน loop เดิม) หรือได้ `/api/bye` ที่ส่งพร้อม token ใน header
- **สื่อสาร หน้าเว็บ ↔ host** ผ่าน `window.chrome.webview`:
  - หน้าเว็บ → host `postMessage({cmd})`: `hide` · `drag` (mousedown บนแถบแท็บ/พื้นที่ว่าง → host ทำ ReleaseCapture + WM_NCLBUTTONDOWN/HTCAPTION) · `size` `{w,h}` (แท็บแอปขอขยาย เช่น 1200×800 แล้วกลับ 980×640 ตอนกลับแท็บสารบัญ) · `quit` · `autostart` `{on}` · `pin` `{on}` (ไม่ซ่อนตอนคลิกนอก)
  - host → หน้าเว็บ `PostWebMessageAsJson`: `{event:'shown'}` (โฟกัสช่องค้น + เลือกแถวแรก + รีโหลดรายชื่อถ้าเกิน 5 วิ) · `{event:'hidden'}` · `{event:'state', autostart, hotkey}`
- หน้าเว็บตรวจโหมดด้วย `!!(window.chrome && window.chrome.webview)` · โหมด host: ไม่ส่ง sendBeacon bye · ไม่มีปุ่ม ─ ☐ ✕ ปลอม · มุมขวาบนมีปุ่ม 📌 ปักหมุด (ไม่ซ่อนเอง) และ ✕ (= ซ่อน ไม่ใช่ออก) · ยังเปิดในเบราว์เซอร์ธรรมดาได้เหมือนเดิม (ไว้เทส/สำรอง)
- เป้าความเร็ว: กดคีย์ลัด → หน้าต่างพร้อมพิมพ์ < 100 ms · เปิดเครื่อง → โหลดเสร็จเบื้องหลังโดยไม่แย่ง focus

## 16b. แก้ §16 — ตัวคุมหน้าต่างเป็น PowerShell แทน .exe (ฟิวส์เคาะ 2026-12-16)
เหตุผล: เครื่องฟิวส์เปิด **Smart App Control** → บล็อก exe ที่ไม่มีลายเซ็น (WcrHub.exe โดนบล็อก) · ห้ามหาทางหลบระบบนี้ · `host/WcrHub.cs` เก็บไว้ใช้วันที่มีใบรับรองเซ็นโปรแกรม
- ตัวคุม = `host/WcrHub.ps1` (UTF-8 BOM) รันด้วย `conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File <app>\host\WcrHub.ps1 [--background]` · พฤติกรรมเหมือน §16 ทุกข้อเท่าที่ทำได้ด้วย WinForms + WebView2 DLL ของ Microsoft (`Add-Type -Path` DLL ที่ Microsoft เซ็น)
- **อนุญาต**: `Add-Type -MemberDefinition` ประกาศ Win32 P/Invoke สั้นๆ (แบบเดียวกับสารบัญตัวเก่า) · PowerShell class · **ห้าม**: โหลด WcrHub.exe หรือ assembly ที่เราคอมไพล์เองในรูปไบต์ · ห้ามเขียน logic ของโปรแกรมเป็น C# แล้ว Add-Type · ถ้าระบบสิทธิ์ปฏิเสธอะไร → หยุดแล้วรายงาน ห้ามหาทางอ้อม
- server: ตัวคุมเรียก hub.ps1 ใน **runspace/process เดิม หรือ process ลูก** ก็ได้ — เลือกทางที่ RAM รวมต่ำกว่าและวัดให้ดู (ถ้ารวมใน process เดียวได้ = ประหยัด ~60 MB)
- คีย์ลัด: ลอง RegisterHotKey (P/Invoke) + รับ WM_HOTKEY ผ่าน IMessageFilter (PowerShell class) · ถ้าไม่ได้ → ใช้คีย์ลัดของช็อตคัท (.lnk Hotkey) ที่เปิดตัวที่สอง → ส่งสัญญาณให้ตัวแรกแสดง
- **เปิด/ปิด "เปิดพร้อม Windows" ต้องเห็นง่าย**: ปุ่ม ⚙ มุมขวาบน (แทน/รวมปุ่ม 🎨) → เมนูตั้งค่า: บนสุดเป็น **สวิตช์ เปิดพร้อม Windows** · ธีม ▸ · คีย์ลัด · ออกจาก WCR Hub — และเมนูคลิกขวาที่ถาดมีติ๊กเดียวกัน (สองที่ซิงก์กันผ่าน `{event:'state'}`)
- ค่า Run: `HKCU\...\Run` ชื่อ `WCR Hub` = `"%WINDIR%\System32\conhost.exe" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "<app>\host\WcrHub.ps1" --background`

## 16c. แก้ §16 — ย่อลงแถบงานแทนหายไป (ฟิวส์เคาะ 2026-12-16)
ฟิวส์: "เปิดโปรไฟล์แล้วหน้าต่างหายไป อยากให้ย่อลง ไม่ใช่หาย เพราะจะกลับมาเปิดอีกตัว"
- หน้าต่างมีปุ่มบนแถบงานจริง (ไอคอน `brand\wcr-hub.ico` · AppUserModelID `WCR.Hub` แยกกลุ่มจาก PowerShell) ตอนแสดงหรือย่อ · ซ่อนไปถาด (`Hide()`) = ไม่มีปุ่ม · คลิกปุ่มบนแถบงาน = ย่อ/คืน เหมือนแอปทั่วไป · คืนจากแถบงาน/คีย์ลัด/ถาด/เปิดซ้ำ → ส่ง `{event:'shown'}`
- `settings.json` `"afterOpen"`: `"minimize"` (ค่าเริ่มต้น) | `"hide"` | `"stay"` · หน้าเว็บส่ง `{cmd:'opened'}` หลังเปิดโปรไฟล์สำเร็จ (แทน `hide`) → host ทำตามค่านี้ (ปักหมุดอยู่ = ไม่ทำอะไร) · หน้าเว็บเปลี่ยนค่า → `{cmd:'afterOpen', value}` · host รายงานใน `{event:'state', …, afterOpen}` · เมนูถาด "หลังเปิดโปรไฟล์ ▸ ย่อลงแถบงาน · ซ่อนไปที่ถาด · ค้างไว้"
- `minimize`/`stay`: เสีย focus ไม่ซ่อน ไม่ย่อ · ไม่ TopMost (แอปอื่นทับได้) · คีย์ลัด/คลิกถาดตอนหน้าต่าง active = ย่อ · `hide`: พฤติกรรมเดิมของ §16 ทุกข้อ (TopMost · ซ่อนตอนเสีย focus · คีย์ลัด = ซ่อน)
- `{cmd:'minimize'}` = ย่อลงแถบงาน · `{cmd:'hide'}` ยังใช้ได้ (= ซ่อนไปถาด) · รายละเอียด → `host/README.md`

## 17. เปลี่ยนชื่อโปรไฟล์ — ฟีเจอร์เพิ่ม (2026-12-16)
Chrome/Edge เก็บชื่อโปรไฟล์ใน Local State ของตัวเองและเขียนทับเมื่อแก้จากข้างนอกระหว่างรัน → ทำ 2 ทาง
- **ชื่อที่แสดง (alias) ใน WCR Hub — ทางหลัก:** `profiles.json` → `profiles["chrome|Profile 4"].alias` = ข้อความ ≤ 80 ตัว หรือ `null`/ไม่มี (= ใช้ชื่อใน browser) · server ตรวจตอน `PUT /api/data` (ผิด → 400) · ตั้งเท่ากับชื่อใน browser = เก็บเป็น null
  - ทุกที่ใช้ alias ก่อน: ชื่อในแถว/ต้นไม้ · ค้นหา (ค้นได้ทั้ง alias และชื่อใน browser) · เรียงตามชื่อ · ตัวอักษรบนวงกลม · "Enter →" · toast · `hub.profiles()` (`name` = alias หรือชื่อ browser · เพิ่ม `browserName`, `alias`)
  - มี alias → บรรทัดรองในแถว = `ชื่อใน Chrome: <ชื่อจริง>` (แทนชื่อโฟลเดอร์ · มีลิงก์ประจำต่อท้ายด้วย ·)
  - คลิกชื่อในแถว → แก้ในแถว (เหมือนช่องอีเมล: Enter บันทึก · Esc ยกเลิก · blur บันทึก · ว่าง = ล้าง alias) · ไม่ rebuild tbody ระหว่างพิมพ์ · มุมมองต้นไม้ปิด draggable ของแถวระหว่างแก้
  - modal ✏️: ช่อง "ชื่อที่แสดง" บนสุด (placeholder = ชื่อใน browser · สร้างจาก app.js) + ลิงก์เล็ก "เปลี่ยนชื่อใน Chrome/Edge ↗"
- **เปลี่ยนชื่อจริงใน browser — ทางรอง:** `POST /api/open-settings { browser, dir }` → `{ ok, page, direct }` · ตรวจ browser/dir แบบเดียวกับ `/api/open` (§4) · หน้าเป้าหมายเป็นสตริงตายตัวฝั่ง server (`chrome://settings/manageProfile` · `edge://settings/profiles`) ไม่รับ URL จาก client · `-DryRun` คืน `{ dryRun, exe, args }`
  - ทดลองจริงแล้ว (Chrome 158 / Edge 159 · user-data-dir ชั่วคราว): **ส่ง chrome:// / edge:// ทาง command line ไม่ได้** ทั้งตอนเปิดใหม่และตอน browser รันอยู่ → browser ทิ้ง URL เปิดแท็บใหม่แทน → server เปิดแค่โปรไฟล์ (`direct:false` · สวิตช์ `$script:SettingsOnCmdLine` ไว้เปิดวันที่ browser ยอม)
  - UI: คัดลอก `page` ลงคลิปบอร์ด + ขั้นตอนใต้ช่องชื่อ ("กด Ctrl+L → Ctrl+V → Enter" หรือ Chrome: รูปโปรไฟล์มุมขวาบน → ✎ / Edge: รูปโปรไฟล์มุมซ้ายบน → จัดการการตั้งค่าโปรไฟล์) + toast สั้น · โหมด host ซ่อนหน้าต่าง (modal ค้างไว้) · กลับมา → รีโหลดตอน focus (§13) ได้ชื่อใหม่ และ modal ที่ค้างอัปเดต placeholder เอง

## 18. สร้างโปรไฟล์แบบตั้งชื่อก่อน + ลบ/กู้คืนโปรไฟล์ (2026-12-16 · server ทำแล้ว · UI = เฟส 2)
ฟิวส์: "กดสร้างแล้ว Chrome สร้าง 'คนที่ 1' ทันที อยากให้ไปหน้าตั้งชื่อ/เลือกธีมก่อน" · "อยากลบโปรไฟล์จาก WCR Hub ได้ มี modal ยืนยัน"

**ผลทดลอง (Chrome 158.0.8127.109 · Edge 159.0.4402.55 · user-data-dir ชั่วคราว มี 3 โปรไฟล์):**
- ไม่มีสวิตช์ไหนเปิด "หน้าเพิ่มโปรไฟล์" ตรงๆ: `--profile-picker` `--show-profile-picker` `chrome://profile-picker/new-profile` (เป็น URL · `--app=` · ตอนรันอยู่) `--profile-directory="Guest Profile"` → Chrome ทิ้ง URL · Edge ไม่มีอะไรเลย (`edge://profile-picker/...` ถูกทิ้ง ได้แท็บใหม่)
- **Chrome:** เปิด `chrome.exe` เปล่าๆ (ไม่มี `--profile-directory`/URL) = ขึ้น **หน้า "Who's using Chrome?" (chrome://profile-picker)** ทั้งตอนปิดและรันอยู่ — มีปุ่ม **Add** → หน้าตั้งชื่อ+ธีมของ Chrome เอง (กดเพิ่ม 1 ครั้ง) · ได้เฉพาะเมื่อ Local State `profile.show_picker_on_startup` ≠ false (สวิตช์ "Show on startup" ในหน้านั้น · เครื่องฟิวส์ = true) · ถ้า false → ได้หน้าต่างของโปรไฟล์ล่าสุดแทน
- **ตั้งชื่อ/สีล่วงหน้า (ใช้ได้ทั้งคู่ ทั้งตอนปิดและรันอยู่):** สร้าง `<User Data>\Profile N\Preferences` ใหม่ก่อนเปิด `--profile-directory` → browser ใช้ชื่อนั้นใน Local State `info_cache` + ในหน้าเลือกโปรไฟล์/หน้าตั้งค่า (เห็นจริงในภาพ) · ไม่มี "คนที่ 1"
  - ชื่อ: `{"profile":{"name":"…","using_default_name":false}}`
  - สี Chrome: `browser.theme.user_color2` (int ARGB มีเครื่องหมาย) + `color_variant2:1` + `follows_system_colors:false` + `extensions.theme.id:"user_color_theme_id"` → `profile_highlight_color` เปลี่ยนตาม (หน้า NTP/วงกลมเป็นสีนั้น) · `browser.theme.user_color` (ชื่อเก่า) ถูกทิ้ง
  - สี Edge: `autogenerated.theme.color` + `extensions.theme.id:"autogenerated_theme_id"` (Edge เปลี่ยน id เป็น `dynamic_themepack` เอง) → มี `profile_highlight_color`
  - หน้าต่างใหม่เปิดที่หน้าแท็บใหม่ (Chrome `chrome://newtab` ตามสีธีม · Edge `edge://newtab`)

**`POST /api/new-profile`**
- `{ browser, name, color? }` (ทางหลัก) · name trim แล้ว 1–60 ตัว ไม่มีอักขระควบคุม · color `#rrggbb` · server เลือก `Profile N` (N = มากสุดจาก info_cache + โฟลเดอร์บนดิสก์ + รายการใน trash, +1) · สร้างเฉพาะโฟลเดอร์ใหม่ที่ยังไม่มี (`FileMode.CreateNew` · ชน = 409 ไม่เขียนทับ) → เปิด → `{ ok, key, dir, name, color, mode:"named" }`
- `{ browser:"chrome", mode:"picker" }` → เปิด chrome.exe เปล่า → หน้าเลือกโปรไฟล์ของ Chrome · `show_picker_on_startup:false` = 409 `{ pickerOff:true }` · Edge = 400 · ไม่รู้ key ล่วงหน้า (UI หาแถวใหม่จากการรีโหลดตอน focus)
- `{ browser }` ไม่มีชื่อ = แบบเดิม (`mode:"plain"`) เก็บไว้ให้ UI เก่า

**ลบ/กู้คืน — กติกาความปลอดภัย**
- Chrome/Edge ถือ Local State ในหน่วยความจำแล้วเขียนทับ → ลบ/กู้ได้ **เฉพาะตอน browser นั้นปิดสนิท**: ไม่มี `chrome.exe`/`msedge.exe` ตัวหลัก (ไม่มี ` --type=`) ที่ไม่มี `--user-data-dir` หรือ `--user-data-dir` = โฟลเดอร์ที่ hub ดูแล · ไม่สน process ที่ใช้โฟลเดอร์อื่น (บอท · หน้าต่าง WCR Hub) · msedgewebview2 ชื่อไม่ตรงอยู่แล้ว · อ่าน command line ไม่ได้ = ถือว่ารันอยู่ · Edge "Startup boost"/Chrome "ทำงานเบื้องหลัง" นับว่ารันอยู่ (ถูกต้อง เพราะถือ Local State จริง)
- เช็คด้วย `Process.GetProcessesByName` ก่อน (ไม่มี = จบเร็ว) ค่อย WMI (System.Management · ไม่โหลดโมดูล cmdlet) · ~20–90 ms (Chrome) / ~370 ms (Edge ที่มี process เยอะ) · ครั้งแรก +300 ms โหลด assembly
- `dir` ต้องตรง key ใน info_cache ตอนนั้น (แบบ `/api/open`) + เป็นชื่อโฟลเดอร์ชั้นเดียวใต้ User Data · โปรไฟล์ที่ยังไม่อยู่ใน Local State ระหว่าง browser รัน → ตอบ 409 running (ไม่ใช่ "ไม่พบ")
- **Default** = ต้องส่ง `force:true` (bool เท่านั้น) ไม่งั้น 409 `{ needForce:true }` · ลบโปรไฟล์สุดท้ายไม่ได้ (400)

**`POST /api/delete-profile { browser, dir, force? }`** ลำดับ: เช็ครันอยู่ → สร้าง `data\trash\<trashId>\` (`trashId` = `<browser>-<dir ที่แทนอักขระแปลกด้วย _>-yyyyMMdd-HHmmss[-n]`) → คัดลอก Local State ทั้งไฟล์เป็น `LocalState.json` + เขียน `meta.json` (info_cache entry · ลำดับเดิม · โน้ตของ hub) → เช็ครันอยู่อีกรอบ → **ย้าย** โฟลเดอร์ไป `<trashId>\profile\` (ไดรฟ์เดียวกัน = rename ทันที · ข้ามไดรฟ์ = คัดลอก → เทียบจำนวนไฟล์+ไบต์ → ค่อยลบต้นทาง) → แก้ Local State: ลบ key จาก `info_cache` · `profiles_order` · `last_active_profiles` · `variations_google_groups` · ถ้า `last_used` = ตัวที่ลบ → ชี้ตัวแรกที่เหลือ (ไม่งั้น browser สร้างโฟลเดอร์ใหม่ทับชื่อเดิม) · เขียนแบบ atomic UTF-8 ไม่มี BOM (ตรวจ parse กลับได้ก่อน) · พังกลางทาง = ย้ายโฟลเดอร์คืน + คืน Local State เดิม → ลบโน้ตของ key นั้นจาก profiles.json (เก็บไว้ใน meta) → `{ ok, key, trashId, trashPath }`
- Edge ยังมี key ชื่อโปรไฟล์ค้างใน `edge_copilot…` / `migration` ของ Local State — ไม่แตะ (ไม่มีผล · Edge ดูแลเอง)
- **UI ต้องลบ `data.profiles[key]` ในหน่วยความจำด้วย** (ไม่งั้น PUT /api/data รอบถัดไปจะเขียนโน้ตกลับ) · กู้คืนแล้วโหลด boot ใหม่หรือใส่กลับเอง

**`POST /api/restore-profile { trashId }`** — trashId ตรง regex + มีโฟลเดอร์จริงใต้ trash · ต้องมาจาก User Data เดียวกัน (`meta.userData`) · browser ปิด · ห้ามมี key/โฟลเดอร์ชื่อนั้นอยู่แล้ว (409) → ย้ายโฟลเดอร์กลับ → ใส่ info_cache คืน + แทรก `profiles_order` ตำแหน่งเดิม → ใส่โน้ตคืนถ้ายังไม่มี → ลบรายการใน trash → `{ ok, key, dir }`
**ถังขยะ:** เก็บ 30 วัน · ล้างของเก่าครั้งเดียวหลัง server เปิด ≥5 วิ และว่าง ≥2 วิ (ไม่อยู่ในเส้นทางเปิดโปรแกรม) · แตะเฉพาะโฟลเดอร์ที่ชื่อตรงรูปแบบ trashId
**UI (เฟส 2 · ทำแล้ว):**
- ปุ่ม 👤＋ → popover: สลับ Chrome/Edge (ตามตัวกรองที่เลือกอยู่) · ช่องชื่อ (โฟกัสเอง · Enter = สร้าง · Esc = ปิด) · จุดสี 10 สี + "ไม่เลือก" · combo "ใส่กลุ่ม" · ปุ่ม "สร้าง" → `{browser,name,color?}` → ใส่กลุ่มให้ key ที่ได้ · toast · host = `{cmd:'opened'}` · รีโหลดตามเองหลัง 2.5 และ 7 วิ (browser เขียน Local State ช้ากว่าเปิดหน้าต่าง) · ลิงก์เล็ก "ใช้หน้าตั้งค่าของ Chrome เอง ↗" (Chrome เท่านั้น) = `mode:"picker"` · 409 → ซ่อนลิงก์ถาวรในรอบนั้น
- modal ✏️: "🗑 ลบโปรไฟล์" มุมซ้ายล่าง → modal ยืนยัน: ย้ายไปถังขยะ กู้คืนได้ 30 วัน + ประวัติ/รหัสผ่าน/ส่วนขยายจะหายจาก browser จนกว่าจะกู้ · Default = กล่องเตือนแดง + ติ๊ก "เข้าใจแล้ว ลบโปรไฟล์หลัก" ก่อน (ส่ง `force:true`) · เช็ค `/api/browser-running` ทันทีและทุก 2 วิ **เฉพาะตอน modal เปิด** → รันอยู่ = กล่องส้ม "ปิด Chrome ทุกหน้าต่างก่อน แล้วกดลบอีกครั้ง (รวมไอคอนที่ถาด)" (Edge เพิ่มเรื่อง Startup boost) + ปุ่มลบ disabled + จุดกะพริบ "รอ Chrome ปิด…" · ปิดแล้วปุ่มเปิดเอง · 409 จาก server = แสดงกล่องเดียวกัน
- ลบสำเร็จ: `flushData()` ก่อนเรียก (server เก็บโน้ตล่าสุดในถังขยะ) → `delete S.data.profiles[key]` ก่อน PUT ใดๆ → เอาแถวออกทันที → toast 10 วิ มีปุ่ม "เลิกทำ" (= restore)
- กู้คืน (เลิกทำ / ถังขยะ): server ใส่โน้ตกลับ profiles.json เอง → หน้าเว็บโหลด `/api/boot` ใหม่ (data + profiles) กันเขียนทับด้วยข้อมูลเก่า → แถวกะพริบเขียว · 409 = ข้อความในแถวถังขยะ / toast
- ⚙: "ถังขยะโปรไฟล์ (n)" (นับใหม่ทุกครั้งที่เปิดเมนู) → modal รายการ: browser · ชื่อ · โฟลเดอร์ · ลบเมื่อ · เหลือกี่วัน · ปุ่ม "กู้คืน"
- วงกลมโปรไฟล์สีอ่อน (luminance > 0.62 เช่น #d3e3fd) → ตัวอักษรเข้ม #1f2937 + ขอบบาง (`.av.lt`)
- mock: `?mock=1&running=chrome,edge` (สดได้ที่ `window.__mockRunning`) · `&pickeroff=1` · มีรายการในถังขยะตัวอย่าง 1 รายการ · Chrome Default ใน mock เป็นสีอ่อน

**หน้าต่าง (ข้อตกลงกับ host/WcrHub.ps1 · 2026-12-16):**
- หน้าเว็บ → host: `{cmd:'minimize'}` (ปุ่ม ─ ระหว่าง 📌 กับ ✕ เฉพาะโหมด host) · `{cmd:'opened'}` หลังเปิด browser สำเร็จทุกแบบ (เปิดโปรไฟล์ · เปลี่ยนชื่อใน browser · สร้างโปรไฟล์ · picker) — host ทำตาม afterOpen เอง และไม่สนตอนปักหมุด · `{cmd:'afterOpen', value}` ตอนผู้ใช้เลือกใน ⚙ · Esc/✕ = `minimize` ถ้า afterOpen = minimize ไม่งั้น `hide`
- host → หน้าเว็บ: `{event:'state', autostart, hotkey, hotkeyOk, afterOpen}` → คัดลอก afterOpen ลง `S.settings` ทุกครั้ง (host เก็บลง settings.json เอง · โหมด host หน้าเว็บไม่ PUT เพราะค่านี้) · `hidden` มาตอนย่อด้วย · `shown` มาตอนกดคืนจากแถบงาน
- ⚙ (host): แถว "หลังเปิดโปรไฟล์" แบบปุ่มแบ่งส่วน: ย่อลงแถบงาน · ซ่อนไปที่ถาด · ค้างไว้ (ค่าเริ่ม minimize) · settings.json `"afterOpen"` · นอกโหมด host เก็บผ่าน /api/settings ตามปกติ (ไม่แสดงในเมนู)

**ทดสอบแล้ว (scratch เท่านั้น):** ลบตอนรัน = 409 · ปิดแล้วลบได้ · Chrome/Edge เปิดต่อได้ปกติ โปรไฟล์หายจากหน้าเลือกโปรไฟล์ และไม่ถูกสร้างใหม่ · กู้คืนแล้วกลับมาในหน้าเลือกโปรไฟล์ (ไฟล์ครบ) · ลบ/กู้ Default ของ Edge · ข้ามไดรฟ์ (subst) ไฟล์ 1843/64.9 MB ครบทั้งไปและกลับ (~3.7 วิ · server ตอบช้าระหว่างคัดลอก) · DryRun ไม่แตะไฟล์ · token/Host/Origin/body ผิด = 403/400

## 19. รหัสผ่านที่เซฟในโปรไฟล์ — ดูอย่างเดียว (2026-12-17)
เจ้าของ (แอดมินบริษัท): "พนักงานเซฟรหัสสำคัญไว้ในโปรไฟล์ browser" → ขั้นแรก = **เห็น** ว่าโปรไฟล์ไหนเซฟไว้ กี่อัน บัญชีอะไร (เว็บ + ชื่อผู้ใช้) เรียงได้ · **ยังไม่ลบ · ยังไม่ปิดการเซฟ**

**ความเป็นส่วนตัว (ห้ามหย่อน)**
- อ่านเฉพาะคอลัมน์ `origin_url, signon_realm, username_value, date_last_used, times_used` ของตาราง `logins` · **ไม่ SELECT คอลัมน์รหัสผ่านเลย** · ไม่มีโค้ดถอดรหัส (DPAPI/app-bound) ใดๆ · เช็คได้: `grep password_value server/hub.ps1` ต้องเจอแค่บรรทัดคอมเมนต์ที่บอกว่าไม่อ่าน
- เว็บ/ชื่อผู้ใช้ อยู่ในหน่วยความจำตอนตอบ `?key=` เท่านั้น · ไม่ลง `hub.log` (log แค่จำนวนโปรไฟล์ + เวลา + key ที่อ่านไม่ได้) · ไม่ลง `profiles.json` · `cache.json` เก็บแค่ `pw: { <โฟลเดอร์โปรไฟล์>: { m: ลายเซ็นไฟล์, c: จำนวน, a: บัญชี } }`
- หน้าเว็บเก็บแค่ตัวเลข · รายการเว็บ/ผู้ใช้โหลดตอนเปิด popover ทุกครั้ง ปิดแล้วทิ้ง · ท้าย popover บอก "ไม่แสดงรหัสผ่าน · เห็นแค่เว็บและชื่อผู้ใช้"

**server**
- ไฟล์: `<User Data>\<dir>\Login Data` (`store:"local"`) + `Login Data For Account` (`store:"account"` = ซิงก์ในบัญชี Google/Microsoft) · นับเฉพาะ `blacklisted_by_user = 0` (ไม่นับเว็บที่ตั้ง "ไม่ต้องเซฟ") · เว็บ+ชื่อผู้ใช้ซ้ำกันทั้ง 2 ไฟล์ = นับครั้งเดียว (`store:"both"`) · `count` = รายการไม่ซ้ำ · `accounts` = ชื่อผู้ใช้ไม่ซ้ำ (ไม่สนตัวพิมพ์ · ไม่นับว่าง)
- browser ถือไฟล์ไว้ → คัดลอก (`FileShare.ReadWrite`) ไป `data\tmp\pw-<guid>.db` → เปิดสำเนาแบบ read-only → ลบสำเนาทันทีใน `finally` (+ ล้าง `pw-*.db*` ที่ค้างตอนเริ่ม) · ไฟล์เป็น rollback journal (ไม่ใช่ WAL) → คัดลอกไฟล์หลักไฟล์เดียวพอ
- SQLite = `C:\Windows\System32\winsqlite3.dll` (มากับ Windows) ผ่าน `Add-Type -MemberDefinition` P/Invoke 7 ตัว (§16b) · คอมไพล์ครั้งแรก ~0.4 วิ ตอนสแกนรอบแรก (นอกเส้นทางเปิดโปรแกรม) · ไม่มี DLL = `unavailable:true` → UI ซ่อนคอลัมน์
- `site` = host ของ `origin_url` · `android://<hash>@<แพ็กเกจ>/` → `android: <แพ็กเกจ>` · อื่นๆ = `signon_realm` · `lastUsed` = `date_last_used` (µs นับจาก 1601) → ms Unix (0 = ไม่เคยใช้)
- **สแกนตอนว่าง ไม่ถ่วง /api/boot:** loop หลักเรียก `Invoke-PwIdle` ทุกรอบ · เริ่มรอบตรวจเมื่อไม่มี request (ไม่นับ `ping`/`passwords`) ≥ 2 วิ · รอบตรวจ = stat 2 ไฟล์ต่อโปรไฟล์ (เทียบเวลาแก้ไข+ขนาด) → ไม่เปลี่ยนใช้ตัวเลขใน cache.json · เปลี่ยน → เข้าคิวอ่านทีละโปรไฟล์ (~10–15 ms ต่อตัว) · มี request เข้ามา = พักจนว่าง ≥ 250 ms · อ่านไม่ได้ = ข้ามจนกว่าไฟล์จะเปลี่ยน · `GET /api/profiles` (รีโหลด) = ตั้งให้ตรวจใหม่
- `?key=` ตรวจแบบ `/api/open`: ส่วนหน้า `|` = source key ที่รู้จักตอนนั้น (`chrome` · `edge` · `<browser>@<id>` ของโฟลเดอร์บอทในทะเบียน §21) · dir ตรง key ใน info_cache ตอนนั้น + ชื่อโฟลเดอร์ชั้นเดียว · ไม่ผ่าน = 400 · อ่านสดจากไฟล์ทุกครั้ง (อัปเดตตัวเลขในแคชไปด้วย) · token/Host/Origin เหมือน API อื่น
- **วัดจริง (เครื่องฟิวส์ 2026-12-17 · 32 โปรไฟล์ · Edge เปิดอยู่ระหว่างวัด):** อ่านครบทุกตัวรอบแรก work ~0.4 วิ (wall ~0.85 วิ เพราะแบ่งชิ้น) + Add-Type ~0.4 วิ · รอบถัดไปที่ไม่มีไฟล์เปลี่ยน ~0 ms · `/api/passwords` ตอบ 0–2 ms

**UI**
- คอลัมน์ "🔑 รหัสที่เซฟ" ระหว่าง แท็ก กับ ใช้ล่าสุด (104 px · tooltip "รหัสผ่านที่เซฟในโปรไฟล์นี้") · มี = ปุ่มตัวเลขเม็ดยา · 0 = — · ยังนับไม่เสร็จ = … จางๆ · หน้าต่าง ≤ 900 px เหลือแค่ 🔑 (50 px) · ≤ 640 px / `unavailable` ซ่อนคอลัมน์
- หน้าเว็บถาม `/api/passwords` หลังเปิด 2.5 วิ และหลังรีโหลดรายชื่อ 2.6 วิ · `pending` → ถามซ้ำทุก 1.5 วิ (ไม่ทำให้ server นับว่าไม่ว่าง) · ตัวเลขเปลี่ยน = ล้าง cache แถว + render tbody ครั้งเดียว
- คลิกตัวเลข → popover ใต้แถว: หัว "🔑 รหัสที่เซฟ · n รายการ · m บัญชี" + ชื่อโปรไฟล์ · ตาราง เว็บ · ชื่อผู้ใช้ · ☁ (เก็บในบัญชี · tooltip) · ใช้ล่าสุด (tooltip จำนวนครั้ง) · เรียงตามเว็บ เว็บเดียวกันติดกันแสดงชื่อเว็บครั้งเดียว · > 8 รายการ = ช่องค้น (โฟกัสเอง) · Esc / คลิกข้างนอก / เลื่อนตาราง = ปิด
- เรียง: ตัวเลือก "รหัสที่เซฟ มาก→น้อย" ใน combo เรียง + คลิกหัวคอลัมน์ (ครั้งแรก = มาก→น้อย) · ★ ขึ้นบนยังทำงานตามเดิม
- กรอง: ปุ่ม `🔑 n` ข้างปุ่ม ★ (แบบเดียวกัน · สี accent ตอนกด) = เฉพาะโปรไฟล์ที่มีรหัสที่เซฟ · ไม่มีโปรไฟล์ไหนเซฟ = ไม่แสดงปุ่ม · "ล้าง" ล้างด้วย
- มุมมองต้นไม้: แถวโปรไฟล์มีคอลัมน์เดียวกัน · แถวกลุ่มแสดงผลรวมจางๆ (รวมกลุ่มย่อย · ตามตัวกรอง)
- mock: ข้อมูลสมมติ `example.com` · ครั้งแรกตอบ `pending` · `&pw=0` ไม่มีใครเซฟ · `&pw=na` เครื่องอ่านไม่ได้
- ลบรายการ → ข้อ 20 · ปิดการเซฟรหัสด้วย policy → ตัวติดตั้ง

## 20. ลบรหัสที่เซฟ + เลิกทำ (2026-12-17)
เจ้าของ: "รหัสที่เซฟ ใส่ปุ่มลบทีละรหัสตรงนี้ได้หมด หรือลบทั้งหมด แต่มี modal ยืนยันก่อน" (เป้าหมาย: ย้ายไป LastPass แล้วล้างออกจาก browser)

**ผลสำรวจไฟล์ (Chrome 158 / Edge 159 · scratch user-data-dir · schema version 43):**
- `logins` มี `id INTEGER PRIMARY KEY AUTOINCREMENT` (ไม่ใช้ id ซ้ำ) · ตารางที่อ้าง id: `password_notes.parent_id` · `insecure_credentials.parent_id` (ทั้งคู่ FK ON DELETE CASCADE แต่ไม่พึ่ง — ลบเองทุกตาราง) · `sync_entities_metadata.storage_key` (= id เป็นตัวเลข · ตรงกับซอร์ส Chromium `password_sync_bridge.cc`: storage key = `NumberToString(primary_key)`) · Edge เพิ่ม `logins_edge_extended.id` (= id ของ logins) + `breached(url, username)` (แคชผลตรวจรหัสรั่ว ไม่อ้าง id)
- `stats` = สถิติการกดปิดหน้าต่างถามเซฟ (ไม่ใช่รหัส) → ไม่แตะ · แถว `blacklisted_by_user = 1` ("ไม่ต้องเซฟเว็บนี้" ไม่มีรหัส) → ไม่แตะ แม้ "ลบทั้งหมด"
- ไฟล์เป็น rollback journal (`-journal` 0 ไบต์ค้างหลังปิด browser) · โปรไฟล์ที่ไม่ได้ซิงก์: browser **ล้าง** `sync_entities_metadata` เองตอนเปิด → มีแถวในตารางนี้ = แถวนั้นซิงก์อยู่จริง (ใช้ทำ `sync:true`)

**server — `POST /api/delete-passwords`**
- ตรวจแบบ `/api/open` (browser · dir ตรง info_cache · ชื่อโฟลเดอร์ชั้นเดียว) · `items` 1–500 รายการ `{ realm (1–2048), username (0–2048) }` หรือ `all:true` (bool เท่านั้น) · winsqlite3 ไม่มี = 503
- **browser ต้องปิดสนิท** (ฟังก์ชันเดียวกับข้อ 18) · เช็คก่อน + เช็คซ้ำหลังสำรองไฟล์ · รันอยู่ = 409 `{ running:true }`
- ระบุแถวด้วย `SELECT id, signon_realm, username_value FROM logins WHERE blacklisted_by_user = 0` แล้วเทียบ realm+username แบบตรงเป๊ะในหน่วยความจำ (ทั้ง 2 ไฟล์ · รายการเดียวกันใน Login Data + For Account ลบทั้งคู่) · **ไม่มี SELECT คอลัมน์รหัสผ่าน** (grep ยังเจอแค่บรรทัดคอมเมนต์ §19)
- นับก่อนแบบอ่านอย่างเดียว → ไม่ตรงเลย = `{ deleted:0 }` ไม่สร้างสำรอง
- **สำรองก่อนเขียนครั้งแรก:** คัดลอกไฟล์ที่จะแก้ (+ `-journal`/`-wal`/`-shm` ถ้ามี) ไป `data\trash\pw-<browser>-<dir>-yyyyMMdd-HHmmss[-n]\files\` + `meta.json` (`kind:"pw"`, จำนวน, id ที่ลบ (ตัวเลข), ลายเซ็นไฟล์หลังลบ — **ไม่มีเว็บ/ชื่อผู้ใช้**)
- ลบต่อไฟล์: เปิดไฟล์จริงแบบอ่าน-เขียน (`SQLITE_OPEN_READWRITE` · journal ค้าง = SQLite ย้อนให้เอง) → `PRAGMA secure_delete = ON` → `BEGIN IMMEDIATE` → ลบ password_notes / insecure_credentials / logins_edge_extended / sync_entities_metadata ของ id นั้น → ลบ logins → Edge: ลบ `breached` ของชื่อผู้ใช้ที่ลบ เฉพาะที่ไม่เหลือ login ใช้ชื่อนั้นแล้ว → `COMMIT` → `PRAGMA integrity_check` ต้อง = ok · พังตรงไหน = ROLLBACK + คืนทุกไฟล์จากสำรองแบบไบต์ต่อไบต์ → 500 "คืนไฟล์เดิมแล้ว"
- หลังลบ: อ่านนับใหม่ทันที (อัปเดต cache.json) → ตอบ `count/accounts` · log: `delete-passwords <key> : <n> rows (all=…) → trash <id>` (ไม่มีเว็บ/ชื่อผู้ใช้)
- P/Invoke เพิ่ม 2 ตัว (`sqlite3_changes`, `sqlite3_errmsg16`) · ไม่มี bind (ค่าจาก UI ไม่เข้า SQL · ใน SQL มีแค่ id ตัวเลข และชื่อผู้ใช้ที่อ่านจากไฟล์เอง quote แบบ `''`)

**เลิกทำ / กู้คืน — `POST /api/restore-passwords { trashId }`** (ปุ่มกู้คืนใน ⚙ → ถังขยะ ใช้ `/api/restore-profile` ก็ได้ server ส่งต่อให้)
- browser ต้องปิด · โปรไฟล์ต้องยังอยู่ (ถูกลบ = 409 "กู้โปรไฟล์คืนก่อน") · ต้องมาจาก User Data เดียวกัน
- ไฟล์ยังเหมือนตอนลบเสร็จ (ลายเซ็นตรง) → `mode:"file"` คืนไฟล์ทั้งไฟล์ (สภาพก่อนลบเป๊ะ รวม sync metadata)
- ไฟล์เปลี่ยนไปแล้ว (เช่น เปิด browser แล้วเซฟรหัสใหม่) → `mode:"merge"`: `ATTACH` ไฟล์สำรอง → `INSERT OR IGNORE … SELECT <คอลัมน์ที่มีทั้ง 2 ฝั่ง>` เฉพาะ id ที่ลบ (logins + notes + insecure + edge_extended) — SQLite คัดลอกแถวกันเองภายใน ค่ารหัสไม่ผ่านตัวแปรของ hub · ของใหม่ไม่หาย · ชนกับรายการที่เซฟใหม่ซ้ำ = ข้าม · ไม่คืน sync metadata (ถ้าซิงก์อยู่ browser จะจับคู่กับของในบัญชีเองด้วย client tag)
- สำเร็จ = ลบรายการในถังขยะ · ถังขยะของรหัส **เก็บ 7 วัน** (โปรไฟล์ 30 วัน) · ล้างรอบเดียวกับข้อ 18

**ซิงก์ (☁) — สิ่งที่ลบไม่ได้จากเครื่อง**
- รายการ ☁ = อยู่ใน `Login Data For Account` (บัญชี Google/Microsoft) หรือแถวใน Login Data ที่ซิงก์อยู่ (มี sync metadata)
- ลบตอน browser ปิด = ลบในเครื่องนี้อย่างเดียว · browser ไม่รู้ว่าถูกลบ → **ไม่ส่ง "ลบ" ขึ้นบัญชี** → สำเนาในบัญชียังอยู่ และ**เครื่องอื่นที่ล็อกอินบัญชีเดียวกันยังมีครบ**
- จากซอร์ส Chromium: รายการที่ไม่มีทั้งข้อมูลและ metadata ในเครื่อง จะไม่ถูกดึงกลับในรอบซิงก์ปกติ แต่**กลับมา**เมื่อ browser ซิงก์ใหม่ทั้งหมด (ออก-เข้าบัญชีใหม่ · อัปเดตบางเวอร์ชัน · metadata อ่านไม่ได้) → เราลบ metadata ของแถวนั้นด้วยเพื่อไม่ให้ไฟล์มีของค้าง
- ทดลองกับบัญชีจริงไม่ได้ (scratch ล็อกอินไม่ได้) → ข้างบนมาจากซอร์ส + ผลทดลองว่า browser ล้าง metadata เองเมื่อไม่ซิงก์
- ลบให้หายจากบัญชีจริง ต้องลบผ่าน browser ตอนล็อกอินอยู่: Chrome = Ctrl+Shift+Del → ขั้นสูง → ช่วงเวลา "ตลอดเวลา" → รหัสผ่าน · Edge = Ctrl+Shift+Del → ตลอดเวลา → รหัสผ่าน (หรือหน้าจัดการรหัสของ browser ลบทีละรายการ) → ลบทุกเครื่องที่ใช้บัญชีนั้น

**UI**
- popover 🔑: แถวมีปุ่ม 🗑 (โผล่ตอนชี้/โฟกัส · tooltip "ลบรายการนี้") · ท้าย popover ลิงก์แดงเล็ก "ลบทั้งหมด" · ☁ ขึ้นทั้ง store account/both และ `sync:true` (tooltip "ซิงก์ขึ้นบัญชี …")
- modal ยืนยัน (หน้าตาเดียวกับลบโปรไฟล์ · ไม่ใช้ `confirm()`): หัว = วงกลมโปรไฟล์ + "ลบรหัสที่เซฟ 1 รายการ?" / "ลบรหัสที่เซฟทั้งหมด n รายการ?" · ลบทีละรายการแสดงเว็บ+ชื่อผู้ใช้ · กล่องฟ้า "ย้ายเข้า LastPass ก่อนลบ (LastPass → Import → Chrome/Edge) — ลบแล้วรหัสหายจากเบราว์เซอร์นี้" · "สำรองไว้ในถังขยะ 7 วัน" · มี ☁ ในที่เลือก = กล่องส้มเรื่องซิงก์ (ข้อความ Chrome/Edge ต่างกัน) · browser รันอยู่ = กล่องส้มเดียวกับข้อ 18 + ปุ่ม disabled + เช็คทุก 2 วิ
- popover อยู่ใต้ modal (ไม่ปิด) · Esc ปิด modal ก่อน · ลบเสร็จ = ตัวเลขในตาราง + popover อัปเดตทันที (จากคำตอบ server) + ถาม `/api/passwords` ซ้ำหลัง 2.6 วิ · toast 10 วิ "ลบรหัสที่เซฟ n รายการแล้ว · [เลิกทำ]"
- ⚙ → "ถังขยะ" (เดิม "ถังขยะโปรไฟล์") รวม 2 แบบ · แถวรหัส = "🔑 รหัสที่เซฟ n รายการ · <ชื่อโปรไฟล์>" + เหลือกี่วัน + กู้คืน
- ปุ่มเรียง (แถวตัวกรอง) = ไอคอน ⇅ อย่างเดียว ทรงเดียวกับปุ่มสลับมุมมอง · tooltip "เรียง: <ที่เลือก>" · จุด accent = ไม่ใช่ "ใช้ล่าสุด" · เมนูเหมือนเดิม
- mock: ลบ/กู้จริงใน localStorage · `?running=chrome` ทดสอบ 409

**ทดสอบแล้ว (scratch · Chrome 158 / Edge 159 · บนเครื่องมี policy PasswordManagerEnabled=0 → เซฟผ่าน browser ไม่ได้ จึงใส่แถวเองด้วยรหัสสมมติที่เข้ารหัส v10 ด้วยกุญแจของ scratch → หน้า password manager ของ browser แสดงจริง):** ลบตอนรัน 409 (ไม่สร้างสำรอง) · ลบ 1 รายการ: แถว+notes+insecure+sync metadata ของ id นั้นหาย อย่างอื่นไม่แตะ · integrity ok · เลิกทำ = ไฟล์ตรงกับก่อนลบทุกไบต์ · ลบทั้งหมด (2 ไฟล์) เหลือแค่แถว "ไม่ต้องเซฟ" · Chrome/Edge เปิดได้ หน้ารหัสผ่านโชว์ 0 → กู้คืน → โชว์ครบ (Chrome 8 · Edge 4) · กู้แบบรวมหลังไฟล์เปลี่ยน: ของใหม่อยู่ ของที่ลบกลับมาพร้อม note · Edge: logins_edge_extended + breached ถูกลบ · ถังขยะ 8 วันถูกล้าง 6 วันอยู่ · token ผิด 403 · body ผิด 400

## 21. เบราว์เซอร์อื่น / บอท — โฟลเดอร์ `--user-data-dir` เพิ่มเติม (2026-12-17)
เจ้าของ: "เครื่องที่มีบัญชีบอท Chrome ไม่เข้า (ไม่โผล่ใน WCR Hub) แก้ได้ไหม · เครื่องเราก็มี 2–3 ตัว" — บอทเปิด Chrome/Edge ด้วย `--user-data-dir` ของตัวเอง (เช่น `%LOCALAPPDATA%\my-bot\chrome-profile`) → ไม่อยู่ใน User Data หลัก จึงไม่เห็น
**หลักการ: อ่าน + เปิดได้อย่างเดียว · ห้ามเขียนอะไรลงในโฟลเดอร์ของบอท** (บอทพึ่งโปรไฟล์พวกนี้) · ข้อยกเว้นเดียว = ผู้ใช้กด 🗑 ลบบอททิ้ง → ย้ายทั้งโฟลเดอร์ลงถังขยะ (ไม่แก้ไฟล์ข้างใน · กู้คืนได้ 30 วัน)

**ทะเบียน — `data\extra-dirs.json`** `{ "version":1, "auto":true, "items":[ { "id":"b20804173c", "label":"my-bot", "path":"C:\\...\\my-bot\\chrome-profile", "browser":"chrome" } ], "ignored":[ "C:\\...\\old-bot\\User Data" ] }`
- `auto` = เพิ่มบอทใหม่อัตโนมัติ (ไม่มี = true) · `ignored` = path เต็มที่ผู้ใช้เอาออก (✕) หรือลบทิ้ง (🗑) → auto-add ไม่เพิ่มกลับ (เทียบด้วย id · สูงสุด 200 เก่าสุดหลุดก่อน · ตรวจรูปแบบ path ซ้ำตอนโหลด)
- แยกจาก `settings.json` โดยตั้งใจ: settings ถูกหน้าเว็บ/host เขียนทับทั้งก้อนโดยไม่ตรวจ แต่ `path` ไปอยู่ใน argument ตอนเปิด browser → ให้ server เขียนเองเท่านั้น ผ่าน API ที่ตรวจทุกช่อง · ไฟล์พัง/แก้มือผิด → ตรวจซ้ำตอนโหลด ตัวไหนไม่ผ่านทิ้ง
- `id` = sha1 ของ path เต็ม (ตัวพิมพ์เล็ก) 10 ตัวแรก (hex) → เพิ่มโฟลเดอร์เดิมซ้ำได้ id เดิม · สูงสุด 20 โฟลเดอร์ · `label` 1–40 ตัว (ค่าเริ่ม = ชื่อโฟลเดอร์ท้าย · ถ้าเป็นชื่อกลางๆ เช่น `User Data`/`chrome-profile` ใช้ชื่อโฟลเดอร์แม่) · `browser` เดาจาก path มีคำว่า `edge` → edge ไม่งั้น chrome (เปลี่ยนได้)
- เพิ่มได้เมื่อ: path แบบ `X:\...` บนเครื่อง (ขยาย `%ENV%` · ตัด `"` และ `\` ท้าย · ไม่รับ `\\server\share`/relative) · โฟลเดอร์มีจริง · มีไฟล์ `Local State` ที่ parse ได้ (วาง path ของไฟล์ Local State มา = ใช้โฟลเดอร์ของมัน · วางโฟลเดอร์โปรไฟล์ข้างใน = บอกให้ใช้โฟลเดอร์แม่) · **ห้าม**: User Data หลักของ Chrome/Edge (ของจริง + ที่ชี้ทดสอบ) และทุกอย่างใต้ `data\` ของ WCR Hub · ซ้ำ = 409

**key + การอ่าน**
- source key: `chrome` / `edge` (โฟลเดอร์หลัก — **key เดิมไม่เปลี่ยน** `chrome|Profile 4`) · โฟลเดอร์บอท = `<browser>@<id>` → key โปรไฟล์ `chrome@b20804173c|Default` · ชื่อโฟลเดอร์โปรไฟล์ต้องผ่าน `Test-SafeDirName`
- `Get-LocalState` / ลายเซ็นรายชื่อ / อีเมลจาก Preferences / cache.json ใช้ทางเดียวกับโฟลเดอร์หลัก (อ่านแบบ share · แคชตาม LastWriteTime) → boot อ่าน Local State เพิ่มแค่โฟลเดอร์ละไฟล์ · **ไม่สแกนดิสก์ตอนเปิดโปรแกรม**
- profile object มี `src: { id, label }` · alias/แท็ก/อีเมล/ลิงก์/ดาว/กลุ่ม ใช้ key ใหม่ใน profiles.json ได้ทุกอย่าง
- เปลี่ยน browser ของโฟลเดอร์ = key เปลี่ยน → หน้าเว็บย้ายโน้ตใน `profiles.json` จาก `chrome@id|…` ไป `edge@id|…` เอง · เอาโฟลเดอร์ออก = โน้ตยังอยู่ (เพิ่มกลับ → กลับมาเอง)

**เปิด** — `POST /api/open { browser, dir, src, urls }` · `src` = id ในทะเบียน + browser ต้องตรงกับที่ลงทะเบียน + `dir` ตรง info_cache ตอนนั้น → `<exe> --user-data-dir="<path จากทะเบียน>" --profile-directory="<dir>" "<url>"…` (path ไม่มาจาก body) · `-DryRun` คืน args ไม่เปิดอะไร · หน้าเว็บขึ้น toast 6 วิ "ถ้าบอทจะใช้โปรไฟล์นี้ ให้ปิดหน้าต่างนี้ก่อน" (บอทที่เปิดด้วย `--remote-debugging-port` เกาะหน้าต่างที่คนเปิดไว้ไม่ได้)

**ข้อจำกัด (server ปฏิเสธด้วย · ไม่ใช่แค่ซ่อนปุ่ม)**
- `Read-ProfileTarget` รับ `src` เฉพาะ `/api/open` · `/api/delete-profile` `/api/delete-passwords` `/api/open-settings` ส่ง `src` มา = 400 · `browser:"chrome@…"` = 400 · `/api/new-profile` สร้างในโฟลเดอร์หลักเท่านั้น
- รหัสที่เซฟ (ข้อ 19): นับ/ดูรายการได้ (ทางอ่านสำเนาเดิม ใช้ได้กับทุก user-data root) · ลบไม่ได้
- UI: modal ✏️ ไม่มี "🗑 ลบโปรไฟล์" และลิงก์ "เปลี่ยนชื่อใน Chrome/Edge ↗" · popover 🔑 ไม่มีปุ่มลบ/ลบทั้งหมด + ท้าย "โปรไฟล์บอท ดูได้อย่างเดียว"

**ค้นหา — เบื้องหลัง (2026-12-17 แก้ · เดิมกดปุ่มเท่านั้นและบล็อก server 1–5 วิ)**
- ตัวสแกนรันใน **runspace แยก** (`[runspacefactory]` + `OpenAsync` + `BeginInvoke`) · ส่งเข้าเป็นค่าคงที่ (`$cfg`: ข้อความ + regex อ่านอย่างเดียว) · runspace คืน hashtable ก้อนใหม่ → main loop เห็น `IsCompleted` แล้วทำต่อเองทั้งหมด (คำนวณ added/ignored · auto-add · เขียน extra-dirs.json) → **ไม่มีตัวแปรใช้ร่วมระหว่าง thread** · ฟังก์ชันที่ runspace ใช้ = สำเนาข้อความของฟังก์ชันชุดเดียวกับ server (ไม่มีโค้ดซ้ำ) · เปิด runspace ตอนเริ่มค้น ปิดเมื่อเสร็จ (ไม่ค้าง RAM) · ปิด server ระหว่างค้น = `BeginStop` ไม่รอ
- **ค้นเมื่อ:** (1) ~15 วิหลังเปิด server (2) ผู้ใช้กด 🔄/F5 (`GET /api/profiles?user=1` · โฟกัสหน้าต่างไม่นับ) — (1)(2) ต้องเปิด "เพิ่มอัตโนมัติ" และห่างการค้นครั้งก่อน ≥ 60 วิ (ไม่งั้น log `auto-scan skipped`) (3) กดปุ่ม "ค้นหา" (`?fresh=1` · ผลเก่ากว่า 10 วิ = ค้นใหม่ · ไม่สนสวิตช์/60 วิ) (4) เปิดสวิตช์
- `GET /api/extra-dirs/suggest` ไม่สแกนเอง: มีผลแล้ว = ตอบผลล่าสุด · ยังไม่มี/กำลังค้น = `{ pending:true }` → หน้าเว็บถามซ้ำทุก 0.7 วิ เฉพาะตอน modal เปิด
1. `--user-data-dir` ของ `chrome.exe`/`msedge.exe` ตัวหลัก (ไม่มี `--type=`) ที่รันอยู่ (WMI · นอก LOCALAPPDATA ก็ได้ · รู้ browser จากชื่อ process · `running:true`)
2. BFS ใต้ `%LOCALAPPDATA%` ลึก 3 ชั้นหาโฟลเดอร์ที่มี `Local State` · ไม่ลงไปในโฟลเดอร์ที่เจอแล้ว · ไม่ตาม junction · อ่านไม่ได้ข้ามเงียบ · หยุดสแกนที่ 3.8 วิ / ทั้งหมด 5 วิ (`truncated:true`)
- ตัดทิ้ง: โฟลเดอร์หลัก · `data\` ของ WCR Hub · `LOCALAPPDATA\Temp` · `EBWebView` · `Microsoft\Copilot` · ชั้นที่ชื่อมี `tmp|temp|probe|shot|lighthouse|playwright|headless` หรือขึ้นต้น `cdp-`/`ct-` · (+ `Packages` · `CrashDumps` · browser ค่ายอื่น Brave/Vivaldi/Opera/Yandex/Chromium · `Chrome|Edge Beta/Dev/SxS/Canary` — เปิดด้วย chrome.exe/msedge.exe ไม่ได้/เสี่ยงข้ามเวอร์ชัน)
- เรียง Local State แก้ล่าสุดก่อน → อ่านจำนวนโปรไฟล์ทีละตัว (0 = ข้าม) เก็บได้ 40 · แสดง 15 · item `{ id, path, display, browser, label, profiles, names (≤3), modified, running, added, ignored }` · `display` ย่อ `%LOCALAPPDATA%`/`%USERPROFILE%`
- วัดจริง (เครื่องฟิวส์ 2026-12-17): สแกน 824 โฟลเดอร์ · เจอ 8 · ~1.3 วิ · หลังย้ายเป็นเบื้องหลัง: 825 โฟลเดอร์ · 8 ตัว · สแกน 1.8 วิ (wall 2.1 วิ) · `/api/boot` ระหว่างนั้น median 21 ms สูงสุด 113 ms (ไม่รอการสแกน)

**เพิ่มบอทใหม่อัตโนมัติ (auto-add · ค่าเริ่ม = เปิด)** — เจ้าของ: "ลงบอทตัวที่ 4 5 6 ต้องเพิ่มเองเหรอ ทำให้เข้าเองไม่ได้เหรอ"
- ค้นเสร็จ + `auto:true` → เพิ่มทุกตัวที่ค้นเจอ (ตัวกรองเดียวกับค้นหา · มีโปรไฟล์ ≥ 1) ที่ยังไม่อยู่ในทะเบียน และ**ไม่อยู่ใน `ignored`** · ป้าย = กติกาเดียวกับ `label` ข้างบน · ชนกับป้ายที่มีแล้ว → `<แม่>/<ชื่อโฟลเดอร์>` (เช่น `my-bot/chrome-profile-2`) · ยังชน → เติม ` 2` · browser เดาแบบเดิม
- ครบ 20 → ข้ามที่เหลือ + log `auto-add: n skipped (max 20 dirs)` · log `auto-add: n added (<id>,…)` (ไม่มีชื่อโฟลเดอร์)
- **รายการข้าม:** ✕ เอาออก และ 🗑 ลบทิ้ง = จด path ลง `ignored` · เพิ่มกลับเอง (วาง path / ＋ เพิ่ม) = ลบออกจาก `ignored`
- **แจ้งหน้าเว็บ:** server จำ id ที่เพิ่มไว้ในหน่วยความจำ → ส่ง `botNotice: { n, ids, labels, items }` **ครั้งเดียว** ไปกับคำตอบแรกที่ถามมา: `/api/boot` · `/api/profiles` · `/api/ping` · `/api/extra-dirs*` → หน้าเว็บรีโหลดรายชื่อ แล้ว toast 8 วิ "🤖 เจอบอทใหม่ n ตัว · <ป้าย ≤3>" + ปุ่ม "ดู" (เปิด modal) แทน toast "เจอโปรไฟล์ใหม่" · ไม่เพิ่ม polling: ping 30 วิเดิม (โหมดเบราว์เซอร์) + ถามครั้งเดียวหลังเปิดหน้า 24 วิ / หลังกด 🔄 7 วิ / หลังเปิดสวิตช์ 6 วิ · โหมด host ได้ตอนโฟกัสหน้าต่าง (รีโหลดเองอยู่แล้ว)
- **สวิตช์:** `PUT /api/extra-dirs/auto { on }` (server เขียน extra-dirs.json เอง) · ปิด = ไม่ค้นเองเลย (กลับเป็นแบบกดค้นหาเอง) · เปิด = ค้นทันที

**ลบบอททิ้งทั้งโฟลเดอร์ (🗑 · 2026-12-17)** — เจ้าของ: "บางทีก็เผลอสร้างผิดมา" · ต่างจาก ✕ (เอาออกจากรายการเฉยๆ)
- `POST /api/delete-bot { id }` · **path มาจากทะเบียนเท่านั้น** (body มีแค่ id) · ไม่อยู่ในทะเบียน = 404 · ไม่ยอม (400): โฟลเดอร์หลัก Chrome/Edge (จริง+ทดสอบ) · ใต้ `data\` · โฟลเดอร์ที่ครอบ `data\`/`app\`/โฟลเดอร์หลัก/`%LOCALAPPDATA%`/`%APPDATA%`/`%USERPROFILE%` · ตื้นกว่า `X:\a\b` · โฟลเดอร์หายไปแล้ว (ให้กด ✕ แทน)
- **กำลังใช้อยู่ = 409 `{ running:true }`:** `chrome.exe`/`msedge.exe` ตัวหลัก (ไม่มี `--type=`) ที่ `--user-data-dir` ชี้โฟลเดอร์นี้ (ตัวจับคู่เดียวกับข้อ 18 แต่เทียบ path นี้ · อ่าน command line ไม่ได้ = ถือว่าใช้อยู่) · เช็คก่อน + หลังเขียน meta · ย้ายไม่ได้ (ไฟล์ถูกเปิด) = 409 เหมือนกัน
- ย้ายทั้งโฟลเดอร์ไป `data\trash\bot-<browser>-<id>-yyyyMMdd-HHmmss\ud\` + `meta.json` `{ kind:"bot", id, browser, label, path, profiles, deletedAt }` (ไดรฟ์เดียวกัน = rename ทันที · ข้ามไดรฟ์ = `Move-DirSafe` คัดลอก→เทียบจำนวน+ขนาด→ลบต้นทาง แบบข้อ 18 · โฟลเดอร์ใหญ่ข้ามไดรฟ์ server จะค้างระหว่างคัดลอก) · เก็บ **30 วัน** ล้างรอบเดียวกับข้อ 18 · แล้วเอาออกจากทะเบียน + จดลง `ignored` · `-DryRun` คืนแผนไม่ย้าย · แท็ก/โน้ตใน profiles.json ไม่ลบ (กู้คืนแล้ว id เดิม → กลับมาเอง)
- **กู้คืน:** ⚙ → ถังขยะ (แถว "🤖 <ป้าย> · บอททั้งโฟลเดอร์ n โปรไฟล์" + path) หรือ toast เลิกทำ 10 วิ → `POST /api/restore-profile { trashId }` (server ส่งต่อ) · ที่เดิมมีไฟล์/โฟลเดอร์อยู่แล้ว = 409 ไม่ทับ · ทะเบียนเต็ม 20 = 400 · ย้ายกลับที่เดิม → ลงทะเบียนกลับ (ป้าย/browser เดิม) → ลบออกจาก `ignored`
- ลบ**ทีละโปรไฟล์**ในโฟลเดอร์บอทยังทำไม่ได้ (ข้อจำกัดข้างบนเหมือนเดิม)

**UI**
- ⚙ → "🤖 เบราว์เซอร์อื่น / บอท (n)" (ทั้งโหมด host และเบราว์เซอร์) → modal: สวิตช์ "เพิ่มบอทใหม่อัตโนมัติ" (บนสุด · tooltip อธิบาย) → รายการปัจจุบัน (สลับ Chrome/Edge ด้วยไอคอน · ชื่อป้ายแก้ในแถว Enter/blur บันทึก Esc ยกเลิก · ป้าย "ใหม่" = เพิ่มเองเมื่อกี้ · จำนวนโปรไฟล์ / ⚠ ไม่พบ · ชี้แถวแล้วโผล่ ✕ เอาออก = ยืนยันในแถว "ไฟล์ของบอทไม่ถูกแตะ · ไม่เพิ่มกลับเองอีก" และ 🗑 "ลบบอทนี้ทิ้ง" = ยืนยันในแถวสีแดง: ป้าย · path · n โปรไฟล์ · "ย้ายทั้งโฟลเดอร์ลงถังขยะ กู้คืนได้ 30 วัน" · ได้ 409 = กล่องส้มข้อความเดียวกับ `RUN_NOTE` (Task Manager) + ปุ่ม "ลองอีกครั้ง") → ช่องวาง path + ＋ + ปุ่ม "ค้นหา" → กล่องล่าง: ผลค้นหา (ไอคอน browser · ชื่อ · ● เปิดอยู่ · path · n โปรไฟล์ · ใช้ล่าสุด · ＋ เพิ่ม / ✓ · ไม่รวมตัวที่เอาออกไว้) + หมวด "เอาออกไว้ · ไม่เพิ่มอัตโนมัติ (n)" (แสดงแม้ยังไม่กดค้นหา · ＋ เพิ่ม = เอากลับ · โฟลเดอร์หายแล้ว = "ไม่พบโฟลเดอร์แล้ว" ปุ่มกดไม่ได้) · เพิ่ม/เอาออก/แก้/ลบ → รีโหลดรายชื่อทันที · ลบเสร็จ toast 10 วิ "ลบบอท <ป้าย> แล้ว · อยู่ในถังขยะ 30 วัน · [เลิกทำ]"
- แถวโปรไฟล์บอท: ป้าย `🤖 <label>` หลังชื่อ (tooltip = path) · ค้นด้วยชื่อป้ายได้ · ตัวกรอง browser มีปุ่ม 🤖 n (โผล่เมื่อมีโปรไฟล์บอท · settings `browser:"bot"`) · Chrome/Edge ยังนับรวมโปรไฟล์บอทตาม browser
- `hub.profiles()` (แอปใน iframe) มี `src`
- mock: ตัวอย่าง 2 โฟลเดอร์ (3 โปรไฟล์ 🤖) + ผลค้นหา 4 รายการ (path สมมติ) · `&bots=0` เริ่มแบบไม่มี · report-bot อยู่ใน "เอาออกไว้" · ค้นหา = pending ~1.2 วิ · กด 🔄 = จำลอง auto-add (line-helper) · `&botnew=1` = เปิดหน้ามาเจอ toast บอทใหม่ · my-bot "เปิดอยู่" → 🗑 ได้ 409

**ทดสอบแล้ว (scratch · `-DryRun` · `WCRHUB_*_USERDATA` ชี้ scratch):** เพิ่ม: relative/UNC/ไม่มีโฟลเดอร์/ไม่มี Local State/โฟลเดอร์โปรไฟล์ข้างใน/User Data หลัก (จริง+ทดสอบ)/ใต้ data/browser ผิด/ชื่อยาว = 400 · ซ้ำ (ตัวพิมพ์ต่าง) = 409 · ครบ 20 = 400 · key เดิมไม่เปลี่ยน · key บอท + src + อีเมล · open DryRun ได้ `--user-data-dir` ถูก · src/browser/dir ผิด = 400 · ลบโปรไฟล์/ลบรหัส/หน้าตั้งค่า/สร้างโปรไฟล์ในโฟลเดอร์บอท = 400 · แก้ป้าย/browser · เอาออก (ไฟล์บอทไม่ถูกแตะ — mtime เดิมทุกไฟล์) · token ผิด 403 · ค้นหา %LOCALAPPDATA% จริง (อ่านอย่างเดียว) · พิมพ์ค้น 203 โปรไฟล์ median 7.8 ms

**ทดสอบแล้ว — auto-add / ลบทิ้ง (2026-12-17 · scratch · `WCRHUB_*_USERDATA` + `WCRHUB_SCAN_ROOT` ชี้ scratch · สแกน 8,429 โฟลเดอร์ ~3.1 วิ):** เพิ่มเอง 3 ตัวที่ ~17.6 วิหลังเปิด (ข้าม `tmp-*` และโฟลเดอร์ 0 โปรไฟล์) · `botNotice` มากับ ping ครั้งเดียว ครั้งต่อไปไม่มี · ระหว่างสแกน `/api/boot` 126 ครั้ง สูงสุด 87 ms (ปกติ ~15–20 ms) · ✕ → path ลง `ignored` · กดค้นหา (auto เปิด) ไม่เพิ่มกลับ (`ignored:true`) · ＋ เพิ่มเอง → ออกจาก `ignored` · กด 🔄 ภายใน 60 วิ = ข้าม · หลัง 60 วิ = ค้น · 24 ตัว: เพิ่ม 17 จนครบ 20 ข้าม 3 (log) · สวิตช์ปิด (ไฟล์ `auto:false`) → กด 🔄 หลัง 60 วิ ไม่ค้น ไม่เพิ่ม · เปิดกลับ = ค้นทันที เพิ่มตัวใหม่ 1 ไม่เพิ่มตัวที่ ✕ · body ผิด 400 · token ผิด 403 · ลบทิ้ง: id ผิด 400 · id ไม่มี 404 · ลบโปรไฟล์ในโฟลเดอร์บอท 400 · process ปลอมชื่อ `chrome.exe` (สำเนา powershell.exe ใน scratch) ที่ `--user-data-dir="<โฟลเดอร์บอท>"` → 409 ไฟล์ไม่ถูกแตะ · ปิดแล้วลบ → 200 โฟลเดอร์ทั้งก้อน (รวมไฟล์ข้างใน) อยู่ใน `trash\bot-…\ud` · หลุดจากทะเบียน · ลง `ignored` · ถังขยะแสดง type bot 30 วัน · กู้คืนตอนที่เดิมมีโฟลเดอร์ = 409 · ลบโฟลเดอร์นั้นแล้วกู้ = 200 ไฟล์กลับที่เดิม ลงทะเบียนกลับ ออกจาก `ignored` โปรไฟล์บอทกลับมาในรายการ · ลงทะเบียนโฟลเดอร์ scratch ที่ครอบ `data\` แล้วสั่งลบ = 400 ไม่มีอะไรย้าย · ไม่ได้ทดสอบ: ย้ายข้ามไดรฟ์ (ใช้ `Move-DirSafe` เดิมของข้อ 18)

## 15. ห้ามทำ (ทุก agent)
- ห้ามสร้าง/แก้ไฟล์นอกโฟลเดอร์ของตัวเองใน `chrome-hub\` (ยกเว้นโฟลเดอร์ทดสอบใน scratchpad ที่ได้รับ)
- ห้ามติดตั้งจริงลง `%LOCALAPPDATA%\WCR-Hub` · ห้ามแก้ Chrome/Edge profile จริง · ห้ามปิด process ที่ตัวเองไม่ได้เปิด
- ห้ามสร้างไฟล์ที่ระดับ `E:\claude code\`
- ทดสอบจบ → ปิดทุก process ที่ตัวเองเปิด (ด้วย pid ที่เก็บไว้)
