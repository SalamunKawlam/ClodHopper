# Installs ClodHopper for Windows, or updates it. Paste this into PowerShell:
#   irm https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.ps1 | iex
#
# It needs no administrator rights and changes no security setting. ClodHopper then runs as
# scripts, in the PowerShell that comes with Windows, instead of as an exe. What this does:
#   1. downloads ClodHopper.scripts.zip from the newest release on GitHub
#   2. unpacks it to %LOCALAPPDATA%\Programs\ClodHopper
#   3. adds ClodHopper to the Start menu, and opens it
# To remove it, delete that folder and the Start menu entry.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'      # the progress bar makes downloads slow
    $from = 'https://github.com/SalamunKawlam/ClodHopper/releases/latest/download/ClodHopper.scripts.zip'
    $programs = Join-Path $env:LOCALAPPDATA 'Programs'
    $dir = Join-Path $programs 'ClodHopper'
    $id = [guid]::NewGuid().ToString('N')
    $new = "$dir.$id.new"; $old = "$dir.$id.old"; $zip = "$dir.$id.zip"
    $system = Join-Path $env:WINDIR 'System32'
    $ps = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'
    try {
        if ($env:OS -ne 'Windows_NT') { throw 'This installs the Windows version. For a Mac, see https://github.com/SalamunKawlam/ClodHopper' }
        # Can it compile there? With the same folder for that as Claude-Accounts.ps1 uses.
        $check = @'
if ($env:TEMP -match '[^\x00-\x7F]') { try { $env:TEMP = $env:TMP = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($env:TEMP).ShortPath } catch { } }
if ($env:TEMP -match '[^\x00-\x7F]') {
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $only = New-Object Security.AccessControl.DirectorySecurity
        $only.SetOwner($me); $only.SetAccessRuleProtection($true, $false)
        $only.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $me, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        $plain = Join-Path $env:ProgramData ('ClodHopper-' + $me)
        [void][IO.Directory]::CreateDirectory($plain, $only)
        if ([IO.Directory]::GetAccessControl($plain).GetOwner([Security.Principal.SecurityIdentifier]) -eq $me) { $env:TEMP = $env:TMP = $plain }
    } catch { }
}
try { Add-Type 'public class ClodHopperCheck { public static int One() { return 1; } }' -ErrorAction Stop } catch { exit 1 }
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage' -or (Get-ExecutionPolicy) -in 'Restricted', 'AllSigned') { exit 1 }
'@
        & $ps -NoProfile -ExecutionPolicy Bypass -Command $check
        if ($LASTEXITCODE) { throw "PowerShell on this PC can't run this version. Try ClodHopper.exe from https://github.com/SalamunKawlam/ClodHopper/releases" }

        Write-Host 'Downloading ClodHopper...'
        New-Item -ItemType Directory -Force $programs | Out-Null
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest $from -OutFile $zip -UseBasicParsing
        Add-Type -AssemblyName System.IO.Compression.FileSystem      # not Expand-Archive: that is a script itself
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $new)
        if (-not (Test-Path -LiteralPath "$new\Claude-Accounts.ps1")) { throw 'The download is not complete. Please try again.' }

        # The version before stays until the new one is in its place.
        if (Test-Path -LiteralPath $dir) {
            try { [IO.Directory]::Move($dir, $old) } catch { throw 'ClodHopper is open. Close it, then run this again.' }
        }
        try { [IO.Directory]::Move($new, $dir) } catch { if (Test-Path -LiteralPath $old) { [IO.Directory]::Move($old, $dir) }; throw }

        # conhost keeps the console out of the way, also when Windows Terminal is the usual one.
        # A shortcut can't be saved in a folder with letters from outside this PC's own language
        # (from the user's name, say). So it's made elsewhere then, and copied.
        $menu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
        New-Item -ItemType Directory -Force $menu | Out-Null
        $entry = Join-Path $menu 'ClodHopper.lnk'
        $made = $(if ($menu -match '[^\x00-\x7F]') { Join-Path $env:ProgramData "ClodHopper.$id.lnk" } else { $entry })
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut($made)
        $link.TargetPath = Join-Path $system 'conhost.exe'
        $link.Arguments = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"& (Join-Path `$env:LOCALAPPDATA 'Programs\ClodHopper\Claude-Accounts.ps1')`""
        $link.IconLocation = '%LOCALAPPDATA%\Programs\ClodHopper\ClaudeAccounts.ico,0'
        $link.WindowStyle = 7      # minimized until it hides itself
        $link.Description = 'Switch Claude accounts, keep coding sessions'
        $link.Save()
        if ($made -ne $entry) { [IO.File]::Copy($made, $entry, $true); [IO.File]::Delete($made) }
        Start-Process $entry
        Write-Host 'Done. ClodHopper is opening, and it is in your Start menu from now on.' -ForegroundColor Green
    } catch {
        Write-Host "ClodHopper was not installed: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        foreach ($x in $zip, $new, $old) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue } }
    }
}
