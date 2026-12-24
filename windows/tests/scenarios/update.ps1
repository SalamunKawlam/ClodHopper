# Updating: the dot on the menu, checking the download, putting it in place, and going back
# when it won't open. At the end the app really updates itself; Run-Tests.ps1 looks at the result.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
$script:TestAnswer = { param($t, $x) $script:Said = "$t $x"; $script:Asks++; [pscustomobject]@{ Ok = $script:Yes } }
$script:Asks = 0; $script:Opened = 0; function Open-Site { $script:Opened++ }      # no real browser
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=100; $script:Win.ShowInTaskbar=$false; $script:Win.ShowActivated=$false; $script:Win.Show(); Pump 200
$mark = "$env:USERPROFILE\opened.txt"; $made = "$env:USERPROFILE\made"; New-Item -ItemType Directory $made | Out-Null
$isExe = [bool]$script:Splash

# Pretend new versions. Opened, they write down what they were told.
function New-Exe([string]$Path, [string]$Version, [int]$Code) {
    $cs = "$made\$([guid]::NewGuid()).cs"
    [IO.File]::WriteAllText($cs, "using System; using System.IO; [assembly: System.Reflection.AssemblyVersion(`"$Version.0`")] class P { static int Main() { File.AppendAllText(Environment.GetEnvironmentVariable(`"USERPROFILE`") + `"\\opened.txt`", `"$Version `" + Environment.GetEnvironmentVariable(`"CLODHOPPER_UPDATE`") + `";`"); return $Code; } }")
    $said = & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$Path" $cs
    if ($LASTEXITCODE) { throw "csc: $said" }
}
function New-Scripts([string]$Dir, [string]$Version) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    [IO.File]::WriteAllText("$Dir\Claude-Accounts.ps1", "`$script:Version = '$Version'`n[IO.File]::AppendAllText(`"`$env:USERPROFILE\opened.txt`", `"$Version `$env:CLODHOPPER_UPDATE;`")")
}
if ($isExe) { $asset = 'ClodHopper.exe'; $file = "$made\new.exe"; New-Exe $file '9.9.9' 0 }
else {
    $asset = 'ClodHopper.scripts.zip'; $file = "$made\new.zip"; New-Scripts "$made\in" '9.9.9'
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::CreateFromDirectory("$made\in", $file)
}
$bytes = [IO.File]::ReadAllBytes($file)
$sum = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256CryptoServiceProvider).ComputeHash($bytes)).Replace('-', '').ToLowerInvariant()

# A pretend GitHub on this PC
$l = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0; $l.Start()
$me = "http://127.0.0.1:$($l.LocalEndpoint.Port)"
$script:Releases = "$me/releases"; $script:Latest = "$me/releases/latest"; $script:ReleaseInfo = "$me/info/v"
$hub = [hashtable]::Synchronized(@{ Newest = '9.9.9'; File = $bytes; Sum = $sum; From = "$me/releases/download/v9.9.9/$asset"; Asset = $asset; Asked = 0 })
$server = [powershell]::Create().AddScript({
    param($l, $hub)
    while ($true) {
        $c = $l.AcceptTcpClient(); $s = $c.GetStream(); $b = New-Object byte[] 4096; $n = $s.Read($b, 0, 4096)
        $path = ([Text.Encoding]::ASCII.GetString($b, 0, $n) -split ' ')[1]
        $body = New-Object byte[] 0; $head = 'HTTP/1.1 200 OK'
        if ($path -eq '/releases/latest') { $hub.Asked++; $head = "HTTP/1.1 302 Found`r`nLocation: https://github.com/SalamunKawlam/ClodHopper/releases/tag/v$($hub.Newest)" }
        elseif ($path -like '/info/v*') { $body = [Text.Encoding]::UTF8.GetBytes('{"assets":[{"name":"other.zip","digest":"sha256:00"},{"name":"' + $hub.Asset + '","digest":"sha256:' + $hub.Sum + '","browser_download_url":"' + $hub.From + '"}]}') }
        elseif ($path -like '/releases/download/*') { $body = $hub.File }
        else { $head = 'HTTP/1.1 404 Not Found' }
        $h = [Text.Encoding]::ASCII.GetBytes("$head`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n")
        try { $s.Write($h, 0, $h.Length); if ($body.Length) { $s.Write($body, 0, $body.Length) }; $s.Flush() } catch { }
        Start-Sleep -Milliseconds 50; $c.Close()
    }
}).AddArgument($l).AddArgument($hub)
$script:Asides += @{ Run = $server.BeginInvoke() }      # still waiting at the end: the app must be able to close all the same

# --- The quiet look: once after opening, when all has loaded, and once a day ---
Ok ($ui.MenuDot.Visibility -eq 'Collapsed' -and -not (Get-Update)) 'at first there is no dot'
function Wait-Look { $n = 0; do { Update-Newest; Pump 100 } while ($script:Looking -and $n++ -lt 100) }
function Set-Opened { $script:Looked = $false; $script:LastCheck = (Get-Date).AddSeconds(-6) }      # as if just opened
Set-Opened; Wait-Look; Ok ($hub.Asked -eq 0) 'nothing is asked before the chats were checked'
$script:State = [pscustomobject]@{ Rows = @() }
$script:LastCheck = Get-Date; Wait-Look; Ok ($hub.Asked -eq 0) 'nor right after that'
Set-Opened
$script:Job = @{ Quiet = $true }; Wait-Look; $script:Job = $null
$script:BusyOn = $true; Wait-Look; $script:BusyOn = $false
$script:DlgFrame = 1; Wait-Look; $script:DlgFrame = $null
Ok ($hub.Asked -eq 0) 'nor while something is going on'
Wait-Look; Ok ($hub.Asked -eq 1 -and $ui.MenuDot.Visibility -eq 'Visible') 'then it asks, and a dot says an update is out'
$ui.RootGrid.UpdateLayout()
$dot = $ui.MenuDot.TranslatePoint((New-Object System.Windows.Point 0, 0), $ui.RootGrid); $btn = $ui.MenuBtn.TranslatePoint((New-Object System.Windows.Point 0, 0), $ui.RootGrid)
Ok ($dot.X -ge $btn.X + 30 -and $dot.X + 6 -le $btn.X + 46 -and $dot.Y -ge $btn.Y -and $dot.Y + 6 -le $btn.Y + 32) 'the dot is beside the three lines, inside the button'
Ok ([System.Windows.Automation.AutomationProperties]::GetName($ui.MenuBtn) -like '*update is available*') 'a screen reader hears it too'
Show-Page 'sync'; $away = "$($ui.MenuDot.Visibility) $([System.Windows.Automation.AutomationProperties]::GetName($ui.MenuBtn))"; Show-Page 'home'
Ok ($away -eq 'Collapsed Back' -and $ui.MenuDot.Visibility -eq 'Visible') 'the dot is not on the Back button, and returns with the menu'
$kept = Read-AppSettings; Ok ($kept.Newest -eq '9.9.9' -and $kept.Theme -eq 'light') 'it is remembered for the next start, with the other settings'
Set-Opened; Wait-Look; Ok ($hub.Asked -eq 1) 'opened again the same day: it does not ask again'
$script:Settings.AskedAt = 0; Wait-Look; Ok ($hub.Asked -eq 1) 'nor while the app just stays open'
$hub.Newest = 'x'; Set-Opened; Wait-Look; $script:LastCheck = (Get-Date).AddHours(-3); Wait-Look
Ok ($hub.Asked -eq 2 -and $script:Settings.AskedAt -eq 0 -and $script:Asks -eq 0 -and $ui.MenuDot.Visibility -eq 'Visible') 'without an answer it says nothing, and leaves it until another time the app is opened'
$hub.Newest = $script:Version; Set-Opened; Wait-Look; Ok ($hub.Asked -eq 3 -and $ui.MenuDot.Visibility -eq 'Collapsed') 'the dot goes once this is the newest version'
$hub.Newest = '9.9.9'; $script:Yes = $false; $script:Asks = 0; Invoke-UpdateCheck
Ok ($script:Asks -eq 1 -and $script:Said -like "ClodHopper 9.9.9 is out You have $($script:Version). *" -and $ui.MenuDot.Visibility -eq 'Visible') "a look you ask for finds it too ($($script:Said))"
$ui.MenuBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Pump 150
$entries = foreach ($src in [System.Windows.PresentationSource]::CurrentSources) {
    $v = $src.RootVisual
    while ($v -and $v -isnot [System.Windows.Controls.ContextMenu]) { $v = $(if ([System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v)) { [System.Windows.Media.VisualTreeHelper]::GetChild($v, 0) }) }
    if ($v -and $v.IsOpen) { foreach ($i in $v.Items) { if ($i -is [System.Windows.Controls.MenuItem]) { $i.Header } }; $v.IsOpen = $false }
}
Pump 200; Ok (@($entries)[0] -eq 'Update to 9.9.9') "the menu offers it ($(@($entries) -join ', '))"

# --- Downloads that must not be installed ---
if ($isExe) {
    $at = Get-UpdatePlace
    Ok ($at.File -eq $asset -and $at.To -eq [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) 'the exe itself gets replaced'
} else {
    Ok ($null -eq (Get-UpdatePlace)) 'a copy that the one-line install did not make is left alone'
    $script:Yes = $true; Show-Update; Ok ($script:Opened -eq 1) 'and leads to the website instead'; $script:Opened = 0; $script:Yes = $false
    $at = @{ File = $asset; To = "$env:LOCALAPPDATA\Programs\ClodHopper" }; New-Scripts $at.To '1.0.0'
    function Get-UpdatePlace { return $at }
}
function Get-Left([string]$To = $at.To) { @(Get-ChildItem -LiteralPath (Split-Path -Parent $To) | Where-Object { $_.Name -match '\.(new|old|zip)$' -and $_.Name -like "$(Split-Path -Leaf $To).*" }).Count }
$helpers = 0; $real = (Get-Command Get-PowerShellPath).ScriptBlock; function Get-PowerShellPath { $script:helpers++; throw 'the helper must not start' }
function Test-Refused($What, $Why) { $script:Said = ''; Install-Update '9.9.9' $at; Ok ($script:Said -like "Couldn't get the update *$Why*Nothing was changed*" -and -not $script:Closed -and -not $script:BusyOn -and $script:helpers -eq 0 -and (Get-Left) -eq 0) "$What is refused ($($script:Said -replace '\s+', ' '))" }
$hub.Sum = '0' * 64; Test-Refused 'a damaged file' 'damaged'
$hub.Sum = ''; Test-Refused 'a file without a checksum' "doesn't list"; $hub.Sum = $sum
$hub.From = "$me/elsewhere/$asset"; Test-Refused 'a file from another address' 'unexpected address'; $hub.From = "$me/releases/download/v9.9.9/$asset"
$script:Said = ''; $hub.From = "$me/releases/download/v9.9.8/$asset"; Install-Update '9.9.8' $at
Ok ($script:Said -like '*different version*' -and (Get-Left) -eq 0) 'and so is a file that turns out to be another version'; $hub.From = "$me/releases/download/v9.9.9/$asset"
$script:ReleaseInfo = 'http://127.0.0.1:1/'; Test-Refused 'no internet' ''; $script:ReleaseInfo = "$me/info/v"
$before = $at; $at = @{ File = $asset; To = "$env:USERPROFILE\not there\ClodHopper.exe" }; $script:Said = ''; Install-Update '9.9.9' $at; Ok ($script:Said -like "Couldn't get the update*") 'a folder that cannot be written to: it says so'; $at = $before

# --- The helper: in place, or back ---
Remove-Item Function:\Get-PowerShellPath; Set-Item Function:\Get-PowerShellPath $real
$id = 'a' * 32; $helper = Join-Path $PSScriptRoot 'ClaudeAccountsUpdate.ps1'
if (-not (Test-Path $helper)) { $helper = Join-Path (Split-Path $script:WorkerPath) 'ClaudeAccountsUpdate.ps1' }
function Invoke-Helper([string]$To, [int]$Wait = 999999) {      # no process has that number
    $p = Start-Process (Get-PowerShellPath) -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$helper`" -Wait $Wait -New `"$To.$id.new`" -To `"$To`""
    $n = 0; while (-not $p.HasExited -and $n++ -lt 400) { Pump 100 }
}
function Get-Mark([int]$Starts = 1) {      # what the programs that were opened wrote down
    $n = 0; $m = ""
    while (@($m -split ";").Count -le $Starts -and $n++ -lt 100) { Pump 100; if (Test-Path $mark) { try { $m = [IO.File]::ReadAllText($mark) } catch { } } }
    Pump 200; if (Test-Path $mark) { Remove-Item $mark }; return $m
}
if ($isExe) {
    $to = "$made\A [1] app.exe"; New-Exe $to '1.0.0' 0
    Copy-Item $file "$to.$id.new"
    $wait = Start-Process "$env:WINDIR\System32\ping.exe" -ArgumentList '-n 3 127.0.0.1' -PassThru -WindowStyle Hidden; $since = Get-Date
    Invoke-Helper $to $wait.Id; $m = Get-Mark
    Ok ($m -eq '9.9.9 done;' -and $wait.HasExited -and ((Get-Date) - $since).TotalSeconds -gt 1.5 -and (Get-Left $to) -eq 0) "it waits for the app to close, then opens the new version ($m)"
    New-Exe "$made\bad.exe" '9.9.9' 1; New-Item -ItemType Directory "$made\2" | Out-Null; $to = "$made\2\app.exe"; New-Exe $to '1.0.0' 0
    Move-Item "$made\bad.exe" "$to.$id.new"; Invoke-Helper $to; $m = Get-Mark 2
    Ok ($m -eq '9.9.9 done;1.0.0 failed;' -and (Get-Left $to) -eq 0) "a new version that stops right away: the old one comes back ($m)"
    [IO.File]::WriteAllText("$to.$id.new", 'not a program'); Invoke-Helper $to; $m = Get-Mark
    Ok ($m -eq '1.0.0 failed;' -and (Get-Left $to) -eq 0) "and so for one Windows won't open ($m)"
    Invoke-Helper $to; $m = Get-Mark; Ok ($m -eq '1.0.0 failed;' -and (Get-Left $to) -eq 0) "and when the download is gone ($m)"
} else {
    $to = $at.To; Invoke-Helper $to; $m = Get-Mark
    Ok ($m -eq '1.0.0 failed;' -and (Get-Left $to) -eq 0) "the download is gone: the old version comes back ($m)"
}

# --- What was cut short is cleared away later, and nothing else ---
$old = "$($at.To).$('b' * 32).new"; $fresh = "$($at.To).$('c' * 32).new"; $other = "$($at.To).mine.new"
foreach ($f in $old, $fresh, $other) { [IO.File]::WriteAllText($f, 'x') }
foreach ($f in $old, $other) { [IO.File]::SetLastWriteTime($f, (Get-Date).AddHours(-2)) }
Remove-UpdateLeftovers
Ok (-not (Test-Path -LiteralPath $old) -and (Test-Path -LiteralPath $fresh) -and (Test-Path -LiteralPath $other)) 'only old leftovers are cleared away'
Remove-Item -LiteralPath $fresh, $other

# --- For real ---
$script:Yes = $true; $script:Said = ''; Show-Update; Pump 100
Ok ($script:Closed -and $script:Said -like 'ClodHopper 9.9.9 is out*' -and (Get-Left) -eq 1) 'the update is downloaded, and the window closes by itself'
[IO.File]::WriteAllText("$env:USERPROFILE\updating.txt", $at.To)
Stop-Worker
