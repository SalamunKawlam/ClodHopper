function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Snap($el, $path) { $b = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]($el.ActualWidth*1.5)), ([int]($el.ActualHeight*1.5)), 144, 144, ([System.Windows.Media.PixelFormats]::Pbgra32); $b.Render($el); $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($b)); $f=[IO.File]::Create($path); $e.Save($f); $f.Close() }
function Ok($cond, $what) { "   {0,-64}{1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
$D = Split-Path $env:USERPROFILE   # pictures go in the test's own folder
$cs="$env:APPDATA\Claude\claude-code-sessions"; $B='bbbbbbbb-0000-0000-0000-000000000002'
$O=(Get-ChildItem "$cs\$B" -Directory)[0].Name; [IO.File]::WriteAllText("$cs\$B\$O\deleted_s2", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
$script:TestAnswer = { param($t, $x, $in) [pscustomobject]@{ Ok = $true; Text = $in } }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.Show()
Ok ($script:Win.Title -eq 'ClodHopper') 'window has the new name'
Ok ($ui.SyncSplit.Visibility -ne 'Visible') 'no sync button before the first check'
Invoke-Refresh -Quiet; Wait-J; Pump 300
Ok ($ui.SyncSplit.Visibility -eq 'Visible' -and $ui.CheckBtn.Visibility -ne 'Visible') 'split button shows when chats differ'
Ok ($ui.SyncAllBtn.ActualHeight -eq $ui.SyncMoreBtn.ActualHeight) 'both halves are the same height'
# Account rows: the dots are joined to the button, and end where Add account ends.
$script:Win.UpdateLayout(); $found=@(); $q=New-Object System.Collections.Queue; $q.Enqueue($ui.AccountList)
while($q.Count){ $v=$q.Dequeue(); if($v -is [System.Windows.Controls.Button]){ if($v.IsVisible){ $found+=$v }; continue }; for($k=0;$k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v);$k++){$q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v,$k))} }
function Edge($b, $x) { [Math]::Round($b.TranslatePoint((New-Object System.Windows.Point $x,0), $ui.RootGrid).X, 1) }
$dots=@($found | ? { $_.Tag -eq 'more' }); $go=@($found | ? { $_.Tag -eq 'go' }); $end=Edge $ui.AddBtn $ui.AddBtn.ActualWidth
Ok ($dots.Count -eq 3 -and -not @($dots | ? { (Edge $_ $_.ActualWidth) -ne $end }).Count) 'the dots end at the same edge as the other buttons'
Ok ($go.Count -eq 2 -and [Math]::Abs((Edge $go[0] $go[0].ActualWidth) - (Edge $dots[1] 0) - 1) -lt 0.6 -and $go[0].ActualHeight -eq $dots[1].ActualHeight) 'and are joined to the account''s button'
# Cards: the same space at both sides, and all text starts at the same place
function Get-CardOf($b) { while ($b -and -not ($b -is [System.Windows.Controls.Border] -and $b.ActualWidth -gt 500)) { $b = [System.Windows.Media.VisualTreeHelper]::GetParent($b) }; $b }
$look = @($found | ? { $_.Tag -eq 'look' })[0]; $card = Get-CardOf $look
$left = (Edge $look 0) - (Edge $card 0); $right = (Edge $card $card.ActualWidth) - $end
Ok ($left -eq 17 -and $right -eq 17) "an account's avatar and buttons are equally far from the sides ($left and $right)"
$name = $look.Parent.Children[1]; Ok ((Edge $name 0) -eq (Edge $ui.SyncTitle.Parent 0)) 'names line up with the text of the other cards'
Ok ([bool]@($script:State.Rows | ? { $_.Key -eq 'local_s2' -and (Test-Differs $_) }).Count) 'a chat deleted in one account counts as missing in another'
# Windows closes a menu when another program takes the focus, so try again if it's gone.
$menu=$null
for ($try=0; $try -lt 3 -and -not $menu; $try++) {
    Click $ui.SyncMoreBtn; Pump 400
    $h=[System.Windows.PresentationSource]::CurrentSources | ? { $_.RootVisual -and $_.RootVisual.GetType().Name -eq 'PopupRoot' } | select -First 1
    $q=New-Object System.Collections.Queue; if ($h) { $q.Enqueue($h.RootVisual) }
    while($q.Count){ $v=$q.Dequeue(); if($v -is [System.Windows.Controls.ContextMenu]){$menu=$v;break}; for($k=0;$k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v);$k++){$q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v,$k))} }
}
Ok ($menu -and $menu.Items.Count -eq 1 -and $menu.Items[0].Header -eq 'Sync specific chats') 'arrow opens a menu with Sync specific chats'
Ok ($ui.SyncMoreBtn.Background.Color.ToString() -eq '#FF004C94') 'arrow stays lit while the menu is open'
Snap $script:Win.Content "$D\r-split.png"; Snap $menu "$D\r-splitmenu.png"
$menu.Items[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))); $menu.IsOpen=$false; Pump 400
Ok ($ui.SyncPage.Visibility -eq 'Visible') 'picking it opens the page'
"   " + (@($script:Lists.Sync.Rows | % { "$($_.Title): $($_.Detail)" }) -join ' | ')
Snap $script:Win.Content "$D\r-syncpage.png"
Show-Page 'home'; Click $ui.SyncAllBtn; Wait-J; Pump 500
Ok ((Get-ChildItem $cs -Recurse -Filter local_s2.json).Count -eq 2 -and -not (Test-Path "$cs\$B\$O\local_s2.json")) 'Sync all: reaches the third account, stays out of the one that deleted it'
Ok ($ui.SyncSplit.Visibility -ne 'Visible' -and $ui.CheckBtn.Visibility -eq 'Visible') 'Check again once all is synced'
"   home: $($ui.SyncTitle.Text) / $($ui.SyncText.Text) / $($ui.InfoText.Text)"
$script:Win.Width=560; Pump 300; Snap $script:Win.Content "$D\r-after.png"
$script:Win.Close()
