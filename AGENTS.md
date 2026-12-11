# AGENTS.md — claude-desktop-clone

Context for any AI agent (Claude Code, Codex, …) that installs, debugs or changes this repo.
Humans: see README.md.

## What this is

Windows tool that runs a **second Claude Desktop account side by side** with the main one, as a
separate app: own window, own login, own **icon in any colour you pick**, own taskbar button you can pin.
A local, encrypted **dashboard** (palette, rainbow slider, custom colour, previews, SVG/PNG/ICO export) changes the colour.
It never modifies, copies or repackages Claude; it launches the installed Store app with
Chromium's `--user-data-dir` flag and then stamps a different taskbar identity on that profile's windows.

## If the user asked you to INSTALL it

Windows 11 + Claude Desktop (from claude.ai/download) must be installed. No admin rights needed.

1. Check Claude is installed: `Get-AppxPackage -Name Claude` returns a package. If not, stop and tell the user to install it.
2. Put the repo somewhere **permanent** (the shortcuts point into it; deleting the folder breaks them):
   ```powershell
   git clone https://github.com/pauliscoool/claude-desktop-clone "$env:USERPROFILE\ClaudeProfiles\claude-desktop-clone"
   ```
   No git? Download the repo ZIP from GitHub and extract it to that same folder instead.
3. Read `scripts/*.ps1` and `scripts/lib/*` (no network calls beyond loopback, no admin) so you can tell the user what they do.
4. Run the installer:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\ClaudeProfiles\claude-desktop-clone\scripts\Setup.ps1"
   ```
   It traces the star from Claude's own logo, renders the icon in `%LOCALAPPDATA%\ClaudeAccount2\icons`, then creates **Claude (Account 2)** on the Desktop and in the Start menu,
   plus **Claude (Account 2) Colors** (the dashboard). Optional `-Color <name|#hex>` picks the first colour (default `blue`). Re-running is safe.
   If your shell cannot create the Start menu shortcut, ask the user to double-click `Install.cmd` instead.
5. Launch it so the user can see it: `Start-Process "$([Environment]::GetFolderPath('Desktop'))\Claude (Account 2).lnk"`.
6. Verify (see **Verify** below) and report honestly what you checked and what you could not see.
7. Tell the user the manual parts, which only they can do:
   - **Sign in with "email + code", not "Continue with Google".** Google/browser sign-in finishes through a `claude://` link that
     Windows delivers to the *main* Claude window, so the login lands on the wrong account.
   - To change the icon colour any time: Start menu → **Claude (Account 2) Colors**. It opens a local window, no browser needed.
   - To pin to the taskbar: press the Windows key, type `Claude (Account 2)`, right-click it, **Pin to taskbar**.

Do not ask the user to open a terminal; you run everything.

## Verify

- Process: `Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" | Where-Object CommandLine -like '*Claude-Account2*'` returns processes.
- Profile data is created in `%APPDATA%\Claude-Account2` (Local Storage, lockfile, …).
- Taskbar identity: the window's `System.AppUserModel.ID` must be `Claude.Account2` (the main window has none). Read it with
  `SHGetPropertyStoreForWindow` + `PKEY_AppUserModel_ID`; the window title should read `Claude (Account 2)`.
- Shortcuts: `(New-Object -ComObject Shell.Application).Namespace(<folder>).ParseName(<file>).ExtendedProperty('System.AppUserModel.ID')` is `Claude.Account2`.
- Dashboard: `powershell -File scripts\Dashboard.ps1 -NoBrowser`, then read `%LOCALAPPDATA%\ClaudeAccount2\dashboard.json` (port, token, SPKI pin). Stop it with `POST /api/shutdown` or kill the process.
- Colour from the command line: `scripts\Set-IconColor.ps1 -Color violet` updates `config.json`, all shortcuts (including a taskbar-pinned one) and the open window within ~2 s.
- You cannot screenshot the taskbar from the agent shell reliably; say so rather than claiming it looks right.

## How it works (do not break this)

| Piece | Why |
| :--- | :--- |
| `Get-AppxPackage -Name Claude` → `InstallLocation\app\Claude.exe` | The path contains the version and changes on every update. Never hard-code it. |
| `Start-Process <exe> --user-data-dir="%APPDATA%\Claude-Account2"` | Electron keys its single-instance lock on the data dir, so a different dir = a second window and login. Launching the exe straight from `WindowsApps` works; no copy and no admin. |
| Profile dir must stay under `%APPDATA%` | Cowork's VM service looks for its image there and ignores `--user-data-dir`. |
| `Launch-Claude.ps1` stays resident and calls `SHGetPropertyStoreForWindow` on the profile's `Chrome_WidgetWin_1` windows | Store-package windows share one AppUserModelID, so they group under one taskbar button. Setting `PKEY_AppUserModel_ID` (+ relaunch command/name/icon) and `WM_SETICON` from outside the process gives this profile its own button. Re-stamped every 1.5 s because the app can reset its title. It exits when the profile closes. |
| Shortcuts get `System.AppUserModel.ID = Claude.Account2` | Matches the window, so a pinned shortcut and the open window are one button. The string lives only in `scripts/lib/Common.ps1` (`tests/Test-Scripts.ps1` fails if it is hardcoded anywhere else). |
| `lib/IconEngine.cs` traces the star outline from the package's 1240 px logo, then draws every icon as vectors | `Icon.Save()` drops the colour plane (grey icon) and `ExtractAssociatedIcon` is only 32 px. Tracing once (cached in `glyph.cache`) lets any colour be rendered crisp at 16–512 px and written as SVG, PNG and a 7-size PNG-frame ICO. Anthropic's artwork is generated on the user's PC and never committed (`*.ico` is gitignored). |
| `lib/ColorLogic.cs`: star colour from background brightness | Brightness B = (0.299R+0.587G+0.114B)/255. B < 0.50 → white star; 0.50–0.62 → dark gray `#34343a`; > 0.62 → black `#0a0a0a`. If that gives under 3:1 WCAG contrast, the better of white/black wins. `dashboard/app.js` mirrors it for live preview; the server is the source of truth. |
| `%LOCALAPPDATA%\ClaudeAccount2\config.json` = the current colour | Written atomically by `IconEngine.Apply`. `Launch-Claude.ps1` watches it and re-stamps the window icon; `Dashboard.ps1` watches it and rewrites shortcut icons (`Update-Shortcuts` in `lib/Common.ps1`, which also finds a taskbar-pinned copy and re-sets its AppUserModelID). |

## Gotchas

- **Never copy or patch the Claude files.** Everything under `WindowsApps\Claude_*` is protected by the Store; the `--user-data-dir` approach needs none of it.
- **Cowork VM**: only one profile can run the Cowork workspace at a time (`HYPERVISOR_SERVICE_ERROR` otherwise). Chat and Code work in both windows.
- **Settings are shared**: both windows read `~/.claude` (skills, CLAUDE.md, plugins). To separate them, set `CLAUDE_CONFIG_DIR` before `Start-Process` in `Launch-Claude.ps1`. Not done by default.
- **Old Squirrel install leftovers** in `%LOCALAPPDATA%\AnthropicClaude` can cause sign-in loops after the move to the Store version. Warn the user; only delete it if they say yes.
- **Several accounts**: each must be a real account of the user's. Do not use this to share one login between people.
- Windows-only and built on undocumented shell behaviour; a Claude update can change it. If the second window stops getting its own taskbar button, check that the window class is still `Chrome_WidgetWin_1`.

## Dashboard security model (do not weaken)

| Control | Detail |
| :--- | :--- |
| Loopback only | `TcpListener(IPAddress.Loopback)` on **48761** (uncommon; next free of 30 if Windows reserved it). Never `0.0.0.0`. |
| Encrypted | TLS 1.2 via `SslStream`, with a **fresh in-memory ECDSA P-256 certificate per run**. Nothing goes into the certificate store. Plain HTTP is never answered. |
| Trust without installing a cert | Edge `--app=` window started with `--ignore-certificate-errors-spki-list=<pin>`: it trusts exactly this run's public key and nothing else. Without Edge the default browser opens and shows a certificate warning (expected). |
| Auth | 256-bit random token in the start URL, exchanged once for an `HttpOnly; Secure; SameSite=Strict` cookie (302 removes it from the URL). Constant-time compare. |
| Anti-rebinding / CSRF | Host must be `127.0.0.1:<port>`; POSTs need a same-origin `Origin` plus `X-Requested-With: ca2`; no CORS headers ever. |
| Input | Colours only via `ColorLogic.NormalizeHex`; bodies ≤ 4 KB, headers ≤ 16 KB, ≤ 32 connections, 5 s timeouts; static files only from a fixed allowlist (no path traversal). |
| Browser hardening | CSP `default-src 'none'` + same-origin script/style/img/connect, `X-Frame-Options: DENY`, `nosniff`, `no-referrer`. The page has no inline script or style. |
| Lifetime | Single instance (mutex); exits when the window closes, on Close, or after 30 min idle. |

`tests/Test-Dashboard.ps1` starts the real server and checks all of the above (37 checks). Run it after touching `DashServer.cs`.

## Uninstall

`scripts\Uninstall.ps1` stops the launcher and dashboard, removes the shortcuts (including a pinned taskbar item) and `%LOCALAPPDATA%\ClaudeAccount2` (add `-RemoveData` to also delete the second account's profile and sign it out). Tell the user to Unpin the taskbar icon by hand.

## Conventions for changing the code

- PowerShell 5.1-compatible (the shortcuts call `powershell.exe`), no admin, no third-party dependencies, no network calls except the loopback dashboard.
- Inline C# is compiled by Windows PowerShell 5.1, so **C# 5 only** (no `$"..."`, `?.`, `out var`, expression-bodied members). Callbacks invoked from non-PowerShell threads must be compiled delegates, not scriptblocks.
- Resolve paths with `$env:USERPROFILE`, `$env:APPDATA`, `[Environment]::GetFolderPath(...)`; never `C:\Users\<name>`.
- Idempotent: re-running `Setup.ps1` just refreshes.
- Run `tests/Test-Scripts.ps1`, `tests/Test-ColorLogic.ps1` (both run in CI), and on Windows `tests/Test-IconEngine.ps1` and `tests/Test-Dashboard.ps1` before committing. CI also runs PSScriptAnalyzer.
- Fork of [vodongha/claude-desktop-clone](https://github.com/vodongha/claude-desktop-clone) (MIT). Taskbar-identity idea credited to
  [GiovanniTrevisan/claude-multi-account](https://github.com/GiovanniTrevisan/claude-multi-account).
- Work on a feature branch and open a PR into `master` of this fork (`gh pr create --repo pauliscoool/claude-desktop-clone --base master`; `gh` defaults to the upstream parent otherwise).
