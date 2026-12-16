# host/ — the floating window (DESIGN §16, §16b)

A borderless WebView2 window, a tray icon and the `Ctrl+Alt+Space` hotkey. It runs `server\hub.ps1 -NoBrowser -HostPid <pid>`
and shows the page from its `URL=` line.

There are two versions:
- **`WcrHub.ps1` — the version in use.** Windows PowerShell 5.1 script. Smart App Control blocks unsigned exes on the owner's PC, so this is the main path (§16b).
- `WcrHub.cs` + `build.ps1` + `app.manifest` — the same program as a C# exe. Keep it for the day we have a code-signing certificate. Do not run it on a PC with Smart App Control on.

## WcrHub.ps1

```
conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File <app>\host\WcrHub.ps1 [args]
```
It uses only what §16b allows: `Add-Type -Path` on the Microsoft-signed WebView2 DLLs in `lib\`, framework assemblies,
short Win32 P/Invoke signatures (`Add-Type -MemberDefinition`) and PowerShell code. All the program logic is PowerShell.

| arg | meaning |
|---|---|
| `--background` | start hidden (autostart). Implies `--delay 20` |
| `--delay <sec>` | the tray and hotkey work at once. The server and WebView2 wait this long. A hotkey press, tray click or second launch starts them at once. Init runs at BelowNormal priority, then goes back to Normal |
| `--app <dir>` / `--data <dir>` | AppRoot (default: the parent of `host\`) / DataRoot (default `%LOCALAPPDATA%\WCR-Hub\data`) |
| `--quit` | close the running instance |
| `--runname <name>` | test only: use this HKCU Run value name instead of `WCR Hub` |
| `--server inproc\|process` | `inproc` (default): hub.ps1 runs in a background runspace of the same process. `process`: hub.ps1 runs as a hidden child powershell.exe |
| `--gpu` | turn on GPU rendering (off by default, see the numbers below) |
| `--debug` | turn on DevTools, the right-click menu and browser shortcuts |

- **Single instance per DataRoot:** the named mutex is `Local\WCRHub.Single` (other DataRoots add a hash suffix). A second launch sets `Local\WCRHub.Show…` and exits (~1 s). `--quit` sets `Local\WCRHub.Quit…`.
- **Hotkey:** PS 5.1 classes cannot implement `IMessageFilter`, because its method has a `ref` parameter. So a background runspace thread calls `RegisterHotKey(hWnd = 0)` and waits with `MsgWaitForMultipleObjects` on its own message queue and on the show, quit and stop events. When something arrives, it calls `Form.BeginInvoke` and the UI thread handles it. The `.lnk` Hotkey fallback is not needed. The key comes from `settings.json` `"hotkey"`.
- **Autostart:** the HKCU Run value is `"%WINDIR%\System32\conhost.exe" --headless powershell.exe … -File "<this script>" --background`. It is written with the expanded path and adds any `--app`, `--data`, `--runname`, `--server` and `--gpu` you used.
- **Page → host messages:** `hide` · `drag` · `resize {edge}` (system move/size loop through `WM_NCLBUTTONDOWN` + HT codes) · `quit` · `autostart {on}` · `pin {on}` · `modal {on}`. `size` is ignored now that the user can resize the window. **Host → page:** `shown` · `hidden` · `state {autostart, hotkey, hotkeyOk}`.
- **Hide on Deactivate** does not happen while the window is pinned, a modal is open or a move/resize is in progress.
- **Window size:** the user can resize the window. The minimum is 720×480 DIPs. The last size (in DIPs) and the position for each monitor are saved in `<DataRoot>\window.json` when a move or resize ends. They are restored on show and clamped to the working area of the monitor under the mouse.
- **Log:** `<DataRoot>\host.log` is overwritten at each start. It has startup stages with private bytes, the time from request to shown for each part, and a `deactivate -> <process>` line that says which app took the foreground.

### Measured 2026-12-16 (Win11, 150% + 100% monitors, WebView2 159, real AppRoot + server)
| | result | target |
|---|---|---|
| server mode | inproc: host+server **~140 MB** in one process · process: host 102 + server 109 = **211 MB** | lighter one → **inproc** |
| cold start → hidden-ready | 2.3–3.9 s from process start (PowerShell itself takes 1.1–1.6 s before the script runs) | – |
| show once loaded (hotkey → visible + focused) | 66–91 ms typical, 110–116 ms sometimes; first show after start 140–170 ms | < 100 ms |
| RAM hidden (Low, 10 s) | **~247–276 MB** (host ~140–160 · browser 41 · renderer 30–38 · gpu 15–26 · storage 7 · crashpad 3) | ≤ 150 MB ✗ |
| RAM shown | **~243–255 MB** (with `--gpu`: **~505 MB**, of which the GPU process is ~250 MB) | ≤ 250 MB ≈ |
| idle CPU hidden, 30 s | 0.05–0.27 s CPU over all processes (≤ 0.05 % of the machine) | ~0 ✓ |
| `--delay` window | host only, ~100 MB, 0 CPU | – |

The hidden target of 150 MB cannot be reached with this stack. An idle `powershell.exe` alone is ~54 MB private. WinForms, WebView2 interop and the scripts bring the host to ~140 MB. The WebView2 processes need ~100 MB more at minimum.

## WcrHub.cs (future signed exe)
```
powershell -NoProfile -ExecutionPolicy Bypass -File host\build.ps1 [-OutDir <dir>]   # default host\bin\
```
This build uses the in-box `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe` (C# 5) and copies the 3 WebView2 DLLs from `lib\` (version in `lib\VERSION.txt`).
On a PC with **Smart App Control = On**, Windows blocks the unsigned exe (Code Integrity event 3077, "did not meet the Enterprise signing level").
Not having Mark-of-the-Web does not help. The exe needs a trusted code-signing certificate before it can be used there. Until then, use `WcrHub.ps1`.
