@echo off
rem ปิดการเซฟรหัสผ่านใหม่ใน Chrome+Edge + ลง LastPass ทุกโปรไฟล์ (ต้องกดยอมรับ Admin) · ย้อนกลับ: ลากไฟล์นี้ไปรันพร้อม -Revert
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%~dp0password-save.ps1\" %*')"
