# WCR Hub

ตัวเปิดโปรไฟล์ Chrome / Edge แบบค้นหาได้ — หน้าต่างลอยกลางจอ ซ่อนที่ถาดมุมขวาล่าง เรียกด้วย `Ctrl+Alt+Space`

- รวมโปรไฟล์ Chrome + Edge · ค้นชื่อ/อีเมล/แท็ก · ติดดาว · กลุ่มแบบต้นไม้ (ลากวาง) · เรียงลำดับ
- แก้อีเมล/แท็กในตารางได้เลย · จัดการแท็ก · ลิงก์ที่เปิดทันทีต่อโปรไฟล์ · สร้างโปรไฟล์ใหม่ (Chrome/Edge)
- ธีม 6 แบบ + สร้างธีมเอง · แท็บแอป (To-do แบบ Kanban) · ต่อยอดได้ด้วย Claude (`/wcr-hub`)

## ติดตั้ง (พนักงานทั่วไป)
1. ดาวน์โหลด https://github.com/fusionwcr/wcr-hub/archive/refs/heads/main.zip แล้วแตกไฟล์ (หรือกดปุ่มเขียว Code → Download ZIP)
2. ดับเบิลคลิก `install\ติดตั้ง WCR Hub.cmd` (หรือรัน `powershell -ExecutionPolicy Bypass -File install\install.ps1`)
3. เสร็จแล้วมีไอคอนที่ถาดมุมขวาล่าง + ช็อตคัท "WCR Hub" ใน Start Menu/Desktop
- อัปเดต = ติดตั้งทับ (ข้อมูลแท็ก/ดาว/กลุ่ม/ธีม ไม่หาย) · ถอน = `install.ps1 -Uninstall`
- ไม่ต้องใช้สิทธิ์ Admin · ไม่ต้องติดตั้งโปรแกรมเพิ่ม (ใช้ PowerShell + WebView2 ที่มีใน Windows 11)

## โครงสร้าง
| โฟลเดอร์ | คืออะไร |
|---|---|
| `host/` | ตัวคุมหน้าต่างลอย + ถาด + คีย์ลัด (`WcrHub.ps1`) · `lib/` = WebView2 SDK ของ Microsoft · `WcrHub.cs` = รุ่น .exe สำรองไว้ใช้เมื่อมีใบรับรองเซ็นโปรแกรม |
| `server/hub.ps1` | หลังบ้าน (localhost) อ่านโปรไฟล์ · เปิดโปรไฟล์ · บันทึกข้อมูล |
| `web/` | หน้าตาโปรแกรม (HTML/CSS/JS ไม่มี library) · เปิดทดสอบได้ที่ `web/index.html?mock=1` |
| `themes/` | ธีมติดเครื่อง (.json) + ลายตกแต่ง |
| `apps/` | แอปในแท็บ (เช่น `kanban/`) |
| `install/` | ตัวติดตั้ง |
| `brand/` | โลโก้ + ไอคอน |
| `DESIGN.md` | สเปกเต็ม (API · รูปแบบข้อมูล · ความปลอดภัย · กติกาความเร็ว) — อ่านก่อนแก้ |

ข้อมูลของผู้ใช้แต่ละคนอยู่ที่ `%LOCALAPPDATA%\WCR-Hub\data\` (ไม่อยู่ใน repo)

## ต่อยอด
ส่งลิงก์ repo นี้ให้ Claude Code อ่าน (มี `CLAUDE.md` บอกวิธีทำงานไว้) หรือพิมพ์ `/wcr-hub <อยากได้อะไร>` · แอปใหม่ = โฟลเดอร์ใน `apps\` · ธีมใหม่ = ไฟล์ .json ใน `themes\` · ดูกติกาใน `DESIGN.md`
