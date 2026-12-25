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
Ok ((Get-Spot 69 16) -eq 9) 'Windows knows the Maximize button (snap layouts)'
Ok ((Get-Spot 23 16) -eq 1 -and (Get-Spot 115 16) -eq 1) 'Close and Minimize are clickable'
Ok ((Get-Spot ($script:Win.ActualWidth - 44) 16) -eq 1 -and (Get-Spot ($script:Win.ActualWidth - 10) 16) -eq 1) 'and so is the menu, up to the window''s edge'
$at = { param($b) $p = $b.TranslatePoint((New-Object System.Windows.Point 0, 0), $ui.RootGrid); "$($p.X),$($p.Y) $($b.ActualWidth)x$($b.ActualHeight)" }
$edge = [ClaudeAccounts.Dpi]::Edge($h) / $script:MaxButton::Scale      # what Windows' own border covers
Ok ((& $at $ui.MenuBtn) -eq "0,0 $(46 + $edge)x$(32 + $edge)" -and (& $at $ui.BarClose) -eq "$($ui.RootGrid.ActualWidth - 46 - $edge),0 $(46 + $edge)x$(32 + $edge)") 'the menu and Close fill the two corners, and are the same size'
$room = {      # around the icon, in what can be seen of the button: left, top, right, bottom
    param($b, $icon)
    $p = $b.TranslatePoint((New-Object System.Windows.Point 0, 0), $ui.RootGrid); $i = $icon.TranslatePoint((New-Object System.Windows.Point 0, 0), $ui.RootGrid)
    $l = [Math]::Max($p.X, $edge); $r = [Math]::Min($p.X + $b.ActualWidth, $ui.RootGrid.ActualWidth - $edge)
    (@(($i.X - $l), ($i.Y - $edge), ($r - $i.X - $icon.ActualWidth), ($p.Y + $b.ActualHeight - $i.Y - $icon.ActualHeight)) | % { [Math]::Round($_, 1) }) -join ' '
}
$rooms = @(@($ui.MenuBtn, $ui.MenuBtn.Content), @($ui.BarMin, $ui.BarMin.Content), @($ui.BarMax, $ui.BarMax.Content), @($ui.BarClose, $ui.BarClose.Content) | ForEach-Object { & $room $_[0] $_[1] })
Ok (-not @($rooms | Where-Object { $n = $_ -split ' '; [Math]::Abs($n[0] - $n[2]) -gt 0.5 -or [Math]::Abs($n[1] - $n[3]) -gt 1.1 }).Count -and $rooms[2] -eq $rooms[3]) "every icon is in the middle of its button ($($rooms -join ' / '), border $edge)"
# On every other page the menu is the way back.
$corner = { Pump 400; "$([System.Windows.Automation.AutomationProperties]::GetName($ui.MenuBtn))|$($ui.MenuBtn.ToolTip)|$($ui.MenuLines.Opacity)|$($ui.BackArrow.Opacity)|$($ui.BackMove.X)" }
foreach ($p in 'sync', 'copy', 'deleted') {
    Show-Page $p; Ok ((& $corner) -eq 'Back|Back|0|1|0') "$($p): the menu turned into Back"
    Click $ui.MenuBtn; Ok ($ui.HomePage.Visibility -eq 'Visible' -and (& $corner) -like 'Menu||1|0|*') 'which leads home, and is the menu again'
}
Ok ((Get-Spot 300 16) -eq 2 -and (Get-Spot ($script:Win.ActualWidth - 100) 16) -eq 2) 'the rest of the bar drags the window'
Ok ((Get-Spot 300 34) -eq 1 -and (Get-Spot 300 200) -eq 1) 'the page below does not'
Ok (-not $script:Said) 'no error left of and above the main screen'
# Chrome's list of downloads can't show an icon whose small sizes are PNGs.
$ico = [IO.File]::ReadAllBytes("$PSScriptRoot\ClaudeAccounts.ico")
$pngs = @(0..($ico[4] - 1) | Where-Object { $ico[[BitConverter]::ToInt32($ico, 18 + 16 * $_)] -eq 0x89 } | ForEach-Object { [int]$ico[6 + 16 * $_] })
Ok ($ico[4] -eq 10 -and "$pngs" -eq '0') 'only the icon''s largest size is a PNG'
[void][T.Win]::SendMessage($h, 0xA0, [IntPtr]9, [IntPtr]::Zero); Ok ($ui.BarMax.Tag -eq '1') 'Maximize lights up when pointed at'
[void][T.Win]::SendMessage($h, 0xA1, [IntPtr]9, [IntPtr]::Zero); Ok ($ui.BarMax.Tag -eq '2') 'and shows a press'
[void][T.Win]::SendMessage($h, 0xA2, [IntPtr]9, [IntPtr]::Zero); Pump 300
Ok ($script:Win.WindowState -eq 'Maximized' -and $ui.BarClose.ActualWidth -eq 46 -and $ui.BarClose.ActualHeight -eq 32) 'a click on it maximizes, and without a border the buttons are their plain size'
Ok ($ui.RootGrid.Margin.Left -gt 0 -and [System.Windows.Automation.AutomationProperties]::GetName($ui.BarMax) -eq 'Restore') 'nothing is cut off at the edges'
Ok ($ui.RestoreIcon.IsVisible -and -not $ui.MaxIcon.IsVisible) 'the button shows that it restores'
Click $ui.BarMax; Pump 300
Ok ($script:Win.WindowState -eq 'Normal' -and $ui.RootGrid.Margin.Left -eq 0) 'and back again'
Ok ($ui.MaxIcon.IsVisible -and -not $ui.RestoreIcon.IsVisible) 'with the square on the button'
Click $ui.BarMin; Pump 300; Ok ($script:Win.WindowState -eq 'Minimized') 'Minimize works'
$script:Win.WindowState = 'Normal'; Pump 200
Set-Busy 'x' 'y'; Click $ui.BarClose; Pump 100; Ok (-not $script:Closed) 'Close waits while something is being changed'
Clear-Busy; Click $ui.BarClose; Pump 100; Ok $script:Closed 'Close closes'
Ok (-not $script:Said) "no errors $($script:Said)"
Stop-Worker
