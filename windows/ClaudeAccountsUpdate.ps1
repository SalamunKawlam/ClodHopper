# Puts an update in place once ClodHopper has closed, and opens it again. If something
# goes wrong, the version before comes back. Started by Install-Update in Claude-Accounts.ps1.
param(
    [int]$Wait,         # ClodHopper's process
    [string]$New,       # the update, downloaded and checked: "<To>.<id>.new"
    [string]$To         # the exe, or the folder that docs\install.ps1 made
)
$ErrorActionPreference = 'Stop'
$old = $New -replace '\.new$', '.old'

# A virus scanner can hold a file for a moment, so this tries for a while. Works for a folder too.
function Move-Patiently([string]$From, [string]$Dest) {
    $until = (Get-Date).AddSeconds(15)
    while ($true) {
        try { [System.IO.Directory]::Move($From, $Dest); return }
        catch { if ((Get-Date) -gt $until -or -not (Test-Path -LiteralPath $From)) { throw }; Start-Sleep -Milliseconds 300 }
    }
}
function Remove-Quietly([string]$Path) {
    foreach ($i in 1..10) {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        try { Remove-Item -LiteralPath $Path -Recurse -Force; return } catch { Start-Sleep -Milliseconds 300 }
    }
}
# $Said: what ClodHopper tells you once it's open.
function Open-App([string]$Said) {
    $env:CLODHOPPER_UPDATE = $Said
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.UseShellExecute = $true
    if ([System.IO.Directory]::Exists($To)) {
        # As the Start menu entry from docs\install.ps1 does.
        $system = Join-Path $env:WINDIR 'System32'
        $si.FileName = Join-Path $system 'conhost.exe'
        $si.Arguments = "`"$system\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"& (Join-Path `$env:LOCALAPPDATA 'Programs\ClodHopper\Claude-Accounts.ps1')`""
        $si.WindowStyle = 'Minimized'
    } else {
        $si.FileName = $To
        $si.WorkingDirectory = Split-Path -Parent $To
    }
    return [System.Diagnostics.Process]::Start($si)
}

$app = Get-Process -Id $Wait -ErrorAction SilentlyContinue
$closed = $true
if ($app) { try { $closed = $app.WaitForExit(60000) } catch { } }      # not ours to watch: another program has that number by now
if (-not $closed) { Remove-Quietly $New; exit 1 }      # still open: change nothing

try {
    Move-Patiently $To $old
    Move-Patiently $New $To
    $p = Open-App 'done'
    if ($p -and $p.WaitForExit(4000) -and $p.ExitCode) { throw 'The new version stopped right away.' }
} catch {
    if (Test-Path -LiteralPath $old) {
        if (Test-Path -LiteralPath $To) { Remove-Quietly $To }
        Move-Patiently $old $To
    }
    Remove-Quietly $New
    [void](Open-App 'failed')
    exit 1
}
Remove-Quietly $old
