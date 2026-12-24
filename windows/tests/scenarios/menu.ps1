# The menu in the top bar: looking for an update, About, and Exit.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
$script:TestAnswer = { param($t, $x) $script:Said = "$t $x"; [pscustomobject]@{ Ok = $script:Yes } }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=100; $script:Win.ShowInTaskbar=$false; $script:Win.ShowActivated=$false; $script:Win.Show(); Pump 200
$script:Opened = 0; function Open-Site { $script:Opened++ }      # no real browser
function Get-UpdatePlace { }      # a copy that can't update itself; update.ps1 is about those that can
$script:Looked = $true         # no quiet look in between

# A pretend GitHub on this PC. It answers once; $null: it never does.
function Set-Answer($Reply) {
    $l = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0; $l.Start()
    $script:Latest = "http://127.0.0.1:$($l.LocalEndpoint.Port)/latest"
    $script:GitHub = [powershell]::Create().AddScript({
        param($l, $reply)
        $c = $l.AcceptTcpClient(); $s = $c.GetStream(); $b = New-Object byte[] 4096; $n = $s.Read($b, 0, 4096)
        if (-not $reply) { Start-Sleep -Seconds 30 }
        $o = [Text.Encoding]::ASCII.GetBytes($reply); $s.Write($o, 0, $o.Length); $s.Flush(); Start-Sleep -Milliseconds 100; $c.Close(); $l.Stop()
        [Text.Encoding]::ASCII.GetString($b, 0, $n)
    }).AddArgument($l).AddArgument($Reply)
    $script:Asked = $script:GitHub.BeginInvoke()
}
function Get-Redirect([string]$To) { "HTTP/1.1 302 Found`r`nLocation: https://github.com/SalamunKawlam/ClodHopper/releases$To`r`nContent-Length: 0`r`nConnection: close`r`n`r`n" }

# Opens the menu with a click on its button.
function Open-It {
    $script:MenuClosedAt = $null; $script:Shown = $null
    $ui.MenuBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Pump 150
    foreach ($src in [System.Windows.PresentationSource]::CurrentSources) {
        $v = $src.RootVisual
        while ($v -and $v -isnot [System.Windows.Controls.ContextMenu]) { $v = $(if ([System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v)) { [System.Windows.Media.VisualTreeHelper]::GetChild($v, 0) }) }
        if ($v -and $v.IsOpen) { $script:Shown = $v }
    }
}
function Get-Entries { @($script:Shown.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] }) }
function Use-Menu([string]$Pick) {
    $script:Settings.Newest = ''
    Open-It
    $entry = @(Get-Entries | Where-Object { $_.Header -eq $Pick })[0]
    $script:Shown.IsOpen = $false; Pump 100
    $script:Said = $null
    $entry.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent)))
}

Open-It
Ok ((@(Get-Entries | ForEach-Object { $_.Header }) -join ', ') -eq 'Check for updates, About ClodHopper, Exit') 'the menu has its three entries'
Ok ($ui.MenuBtn.Background.Color.A -gt 0) 'its button stays lit while it is open'
$script:Shown.IsOpen = $false; Pump 200; Ok ($ui.MenuBtn.Background.Color.A -eq 0) 'and no longer once it closes'

$script:Yes = $true
Use-Menu 'About ClodHopper'
Ok ($script:Said -like "ClodHopper $($script:Version) *not made by Anthropic*" -and $script:Opened -eq 1) 'About says the version, and leads to the website'

$script:Version = '1.9.0'
Set-Answer (Get-Redirect '/tag/v1.10.0'); Use-Menu 'Check for updates'
Ok ($script:Said -like 'ClodHopper 1.10.0 is out You have 1.9.0*' -and $script:Opened -eq 2) "a newer version is found, and leads to the website ($($script:Said))"
$sent = [string]$script:GitHub.EndInvoke($script:Asked)[0]
Ok ($sent -like 'HEAD /latest *User-Agent: ClodHopper*' -and @($sent.Trim() -split "`r`n").Count -le 4) 'the question holds nothing about you'
Set-Answer (Get-Redirect '/tag/v1.9.0'); Use-Menu 'Check for updates'; Ok ($script:Said -like 'You have the newest version*1.9.0.') 'the same version is the newest'
Set-Answer (Get-Redirect '/tag/v1.8.9'); Use-Menu 'Check for updates'; Ok ($script:Said -like 'You have the newest version*') 'and so is one that is not out yet'
Set-Answer (Get-Redirect ''); Use-Menu 'Check for updates'; Ok ($script:Said -like "Couldn't check for updates*") 'an answer without a version says nothing'
$script:Latest = 'http://127.0.0.1:1/latest'; Use-Menu 'Check for updates'
Ok ($script:Said -like "Couldn't check for updates*internet*" -and -not $script:BusyOn -and $script:Opened -eq 2) 'no internet: it says so, and the window works on'

# Closing in the middle of the question
Set-Answer $null; $script:Beats = 0; $script:WasBusy = $false
$beat = New-Object System.Windows.Threading.DispatcherTimer; $beat.Interval = [TimeSpan]::FromMilliseconds(100)
$beat.Add_Tick({ if (++$script:Beats -eq 8) { $script:WasBusy = $script:BusyOn; Close-App } }); $beat.Start()
$watch = [Diagnostics.Stopwatch]::StartNew(); Use-Menu 'Check for updates'; $beat.Stop()
Ok ($script:WasBusy -and $script:Beats -ge 8) 'the window stays alive while it asks'
Ok ($script:Closed -and $watch.Elapsed.TotalSeconds -lt 6) ('and Exit closes it right away ({0:n1} s)' -f $watch.Elapsed.TotalSeconds)
Stop-Worker
