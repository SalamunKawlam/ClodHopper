# The window's own top bar: its buttons, maximizing, and Windows' snap menu.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
Add-Type -Namespace T -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r); public struct RECT { public int L, T, R, B; } [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);'
$script:TestAnswer = { param($t, $x) $script:Said = "$t $x"; [pscustomobject]@{ Ok = $false } }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.ShowActivated=$false; $script:Win.Show(); Pump 200
$h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle
# What Windows is told is at a spot $x from the right and $y from the top.
function Get-Spot([double]$x, [double]$y) {
    $q = New-Object T.Win+RECT; [void][T.Win]::GetWindowRect($h, [ref]$q); $k = $script:MaxButton::Scale
    $px = [int]($q.R - $x * $k); $py = [int]($q.T + $y * $k)
    [int][T.Win]::SendMessage($h, 0x84, [IntPtr]::Zero, [IntPtr]([int64]($py -band 0xFFFF) * 65536 + ($px -band 0xFFFF)))
}
Ok ((Get-Spot 69 24) -eq 9) 'Windows knows the Maximize button (snap layouts)'
Ok ((Get-Spot 23 24) -eq 1 -and (Get-Spot 115 24) -eq 1) 'Close and Minimize are clickable'
Ok ((Get-Spot ($script:Win.ActualWidth - 44) 24) -eq 1) 'and so is the menu'
Ok ((Get-Spot 300 24) -eq 2 -and (Get-Spot ($script:Win.ActualWidth - 100) 24) -eq 2) 'the rest of the bar drags the window'
Ok ((Get-Spot 300 200) -eq 1) 'the page below does not'
Ok (-not $script:Said) 'no error left of and above the main screen'
[void][T.Win]::SendMessage($h, 0xA0, [IntPtr]9, [IntPtr]::Zero); Ok ($ui.BarMax.Tag -eq '1') 'Maximize lights up when pointed at'
[void][T.Win]::SendMessage($h, 0xA1, [IntPtr]9, [IntPtr]::Zero); Ok ($ui.BarMax.Tag -eq '2') 'and shows a press'
[void][T.Win]::SendMessage($h, 0xA2, [IntPtr]9, [IntPtr]::Zero); Pump 300
Ok ($script:Win.WindowState -eq 'Maximized') 'a click on it maximizes'
Ok ($ui.RootGrid.Margin.Left -gt 0 -and [System.Windows.Automation.AutomationProperties]::GetName($ui.BarMax) -eq 'Restore') 'nothing is cut off at the edges'
Click $ui.BarMax; Pump 300
Ok ($script:Win.WindowState -eq 'Normal' -and $ui.RootGrid.Margin.Left -eq 0) 'and back again'
Click $ui.BarMin; Pump 300; Ok ($script:Win.WindowState -eq 'Minimized') 'Minimize works'
$script:Win.WindowState = 'Normal'; Pump 200
Set-Busy 'x' 'y'; Click $ui.BarClose; Pump 100; Ok (-not $script:Closed) 'Close waits while something is being changed'
Clear-Busy; Click $ui.BarClose; Pump 100; Ok $script:Closed 'Close closes'
Ok (-not $script:Said) "no errors $($script:Said)"
Stop-Worker
