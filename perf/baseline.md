# baseline: Edge --app + PowerShell HttpListener (เครื่องนี้ 20 core / 47 GB, Win11, PS 5.1)
วัดเมื่อ 2026-12-16 · หน้าทดสอบ `../../mockups/chrome-hub-wpf.html` (74 KB) · Edge ปกติของ user เปิดอยู่ระหว่างวัด (profile "Profile 2")

| รายการ | ผล (median ของ 3) |
|---|---|
| Edge --app **cold** (user-data-dir ใหม่) เริ่ม→title ของหน้าขึ้น | **1157 ms** (1132/1157/1168) |
| Edge --app **warm** (dir เดิม) | **1033 ms** (989–1111) |
| มี process msedge ตัวแรกหลัง Start-Process | ~150 ms |
| Tab ปกติใน dedicated profile (warm) | 1123 ms (ไม่ต่างจาก --app) |
| flag `--disable-features=msEdgeSidebarV2,msUndersideButton` (warm) | 1047 ms (ต่างจากไม่ใส่ <100 ms = ไม่มีผล) |
| flag `--no-service-autorun --disable-background-networking` (warm) | 1081 ms (ไม่มีผล) |
| RAM หลังรอ 5 วิ cold: Private / WorkingSet / procs | ~560 MB / ~1015 MB / 15 |
| RAM หลังรอ 5 วิ warm: Private / WorkingSet / procs | ~400 MB (400–635) / ~675 MB (670–975) / 8 (8–9) |
| PS HttpListener: เริ่ม→รับ TCP ได้ | ~0.55–1.06 s (วัดหยาบ: probe loopback retry ทุก ~0.5 s) ; ตอบ request แรก 200 OK ใน ~1.27 s รวมเวลาเปิด Invoke-WebRequest |
| PS server RAM idle | Private 58.5 MB / WS 71.9 MB |
| PS server CPU idle 30 วิ (BeginGetContext+WaitOne) | 0.000 s |

## ข้อค้นพบ
- `HttpListener` ที่ `http://127.0.0.1:<port>/` และ `http://localhost:<port>/` **ทำงานได้โดยไม่ต้อง Admin** (ทดสอบรันแบบไม่ elevate). prefix ต้องตรงกับ Host header (ถ้า bind localhost แล้วยิง 127.0.0.1 จะไม่ตอบ).
- Cold vs warm ต่างกันแค่ ~100–150 ms · first-run ไม่มีหน้า welcome เพราะใส่ `--no-first-run`. Cold ใช้ process/RAM มากกว่า (15 procs) ช่วง 5 วิแรก เพราะสร้างโปรไฟล์ แล้วลดลงมา 8.
- Edge ของ user เปิดอยู่ตลอด จึงเทียบกรณี "ไม่เปิด" ไม่ได้ (ห้ามแตะ). การเปิดเป็น user-data-dir แยกจึงเริ่ม browser process ใหม่เต็ม ไม่แชร์กับ Edge ตัวหลัก.
- WorkingSet รวมหน้า shared ระหว่าง process จึงนับซ้ำ → Private Bytes เป็นตัวเลขที่จริงกว่า.

## วิธีวัด
- script ใน scratch: `srv.ps1` (HttpListener) / `bench2.ps1`. จับเวลา Stopwatch จาก Start-Process; poll `Get-Process msedge` ที่ PID ใหม่ (เทียบ PID ก่อนเปิด) ทุก 10 ms จน MainWindowTitle มี "v3". (รอบแรกใช้ CIM CommandLine poll ช้า ~400 ms/ครั้ง ทำให้ตัวเลขเกิน ~1.8 s — ทิ้ง)
- RAM/จำนวน process นับจาก CIM CommandLine ที่มี user-data-dir ของเรา · ปิดด้วย PID ที่ match เท่านั้น.
- flags: `--no-first-run --no-default-browser-check --disable-extensions --disable-sync --window-size=1120,760`.
