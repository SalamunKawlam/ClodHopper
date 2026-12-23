Switch Claude Desktop between your accounts, and keep your Code-tab chats in all of them.

**Windows 10 or 11:** download `ClodHopper.exe` and open it. It isn't signed, so Windows may warn you the first time. If you trust it, choose **More info**, then **Run anyway**.

If Smart App Control blocks it, leave that on and paste this into PowerShell instead:

```powershell
irm https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.ps1 | iex
```

**macOS 12 or newer (early test version):** paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.sh | sh
```

Or download `ClodHopper.for.Mac.zip` and follow `Read me first.txt`.

`ClodHopper.scripts.zip` is what the Windows line above downloads. You don't need it yourself.

Unofficial. Not made, supported or endorsed by Anthropic.
