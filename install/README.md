# ติดตั้ง WCR Hub

```powershell
# ติดตั้ง / อัปเดต (ไม่ต้อง Admin)
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
# ถอน (เก็บข้อมูลผู้ใช้ไว้)
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
# ถอน + ลบข้อมูลผู้ใช้
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall -RemoveData
```

- ติดตั้งที่ `%LOCALAPPDATA%\WCR-Hub` · อัปเดตทับเฉพาะ `app\` · `data\` ไม่ถูกแตะ
- สวิตช์: `-NoShortcut` · `-Source <dir>` · `-InstallRoot <dir>` · `-ShortcutDir <dir>` · `-OldDataFile <file>` (สามตัวหลังไว้เทส)
- ครั้งแรก ถ้ามีข้อมูลสารบัญตัวเก่า (`%LOCALAPPDATA%\chrome-hub\profiles.json`) จะแปลงเป็นรูปแบบ v2 ให้ (ไฟล์เก่าไม่ถูกแตะ)
