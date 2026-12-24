# Runs the window tests: each one builds the exe and drives its real window
# (off screen) on a pretend PC in the temp folder. The real Claude and your real
# chats are never touched.
#   powershell -ExecutionPolicy Bypass -File Run-Tests.ps1            all tests
#   powershell -ExecutionPolicy Bypass -File Run-Tests.ps1 -Name flow   just one, with its output
# With -Scripts they drive the version docs\install.ps1 installs: no exe, and as on a PC
# with Smart App Control on, where no compiled file may be loaded from the disk.
# With -Still they run as on a PC where Windows' animations are off, like GitHub's own.
param([string]$Name, [string]$World, [switch]$Scripts, [switch]$Still)
$ErrorActionPreference = 'Stop'

if (-not $Name) {
    $github = [bool]$env:GITHUB_ACTIONS      # a small PC that does nothing else
    $cores = [Math]::Max(1, [Environment]::ProcessorCount - $(if ($github) { 0 } else { 2 }))   # leave 2 threads free
    $most = $cores * $(if ($github) { 1 } else { 3 })
    [Diagnostics.Process]::GetCurrentProcess().ProcessorAffinity = [IntPtr][long]([Math]::Pow(2, $cores) - 1)
    $root = Join-Path $env:TEMP ('clodhopper-tests-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $root | Out-Null
    $runs = New-Object System.Collections.Generic.List[object]
    foreach ($f in Get-ChildItem "$PSScriptRoot\scenarios\*.ps1" | Where-Object { -not $Scripts -or $_.BaseName -ne 'opening' }) {      # the first picture is the exe's
        # On a small PC all of them at once would each be too slow.
        while (@($runs | Where-Object { -not $_.Process.HasExited }).Count -ge $most) { Start-Sleep -Milliseconds 200 }
        $n = $f.BaseName
        $p = Start-Process powershell -PassThru -WindowStyle Hidden -RedirectStandardOutput "$root\$n.txt" -RedirectStandardError "$root\$n.err" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Name $n -World `"$root\$n`"$(if ($Scripts) { ' -Scripts' })$(if ($Still) { ' -Still' })"
        [void]$p.Handle   # so ExitCode can be read later
        $runs.Add([pscustomobject]@{ Name = $n; Process = $p })
    }
    $bad = 0
    foreach ($r in $runs) {
        $r.Process.WaitForExit()
        $out = @(Get-Content "$root\$($r.Name).txt")
        $ok = $r.Process.ExitCode -eq 0
        "{0,-8} {1}  ({2} checks passed)" -f $r.Name, $(if ($ok) { 'ok    ' } else { 'FAILED' }), @($out -cmatch 'PASS').Count
        if (-not $ok) {
            $bad++; $out; $err = @(Get-Content "$root\$($r.Name).err"); $err
            if ($github) {      # can be read on the run's page without signing in to GitHub
                $why = (@($out -cmatch 'FAIL') + $err + @('Its last lines:') + @($out | Select-Object -Last 6) | Select-Object -First 30) -join "`n"
                "::error title=$($r.Name)$(if ($Scripts) { ', scripts' })::" + $why.Replace('%', '%25').Replace("`r", '').Replace("`n", '%0A')
            }
        }
    }
    if ($bad) { "$bad failed. Details: $root"; exit 1 }
    # One test makes paths too long for Remove-Item.
    & { param($dir) . "$(Split-Path $PSScriptRoot)\ClaudeAccountsCore.ps1"; Remove-Folder $dir } $root
    'All passed.'
    exit 0
}

$W = $(if ($World) { $World } else { Join-Path $env:TEMP ('clodhopper-test-' + [guid]::NewGuid().ToString('N')) })
& "$PSScriptRoot\New-TestWorld.ps1" $W -Still:$Still | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false
switch ($Name) {
    # A PC where Claude was opened but has no Code chats yet.
    'fresh' { Remove-Item "$W\appdata\Claude\claude-code-sessions", "$W\home\.claude", "$W\appdata\Claude\claude-code-sessions_account-names.json" -Recurse -Force }
    # Accounts nobody has named.
    'rename' { Remove-Item "$W\appdata\Claude\claude-code-sessions_account-names.json" -Force }
    # Saved sign-ins (made up) that belong to different workspaces.
    'orgs' {
        foreach ($l in @('bbbbbbbb-0000-0000-0000-000000000002', ',"lastActiveOrgUuid":"0e000000-0000-0000-0000-00000000000e"'), @('dddddddd-0000-0000-0000-000000000004', ',"lastActiveOrgUuid":"0d000000-0000-0000-0000-00000000000d"'), @('eeeeeeee-0000-0000-0000-000000000005', '')) {
            $dir = "$W\local\ClaudeAccountSwitcher\logins\$($l[0])"
            New-Item -ItemType Directory -Force $dir | Out-Null
            [IO.File]::WriteAllText("$dir\login.json", '{"oauth:tokenCache":"T","lastKnownAccountUuid":"' + $l[0] + '"' + $l[1] + '}', $utf8)
        }
    }
}
$app = Split-Path $PSScriptRoot
Copy-Item "$app\ClaudeAccounts.ico" $W; Copy-Item "$app\fonts" $W -Recurse
& "$W\Build-Exe.ps1" -Out "$W\test.exe" | Out-Null
if (-not (Get-Content "$W\ClaudeAccountsCore.ps1" -Raw).Contains('return [bool]$env:FAKE_CLAUDE_RUNNING')) { throw 'The copy could touch the real Claude; stopping.' }
$H = $W      # what holds the pretend user's folders
if ($Name -eq 'names') {
    # Polish and Chinese letters in the user's name, and PowerShell 7's modules, which this app can't use.
    $H = "$W\" + [char]0x0141 + 'ukasz ' + [char]0x674E + [char]0x660E
    New-Item -ItemType Directory $H, "$H\temp" | Out-Null
    foreach ($d in 'appdata', 'local', 'home') { [IO.Directory]::Move("$W\$d", "$H\$d") }
    $env:TEMP = "$H\temp"; $env:TMP = "$H\temp"
    # Folders have no short names on some PCs, GitHub's among them. Here they never do.
    $env:ProgramData = "$W\programdata"; New-Item -ItemType Directory $env:ProgramData | Out-Null
    foreach ($f in 'Claude-Accounts.ps1', 'ClaudeAccountsCore.ps1') {
        $src = [IO.File]::ReadAllText("$W\$f")
        if (-not $src.Contains('.ShortPath')) { throw "not in the app any more: .ShortPath in $f" }
        [IO.File]::WriteAllText("$W\$f", $src.Replace('.ShortPath', '.Path'), (New-Object Text.UTF8Encoding $true))
    }
    foreach ($m in 'Microsoft.PowerShell.Management', 'Microsoft.PowerShell.Utility') {
        $dir = "$W\ps7\$m"; New-Item -ItemType Directory $dir | Out-Null
        [IO.File]::WriteAllText("$dir\$m.psd1", "@{ ModuleVersion = '7.0.0.0'; GUID = '$([guid]::NewGuid())'; PowerShellVersion = '7.0'; CompatiblePSEditions = @('Core'); CmdletsToExport = @('*') }")
    }
}
# The last line proves the test ran to its end instead of stopping halfway.
[IO.File]::WriteAllText("$H\actions.ps1", "try {`n" + [IO.File]::ReadAllText("$PSScriptRoot\scenarios\$Name.ps1") + "`n'   (reached the end)'`n} catch { 'FAIL: ' + `$_ + `$_.InvocationInfo.PositionMessage }`n", $utf8)
$env:APPDATA = "$H\appdata"; $env:LOCALAPPDATA = "$H\local"; $env:USERPROFILE = "$H\home"
$env:FAKE_CLAUDE_RUNNING = ''
if ($Name -eq 'names') { $env:PSModulePath = "$W\ps7;$env:PSModulePath" }
$run = @{ FilePath = "$W\test.exe" }
if ($Scripts) {
    $dir = "$H\local\ClaudeAccountSwitcher\app\scripts"      # as deep as the exe unpacks them
    New-Item -ItemType Directory -Force $dir | Out-Null
    foreach ($f in 'Claude-Accounts.ps1', 'ClaudeAccountsCore.ps1', 'ClaudeAccountsWorker.ps1', 'ClaudeAccountsUpdate.ps1', 'Native.cs', 'ClaudeAccounts.ico', 'fonts') { Copy-Item "$W\$f" $dir -Recurse }
    $core = [IO.File]::ReadAllText("$dir\ClaudeAccountsCore.ps1"); $was = 'function Test-SmartAppControl {'
    if (-not $core.Contains($was)) { throw "not in the app any more: $was" }
    [IO.File]::WriteAllText("$dir\ClaudeAccountsCore.ps1", $core.Replace($was, "$was return `$true"), (New-Object Text.UTF8Encoding $true))
    $run = @{ FilePath = "$PSHOME\powershell.exe"; ArgumentList = "-NoProfile -ExecutionPolicy Bypass -Command `"& '$dir\Claude-Accounts.ps1'`"" }
}
$p = Start-Process @run -PassThru -NoNewWindow -RedirectStandardOutput "$W\out.txt" -RedirectStandardError "$W\err.txt"; [void]$p.Handle
if (-not $p.WaitForExit(150000)) { Stop-Process -Id $p.Id -Force; 'FAIL: timed out' ; exit 1 }
$out = @(Get-Content "$W\out.txt"); $out
$err = @(Get-Content "$W\err.txt"); $err
if (-not ($out -match 'reached the end')) { "FAIL: stopped before the end (exit code $($p.ExitCode))"; exit 1 }
if ($Name -eq 'update') {      # it closed to update itself: did the new version take its place, and open?
    $to = [IO.File]::ReadAllText("$H\home\updating.txt"); $mark = "$H\home\opened.txt"
    $n = 0; while (-not (Test-Path $mark) -and $n++ -lt 300) { Start-Sleep -Milliseconds 100 }
    $n = 0; while (@(Get-ChildItem -LiteralPath (Split-Path $to) | Where-Object { $_.Name -like '*.old' }).Count -and $n++ -lt 150) { Start-Sleep -Milliseconds 100 }
    $said = $(if (Test-Path $mark) { [IO.File]::ReadAllText($mark) })
    $is = $(if (Test-Path -LiteralPath $to -PathType Container) { [IO.File]::ReadAllText("$to\Claude-Accounts.ps1") } else { [Diagnostics.FileVersionInfo]::GetVersionInfo($to).FileVersion })
    $left = @(Get-ChildItem -LiteralPath (Split-Path $to) | Where-Object { $_.Name -match '\.[0-9a-f]{32}\.' }).Count
    if ($said -ne '9.9.9 done;' -or -not $is.Contains('9.9.9') -or $left) { "FAIL the app updated itself (it said '$said', $left files left)"; exit 1 }
    'PASS the app updated itself: the new version is in its place, and opened'
}
if ($Scripts -and (Get-ChildItem "$H\local" -Recurse -Filter *.dll)) { 'FAIL: a compiled file was saved'; exit 1 }
if ($err.Count -or $out -cmatch 'FAIL' -or -not ($out -cmatch 'PASS')) { exit 1 }
exit 0