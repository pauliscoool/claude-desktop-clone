# AGENTS.md — claude-desktop-clone

Context for any AI agent (Claude Code, Codex, …) that installs, debugs or changes this repo.
Humans: see README.md.

## What this is

Windows tool that runs a **second Claude Desktop account side by side** with the main one, as a
separate app: own window, own login, own blue icon, own taskbar button you can pin.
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
3. Read `scripts/*.ps1` (about 300 lines total, no network calls, no admin) so you can tell the user what they do.
4. Run the installer:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\ClaudeProfiles\claude-desktop-clone\scripts\Setup.ps1"
   ```
   It builds `scripts\claude-blue.ico` from Claude's own logo, then creates **Claude (Account 2)** on the Desktop and in the Start menu.
   Optional `-Hue <0-360>` changes the icon colour (default 214 = blue). Re-running is safe.
   If your shell cannot create the Start menu shortcut, ask the user to double-click `Install.cmd` instead.
5. Launch it so the user can see it: `Start-Process "$([Environment]::GetFolderPath('Desktop'))\Claude (Account 2).lnk"`.
6. Verify (see **Verify** below) and report honestly what you checked and what you could not see.
7. Tell the user the manual parts, which only they can do:
   - **Sign in with "email + code", not "Continue with Google".** Google/browser sign-in finishes through a `claude://` link that
     Windows delivers to the *main* Claude window, so the login lands on the wrong account.
   - To pin to the taskbar: press the Windows key, type `Claude (Account 2)`, right-click it, **Pin to taskbar**.

Do not ask the user to open a terminal; you run everything.

## Verify

- Process: `Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" | Where-Object CommandLine -like '*Claude-Account2*'` returns processes.
- Profile data is created in `%APPDATA%\Claude-Account2` (Local Storage, lockfile, …).
- Taskbar identity: the window's `System.AppUserModel.ID` must be `Claude.Account2` (the main window has none). Read it with
  `SHGetPropertyStoreForWindow` + `PKEY_AppUserModel_ID`; the window title should read `Claude (Account 2)`.
- Shortcuts: `(New-Object -ComObject Shell.Application).Namespace(<folder>).ParseName(<file>).ExtendedProperty('System.AppUserModel.ID')` is `Claude.Account2`.
- You cannot screenshot the taskbar from the agent shell reliably; say so rather than claiming it looks right.

## How it works (do not break this)

| Piece | Why |
| :--- | :--- |
| `Get-AppxPackage -Name Claude` → `InstallLocation\app\Claude.exe` | The path contains the version and changes on every update. Never hard-code it. |
| `Start-Process <exe> --user-data-dir="%APPDATA%\Claude-Account2"` | Electron keys its single-instance lock on the data dir, so a different dir = a second window and login. Launching the exe straight from `WindowsApps` works; no copy and no admin. |
| Profile dir must stay under `%APPDATA%` | Cowork's VM service looks for its image there and ignores `--user-data-dir`. |
| `Launch-Claude.ps1` stays resident and calls `SHGetPropertyStoreForWindow` on the profile's `Chrome_WidgetWin_1` windows | Store-package windows share one AppUserModelID, so they group under one taskbar button. Setting `PKEY_AppUserModel_ID` (+ relaunch command/name/icon) and `WM_SETICON` from outside the process gives this profile its own button. Re-stamped every 1.5 s because the app can reset its title. It exits when the profile closes. |
| Shortcuts get `System.AppUserModel.ID = Claude.Account2` | Matches the window, so a pinned shortcut and the open window are one button. The string lives in `Launch-Claude.ps1` and `Setup.ps1`; keep them identical (`tests/Test-Scripts.ps1` checks). |
| `New-BlueIcon.ps1` builds the `.ico` by hand (PNG frames) | `Icon.Save()` drops the colour plane and gives a grey icon; `ExtractAssociatedIcon` only returns 32 px (blurry). The source is the 1240 px logo inside the package, recoloured by hue shift; nothing is stored in git. |

## Gotchas

- **Never copy or patch the Claude files.** Everything under `WindowsApps\Claude_*` is protected by the Store; the `--user-data-dir` approach needs none of it.
- **Cowork VM**: only one profile can run the Cowork workspace at a time (`HYPERVISOR_SERVICE_ERROR` otherwise). Chat and Code work in both windows.
- **Settings are shared**: both windows read `~/.claude` (skills, CLAUDE.md, plugins). To separate them, set `CLAUDE_CONFIG_DIR` before `Start-Process` in `Launch-Claude.ps1`. Not done by default.
- **Old Squirrel install leftovers** in `%LOCALAPPDATA%\AnthropicClaude` can cause sign-in loops after the move to the Store version. Warn the user; only delete it if they say yes.
- **Several accounts**: each must be a real account of the user's. Do not use this to share one login between people.
- Windows-only and built on undocumented shell behaviour; a Claude update can change it. If the second window stops getting its own taskbar button, check that the window class is still `Chrome_WidgetWin_1`.

## Uninstall

`scripts\Uninstall.ps1` removes the shortcuts and icon (add `-RemoveData` to also delete the second account's profile and sign it out). Tell the user to Unpin the taskbar icon by hand.

## Conventions for changing the code

- PowerShell 5.1-compatible (the shortcuts call `powershell.exe`), no admin, no third-party dependencies, no network calls.
- Resolve paths with `$env:USERPROFILE`, `$env:APPDATA`, `[Environment]::GetFolderPath(...)`; never `C:\Users\<name>`.
- Idempotent: re-running `Setup.ps1` just refreshes.
- Run `pwsh tests/Test-Scripts.ps1` before committing. CI runs it plus PSScriptAnalyzer.
- Fork of [vodongha/claude-desktop-clone](https://github.com/vodongha/claude-desktop-clone) (MIT). Taskbar-identity idea credited to
  [GiovanniTrevisan/claude-multi-account](https://github.com/GiovanniTrevisan/claude-multi-account).
- Commit to `master`; no develop branch, no deploy step.
