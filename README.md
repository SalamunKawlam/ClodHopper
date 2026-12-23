<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-wide-dark.svg">
    <img src="assets/logo-wide.svg" height="56" alt="ClodHopper">
  </picture>
</h1>

Switch Claude accounts, keep coding sessions.

ClodHopper is a small app for people who use Claude Desktop with more than one account. It switches accounts without signing out, and it makes the chats in Claude's **Code** tab show up in every account on your computer.

<p>
  <img src="assets/screenshot-light.png" width="49%" alt="The ClodHopper window in light mode">
  <img src="assets/screenshot-dark.png" width="49%" alt="The ClodHopper window in dark mode">
</p>

> Unofficial. Not made, supported or endorsed by Anthropic. It relies on how Claude Desktop stores its files, so an update to Claude can break it.

## What it does

- **Switches accounts.** Sign in to each account once, then change between them with one click.
- **Syncs Code chats.** Every account gets the chats from every other account. You can also sync only some chats, or copy from one account to another.
- **Joins split chats.** If you continued the same chat in two accounts, the messages from both end up in one thread.
- **Undoes the last sync.** The chat lists are backed up before every sync.
- **Light and dark.** It follows your system setting, or you can pick one.

It does not sync regular claude.ai chats. Those are kept on Anthropic's servers, not on your computer.

## Install

Download the file for your computer from this repository's **Releases** page.

**Windows 10 or 11:** open `ClodHopper.exe`. There is nothing to install. The app isn't signed, so Windows may warn you the first time. If you trust the download, choose **More info**, then **Run anyway**.

**macOS 12 or newer (early test version):** unzip `ClodHopper for Mac.zip` and follow `Read me first.txt`. The Mac version has had much less testing than the Windows one.

Open Claude Desktop and sign in at least once before you start.

## Good to know

- Let any running Claude chat finish first. Claude has to close for a moment while ClodHopper switches or syncs.
- Saved sign-ins stay on your computer, in `%LOCALAPPDATA%\ClaudeAccountSwitcher` on Windows and `~/Library/Application Support/ClaudeAccountSwitcher` on a Mac. Anyone who gets that folder may be able to use your accounts, so never share it.
- To remove ClodHopper, delete the app and that folder. Its chat backups, account names and undo files are in Claude's own data folder (`%APPDATA%\Claude` or a folder in `%LOCALAPPDATA%\Claude-Data` on Windows, `~/Library/Application Support/Claude` on a Mac). Delete everything there whose name starts with `claude-code-sessions_`, with the underscore. Keep `claude-code-sessions` itself: that is Claude's own list of your chats.

## Folders

| Folder | What's in it |
| --- | --- |
| `windows/` | The Windows app (PowerShell and WPF), its build script and its tests |
| `mac/` | The Mac app (Go) and its build script |
| `terminal/` | The older text-only version for Windows: syncs chats, doesn't switch accounts |
| `assets/` | The logo, the script that draws it, and the screenshots |
| `docs/` | The website. On Cloudflare Pages: no build command, output directory `docs` |
| `dist/` | Finished builds. Not stored in the repository |

## Build it yourself

Both builds run on Windows and put the result in `dist/`.

```powershell
# Windows app: needs nothing extra
powershell -ExecutionPolicy Bypass -File windows\Build-Exe.ps1

# Mac app: needs Go 1.26 or newer
powershell -ExecutionPolicy Bypass -File mac\Build-Mac.ps1
```

To run the tests, which use made-up accounts in a temporary folder and never touch your real chats:

```powershell
powershell -ExecutionPolicy Bypass -File windows\tests\Run-Tests.ps1
```

For the Mac code, run `go test .` inside `mac`.

Both apps use the font [Hanken Grotesk](https://github.com/marcologous/hanken-grotesk) under the SIL Open Font License. The license text is next to the font files.

## License

[MIT](LICENSE)
