# At rest the app does nothing: the cover eases to a stop when another window is
# in front, the timer slows down or stops, and the worker sleeps between jobs.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
Add-Type -Namespace T -Name Msg -MemberDefinition '[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);'
$script:Front = $false; function Test-InFront { return $script:Front }
$script:Again = 0; function Show-Again { $script:Again++ }
$script:ShowSignal = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::AutoReset)
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.ShowActivated=$false; $script:Win.Show()
if ($script:Motion) { $n = 0; while ($script:CoverOn -and $n++ -lt 100) { Pump 100 } }      # the burst has risen, however slow the PC
else { $ui.Cover.Resources['CoverPlay'].Add_Completed({ $script:CoverOn = $false }) }      # the app skips this where Windows' animations are off
$script:CoverOn = $false; $script:Motion = $true

# The cover
Start-Cover; Ok ($script:CoverWaits -and -not $script:CoverOn) 'behind another window the cover waits'
$from = $ui.SunTurn.Angle; $watch = [Diagnostics.Stopwatch]::StartNew()
$script:Front = $true; Update-CoverPace; Ok $script:CoverOn 'and plays when you return'
$n = 0; do { Pump 1000 } while ($ui.SunTurn.Angle - $from -le 12 -and $n++ -lt 15); $a = $ui.SunTurn.Angle; Ok ($a - $from -gt 10) 'it moves'
$script:Front = $false; Update-CoverPace
$steps = @(); $p = $a; foreach ($i in 1..20) { Pump 40; $n = $ui.SunTurn.Angle; $steps += $n - $p; $p = $n }
Ok (($steps | Measure-Object -Maximum).Maximum -lt 2.5 -and ($steps | Measure-Object -Minimum).Minimum -ge 0) "it slows down without a jump ($(($steps | ForEach-Object { '{0:n2}' -f $_ }) -join ' '))"
$x = $ui.SunTurn.Angle; Pump 600; Ok ($ui.SunTurn.Angle -eq $x -and -not $script:CoverPace.IsEnabled) 'and stands still'
Start-Cover; Pump 100; Ok ($ui.SunTurn.Angle -eq $x) 'nothing restarts it meanwhile'
$script:Front = $true; Update-CoverPace; $steps = @(); $p = $x; foreach ($i in 1..20) { Pump 40; $n = $ui.SunTurn.Angle; $steps += $n - $p; $p = $n }
Ok (($steps | Measure-Object -Maximum).Maximum -lt 2.5 -and $p -gt $x) "it carries on from the same spot ($(($steps | ForEach-Object { '{0:n2}' -f $_ }) -join ' '))"
$n = 0; while ($script:CoverOn -and $n++ -lt 300) { Pump 100 }; Pump 500
Ok (-not $script:CoverOn -and [Math]::Abs($ui.SunTurn.Angle - $from - 80) -lt 0.5) "and finishes its turn ($($script:CoverOn), $([Math]::Round($ui.SunTurn.Angle - $from, 1)) of 80 degrees)"

# The timer
$script:Live = $true; Update-Pace; Ok ($timer.IsEnabled -and $timer.Interval.TotalMilliseconds -eq 2000) 'in front: a look every 2 seconds'
$script:Front = $false; Update-Pace; Ok ($timer.IsEnabled -and $timer.Interval.TotalMilliseconds -eq 5000) 'behind another window: every 5'
$script:Win.WindowState = 'Minimized'; Pump 200; Ok (-not $timer.IsEnabled) 'minimized: not at all'
Invoke-Refresh -Quiet; Ok ($timer.IsEnabled -and $timer.Interval.TotalMilliseconds -eq 250) 'work is followed closely, also when minimized'
$n = 0; while ($script:Job -and $n++ -lt 300) { Pump 100 }; Ok ($script:State -and -not $script:Job) 'and its result arrives'
Pump 400; Ok (-not $timer.IsEnabled) 'then the timer stops again'
$script:Win.WindowState = 'Normal'; Pump 200; Ok $timer.IsEnabled 'and runs once the window is back'

# The worker
$w = $script:WorkerProc; Pump 500; $w.Refresh(); $c = $w.TotalProcessorTime.TotalMilliseconds; Pump 3000; $w.Refresh(); $c = $w.TotalProcessorTime.TotalMilliseconds - $c
Ok (-not $w.HasExited -and $c -lt 20) "the worker sleeps between jobs ($c ms in 3 s)"
$script:State = $null; Invoke-Refresh -Quiet; $n = 0; while ($script:Job -and $n++ -lt 100) { Pump 100 }; Ok $script:State 'and wakes up for the next one'

# Told by Windows, without looking
[void]$script:ShowSignal.Set(); Pump 300; Ok ($script:Again -eq 1) 'opening the app a second time is noticed at once'
$script:Themed = 0; function Update-Theme { $script:Themed++ }
$script:Front = $true; $script:Live = $false; $timer.Stop()
[void][T.Msg]::SendMessage((New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle, 0x1A, [IntPtr]::Zero, [IntPtr]::Zero); Pump 200
Ok ($script:Themed -ge 1) 'and so is a change of Windows'' colours'
$script:Win.Close(); Stop-Worker