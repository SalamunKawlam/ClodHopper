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

**Windows 10 or 11:** download `ClodHopper.exe` from the [Releases page](https://github.com/SalamunKawlam/ClodHopper/releases) and open it. There is nothing to install. The app isn't signed, so Windows may warn you the first time. If you trust the download, choose **More info**, then **Run anyway**.

If Smart App Control blocks it, leave that on and paste this into PowerShell instead. This version runs in the PowerShell that comes with Windows, so there is no unsigned app file to block:

```powershell
irm https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.ps1 | iex
```

**macOS 12 or newer (early test version):** paste this into Terminal. macOS blocks the app when a browser downloads it, but not when it is installed this way:

```sh
curl -fsSL https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.sh | sh
```

Or download `ClodHopper.for.Mac.zip` from the [Releases page](https://github.com/SalamunKawlam/ClodHopper/releases), unzip it, drag ClodHopper into Applications and open it. macOS blocks it the first time. If you trust the download, open System Settings, then **Privacy & Security**, scroll down to **Security** and click **Open Anyway**.

The Mac version has had much less testing than the Windows one.

The PowerShell and Terminal lines download the newest release and open it. They need no administrator rights and change no security settings. Paste the line again to update. You can read them first: [install.ps1](docs/install.ps1), [install.sh](docs/install.sh).

When a newer version is out, a small dot shows on the menu at the top left (on a Mac, the ClodHopper name). Choose **Update** there, and ClodHopper downloads it, closes, and opens again as the new version. To find out, it asks GitHub for the newest version number shortly after you open it, at most once a day. It sends nothing about you or your chats. You can also choose **Check for updates** any time.

Open Claude Desktop and sign in at least once before you start.

## Good to know

- Let any running Claude chat finish first. Claude has to close for a moment while ClodHopper switches or syncs.
- Saved sign-ins stay on your computer, in `%LOCALAPPDATA%\ClaudeAccountSwitcher` on Windows and `~/Library/Application Support/ClaudeAccountSwitcher` on a Mac. Anyone who gets that folder may be able to use your accounts, so never share it.
- To remove ClodHopper, delete the app and that folder. If you installed it with one line on Windows, the app is `%LOCALAPPDATA%\Programs\ClodHopper` and the ClodHopper entry in the Start menu. If your Windows username has letters from another language, there can also be a folder in `C:\ProgramData` whose name starts with `ClodHopper-`. Its chat backups, account names and undo files are in Claude's own data folder (`%APPDATA%\Claude` or a folder in `%LOCALAPPDATA%\Claude-Data` on Windows, `~/Library/Application Support/Claude` on a Mac). Delete everything there whose name starts with `claude-code-sessions_`, with the underscore. Keep `claude-code-sessions` itself: that is Claude's own list of your chats.

## Folders

| Folder | What's in it |
| --- | --- |
| `windows/` | The Windows app (PowerShell and WPF), its build script and its tests |
| `mac/` | The Mac app (Go), its build script, and the scripts that sign and test it on a Mac |
| `terminal/` | The older text-only version for Windows: syncs chats, doesn't switch accounts |
| `assets/` | The logo, the script that draws it, and the screenshots |
| `docs/` | The website and the one-line installers. On Cloudflare Pages: no build command, output directory `docs` |
| `.github/` | Builds, signs and tests both apps on GitHub |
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

Add `-Scripts` to test the version that the one-line install uses.

For the Mac code, run `go test .` inside `mac`.

GitHub does all of this for every push, on Windows and on Macs. For a new version, push a tag such as `v1.5.1`. GitHub then prepares a draft release with all the files, and you publish it.

Both apps use the font [Hanken Grotesk](https://github.com/marcologous/hanken-grotesk) under the SIL Open Font License. The license text is next to the font files.

## License

[MIT](LICENSE)
