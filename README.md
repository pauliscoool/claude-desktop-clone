<p align="center"><img src="assets/logo.png" width="128" alt="Claude Desktop second account logo"></p>

<h1 align="center">Claude Desktop: second account, as its own app</h1>

<p align="center">
  Run a second Claude account next to your main one on Windows. Own window, own login, blue icon, and its own pinnable taskbar button, like Chrome vs Edge.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue.svg"></a>
  <img alt="Platform: Windows 10/11" src="https://img.shields.io/badge/platform-Windows%2010%2F11-0078d4.svg">
  <img alt="No admin rights needed" src="https://img.shields.io/badge/admin-not%20required-success.svg">
</p>

> Unofficial community tool, not affiliated with Anthropic. It does not modify or copy Claude;
> it launches the installed app with a standard Chromium flag.

## Easiest install: let Claude do it

Open Claude (the Code tab), and paste this:

```text
Install the "second Claude account" launcher on this PC. Repo: https://github.com/pauliscoool/claude-desktop-clone
Clone it to %USERPROFILE%\ClaudeProfiles\claude-desktop-clone, read AGENTS.md there, and follow its install steps.
I don't use the terminal, so run everything yourself and tell me what I need to click at the end.
```

## Manual install

1. Install Claude Desktop from [claude.ai/download](https://claude.ai/download).
2. Download this repo (green **Code** button → **Download ZIP**) and extract it somewhere permanent.
3. Double-click **Install.cmd**.

You get **Claude (Account 2)** on the Desktop and in the Start menu. Colour options:
`scripts\Setup.ps1 -Hue 140` (green), `-Hue 280` (purple).

## First sign-in (important)

Use **email + code**, not "Continue with Google". Google sign-in returns through a `claude://` link that Windows
always delivers to your *main* Claude window, so the login would land on the wrong account.

## Pin to the taskbar

Press the Windows key, type `Claude (Account 2)`, right-click it, **Pin to taskbar**.

## Limits

- Cowork (the agent workspace) can run in only one window at a time. Chat and Code work in both.
- Both windows share your `~/.claude` settings and skills.
- Each window is a full app, about 300 MB of memory.

## Uninstall

`scripts\Uninstall.ps1` (add `-RemoveData` to also sign the second account out and delete its history), then unpin the taskbar icon.

## How it works

See [AGENTS.md](AGENTS.md). Fork of [vodongha/claude-desktop-clone](https://github.com/vodongha/claude-desktop-clone) (MIT);
the per-window taskbar identity idea comes from [GiovanniTrevisan/claude-multi-account](https://github.com/GiovanniTrevisan/claude-multi-account).

## License and trademarks

MIT. Copyright (c) 2026 Paul Dimov (pauliscoool), plus the original copyright of vodongha for the upstream fork. See [LICENSE](LICENSE).
Anyone may use and change this, as long as the copyright notices stay in place.

"Claude" and "Anthropic" are trademarks of Anthropic, PBC. This is an unofficial community project; it is not made, endorsed or supported by Anthropic.
The repo logo is original artwork and is not Anthropic's logo.