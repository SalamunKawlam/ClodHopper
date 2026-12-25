# The pages behind the menu: the avatars that show where a chat is, ticking, and the two sides of a copy.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { if ($b -is [System.Windows.Controls.CheckBox]) { $b.IsChecked = -not $b.IsChecked }; $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Wait-J { while ($script:Job) { Pump 100; Update-Job } }
function Find-All($In, [scriptblock]$Is) {
    $q = New-Object System.Collections.Queue; $q.Enqueue($In)
    while ($q.Count) { $v = $q.Dequeue(); if (& $Is $v) { $v }; for ($k = 0; $k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v); $k++) { $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v, $k)) } }
}
$A = 'aaaaaaaa-0000-0000-0000-000000000001'; $B = 'bbbbbbbb-0000-0000-0000-000000000002'; $C = 'cccccccc-0000-0000-0000-000000000003'
$script:Win.WindowStartupLocation = 'Manual'; $script:Win.Left = -20000; $script:Win.ShowInTaskbar = $false; $script:Win.Show()
Invoke-Refresh -Quiet; Wait-J; Pump 300

# 1. Ticking
Open-SyncPage; Pump 700
$row = @($script:Lists.Sync.Rows | ? { $_.Title -eq 'Only in A' })[0]
$el = { $ui.SyncList.ItemContainerGenerator.ContainerFromItem($row) }
$drawn = { (@(Find-All (& $el) { param($v) $v -is [System.Windows.FrameworkElement] -and $v.Name -eq 'full' }) | % { [Math]::Round($_.Opacity, 1) }) -join ' ' }
"   $($row.Title): '$($row.Detail)' / '$($row.Tip)' / $((@($row.Who) | % { $_.Tip }) -join ', ')"
Ok ((& $drawn) -eq '1 0 0') "filled where the chat is, hollow where it isn't ($(& $drawn))"
Ok (-not $ui.SyncGo.IsEnabled -and $ui.SyncSelectAll.IsChecked -eq $false) 'nothing is ticked at first'
$box = @(Find-All (& $el) { param($v) $v -is [System.Windows.Controls.CheckBox] -and $v.Tag -ne 'folder' })[0]
Click $box; Pump 500
Ok ((& $drawn) -eq '1 1 1') "ticking it fills the others in ($(& $drawn))"
Ok ($null -eq $ui.SyncSelectAll.IsChecked -and $ui.SyncGo.Content -eq 'Sync 1 chat') 'the box above has a dash for some'
Ok ([System.Windows.Automation.AutomationProperties]::GetName($box) -eq 'Only in A') 'a screen reader hears the chat''s name'
$n = @($script:Lists.Sync.Rows).Count
Click $ui.SyncSelectAll; Pump 300
Ok ($ui.SyncSelectAll.IsChecked -eq $true -and $ui.SyncGo.Content -eq "Sync $n chats" -and -not @(Find-All $ui.SyncList { param($v) $v -is [System.Windows.Controls.CheckBox] -and -not $v.IsChecked }).Count) 'then it ticks all, in the rows too'
Click $ui.SyncSelectAll; Pump 500
Ok ($ui.SyncSelectAll.IsChecked -eq $false -and -not $ui.SyncGo.IsEnabled -and (& $drawn) -eq '1 0 0') 'and none again, with the avatars as they were'
if ($script:Motion) { Ok ($ui.SyncB.Opacity -eq 1 -and $ui.SyncB.RenderTransform.Y -eq 0 -and $ui.SyncSun.Y -eq 0) 'the picture is still once it is there' }

# 2. The two sides of a copy
Show-Page 'home'; $script:CopyFrom = $A; $script:CopyTo = $B; Open-CopyPage; Pump 500
$sides = { "$($ui.FromFace.Content.DataContext.Name) > $($ui.ToFace.Content.DataContext.Name)" }; $was = & $sides
Click $ui.SwapBtn; Pump 500
Ok ($script:CopyFrom -eq $B -and $script:CopyTo -eq $A -and (& $sides) -eq (($was -split ' > ')[1, 0] -join ' > ')) "the swap button trades them: $was, then $(& $sides)"
Ok ($ui.SwapTurn.Angle -eq 0 -and $ui.FromFace.Opacity -eq 1 -and $ui.FromFace.RenderTransform.Value.OffsetX -eq 0) 'and everything ends in its place'
$menu = New-SideMenu 'to'
Ok ($menu.Items.Count -eq 3 -and @($menu.Items | ? { $_.IsChecked }).Count -eq 1 -and @($menu.Items | ? { $_.IsChecked })[0].Tag.Item -eq $A) 'a side lists every account and ticks its own'
@($menu.Items | ? { $_.Tag.Item -eq $C })[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))); Pump 300
Ok ($script:CopyFrom -eq $B -and $script:CopyTo -eq $C) 'picking another account changes only that side'
Set-CopyPick 'to' $B; Ok ($script:CopyFrom -eq $C -and $script:CopyTo -eq $B) 'picking the other side''s account swaps the two'
$script:MenuBtn = $null; Click $ui.FromBtn; Pump 200; Ok ($script:MenuBtn -eq $ui.FromBtn) 'clicking a side opens its menu'
Ok ([System.Windows.Automation.AutomationProperties]::GetName($ui.FromBtn) -like 'From *') 'a side says what it is'

# 3. A deleted chat: pointing at a button shows what it would do
$O = (Get-ChildItem "$env:APPDATA\Claude\claude-code-sessions\$A" -Directory)[0].Name
[IO.File]::WriteAllText("$env:APPDATA\Claude\claude-code-sessions\$B\$O\deleted_s2", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
Show-Page 'home'; Invoke-Refresh -Quiet; Wait-J; Update-DeletedPage; Show-Page 'deleted'; Pump 500
$row = @($ui.DeletedList.ItemsSource)[0]; $el = { $ui.DeletedList.ItemContainerGenerator.ContainerFromItem($row) }
$who = @(Find-All (& $el) { param($v) $v -is [System.Windows.Controls.ItemsControl] })[0]
Ok ((& $drawn) -eq '1 0 0' -and $row.First) "the deleted chat is hollow there: $($row.Detail)"
$who.Tag = 'all'; Pump 400; $all = & $drawn; $who.Tag = 'none'; Pump 400; $none = & $drawn; $who.Tag = $null; Pump 400
Ok ("$all / $none / $(& $drawn)" -eq '1 1 1 / 0 0 0 / 1 0 0') "brought back, gone everywhere, and as it is: $all / $none / $(& $drawn)"
Open-SyncPage; $row = @($script:Lists.Sync.Rows | ? { $_.Key -eq $row.Key })[0]; $row.Ticked = $true; $script:Win.UpdateLayout(); Pump 500; $el = { $ui.SyncList.ItemContainerGenerator.ContainerFromItem($row) }
Ok ((& $drawn) -eq '1 0 1' -and $row.Tip -like '*Stays out of Sam, deleted there') "syncing it shows that it stays out of that account ($(& $drawn), '$($row.Tip)')"

# 4. Many chats: only what is in view is drawn
$t = @($script:State.Rows)[0]; $script:State.Rows = @(foreach ($i in 1..400) { $x = $t.PSObject.Copy(); $x.Title = "Chat $i"; $x.Key = "local_$i"; $x.Status = @{ $A = 'ok'; $B = 'behind'; $C = 'missing' }; $x.DeletedAt = @{}; $x })
Show-Page 'home'; $clock = [Diagnostics.Stopwatch]::StartNew(); Open-SyncPage; $script:Win.UpdateLayout(); $ms = $clock.ElapsedMilliseconds
$made = @(Find-All $ui.SyncList { param($v) $v -is [System.Windows.Controls.CheckBox] }).Count
Ok ($made -gt 4 -and $made -lt 60) "of 400 chats $made are drawn, in $ms ms"
Ok (@($script:Lists.Sync.Rows)[0].Tip -like '*Out of date in *Not in *' -and @($script:Lists.Sync.Rows)[0].Detail -notmatch 'Not in|Out of date' -and @(@($script:Lists.Sync.Rows)[0].Who | ? { $_.Late }).Count -eq 1) "newer messages missing has its own mark: '$(@($script:Lists.Sync.Rows)[0].Tip)'"
"errors: $($Error.Count) $($Error[0])"
$script:Win.Close(); Stop-Worker