# Dismissing a chat that was deleted in some accounts: it stays only where it is, until it's
# copied by hand or brought back.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Wait-J { while ($script:Job) { Pump 100; Update-Job } }
function Update-All { Invoke-Refresh -Quiet; Wait-J }
function Find-All($In, [scriptblock]$Is) {
    $q = New-Object System.Collections.Queue; $q.Enqueue($In)
    while ($q.Count) { $v = $q.Dequeue(); if (& $Is $v) { $v }; for ($k = 0; $k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v); $k++) { $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v, $k)) } }
}
$A = 'aaaaaaaa-0000-0000-0000-000000000001'; $B = 'bbbbbbbb-0000-0000-0000-000000000002'; $C = 'cccccccc-0000-0000-0000-000000000003'
$cs = "$env:APPDATA\Claude\claude-code-sessions"; $O = (Get-ChildItem "$cs\$A" -Directory)[0].Name
function Where-Is([string]$Id) { (@(@('A', $A), @('B', $B), @('C', $C)) | ForEach-Object { $_[0] + $(if (Test-Path "$cs\$($_[1])\$O\local_$Id.json") { '+' } else { '-' }) + $(if (Test-Path "$cs\$($_[1])\$O\deleted_$Id") { 'x' }) }) -join ' ' }
# As Claude's own Delete does it.
function Remove-Chat([string]$Account, [string]$Id) { Remove-Item "$cs\$Account\$O\local_$Id.json" -ErrorAction SilentlyContinue; [IO.File]::WriteAllText("$cs\$Account\$O\deleted_$Id", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) }
function Get-Shown { $script:Win.UpdateLayout(); (@($ui.DeletedList.ItemsSource) | ForEach-Object { "$($_.Key)$(if ($_.Dismissed) { ' dismissed' })$(if ($_.Start) { ' heading' })" }) -join ', ' }
function Get-Button([int]$At, [string]$Tag) { $script:Win.UpdateLayout(); @(Find-All ($ui.DeletedList.ItemContainerGenerator.ContainerFromIndex($At)) { param($v) $v -is [System.Windows.Controls.Button] -and $v.Tag -eq $Tag -and $v.IsVisible })[0] }
function Get-MenuNames {
    Click $ui.MenuBtn; Pump 300
    $m = $null; foreach ($s in [System.Windows.PresentationSource]::CurrentSources) { $v = $s.RootVisual; while ($v -and $v -isnot [System.Windows.Controls.ContextMenu]) { $v = $(if ([System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v)) { [System.Windows.Media.VisualTreeHelper]::GetChild($v, 0) }) }; if ($v -and $v.IsOpen) { $m = $v } }
    (@($m.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] } | ForEach-Object { $_.Header }) -join ', '); $m.IsOpen = $false; Pump 200
}
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add("$t :: $x"); [pscustomobject]@{ Ok = $true; Text = $in } }
$script:Win.WindowStartupLocation = 'Manual'; $script:Win.Left = -20000; $script:Win.ShowInTaskbar = $false; $script:Win.Show()
Remove-Chat $B 's2'; Remove-Chat $B 's3'
Update-All; Pump 300

# 1. Dismissing
Ok ($ui.DeletedTitle.Text -like '2 chats were deleted*' -and (Get-MenuNames) -notlike '*Dismissed*') 'two chats to decide about, and none dismissed'
Click $ui.DeletedBtn; Pump 400
Ok ((Get-Shown) -eq 'local_s3, local_s2') "both are listed ($(Get-Shown))"
$files = { (Get-ChildItem $cs -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" }) -join "`n" }; $was = & $files
$env:FAKE_CLAUDE_RUNNING = '1'; $btn = Get-Button 1 'dismiss'; Click $btn; Pump 200; $env:FAKE_CLAUDE_RUNNING = ''
Ok (-not $script:Asked.Count -and (& $files) -eq $was -and -not (Test-Path "$env:USERPROFILE\claude-actions.txt")) 'one is dismissed: no question, and nothing of Claude''s changes'
Ok ((Get-Shown) -eq 'local_s3, local_s2 dismissed heading') "it moves below the others, under a heading ($(Get-Shown))"
$row = @($ui.DeletedList.ItemsSource)[1]
Ok ($row.Detail -eq 'Stays in Alex' -and -not (Get-Button 1 'dismiss') -and (Get-Button 1 'restore') -and (Get-Button 1 'delete') -and (Get-Button 0 'dismiss')) "it says where it stays, and can still be brought back or deleted ('$($row.Detail)')"
Click (Get-Button 0 'dismiss'); Pump 200
Ok ((Get-Shown) -eq 'local_s3 dismissed heading, local_s2 dismissed' -and $ui.DeletedEmpty.Visibility -ne 'Visible') "and the other too ($(Get-Shown))"
Show-Page 'home'; Pump 300
Ok ($ui.DeletedCard.Visibility -ne 'Visible' -and (Get-MenuNames) -like '*Dismissed chats*') 'Home doesn''t ask any more, and the menu leads back to them'

# 2. Syncing keeps them where they are, and up to date there
Set-ChatDismissed 'local_s1' $true      # split between Alex and Sam, and not in the third account
Update-All
Ok ($ui.DeletedCard.Visibility -ne 'Visible' -and $ui.SyncTitle.Text -like '1 chat is different*') "after a new check they are still dismissed ('$($ui.SyncTitle.Text)')"
Open-SyncPage; Pump 300; $row = @($script:Lists.Sync.Rows)
Ok ($row.Count -eq 1 -and $row[0].Key -eq 'local_s1' -and $row[0].Tip -like '*Stays out of Account cccccccc, dismissed' -and @($row[0].Who | Where-Object { $_.Stay }).Count -eq 1) "only the one that isn't the same everywhere can be synced ('$($row[0].Tip)')"
Show-Page 'home'; Click $ui.SyncAllBtn; Wait-J; Wait-J
Ok ((Where-Is 's1') -eq 'A+ B+ C-' -and (Where-Is 's2') -eq 'A+ B-x C-' -and (Where-Is 's3') -eq 'A- B-x C+') "none is added anywhere: $(Where-Is 's1') / $(Where-Is 's2') / $(Where-Is 's3')"
Ok ($ui.InfoText.Text -like 'Joined 1 split chat*' -and $ui.InfoText.Text -notlike '*put back*') "but the two that have one get its messages ('$($ui.InfoText.Text)')"
Ok ($ui.SyncTitle.Text -eq 'Everything that can be synced is synced') 'and Home doesn''t say that all accounts are the same'

# 3. Copied by hand it does go to another account, and deleting it there raises no question
$copy = { param($To) Open-CopyPage; Set-CopyPick 'from' $A; Set-CopyPick 'to' $To; Pump 300; Set-CopyOnly 'missing'; $r = @($script:Lists.Copy.Shown | Where-Object { $_.Key -eq 'local_s2' })[0]; $script:Line = $r.Detail; $r.Ticked = $true; Update-Ticked 'Copy'; Click $ui.CopyGo; Wait-J; Wait-J }
& $copy $C
Ok ($script:Line -eq 'Not in Account cccccccc, dismissed' -and (Where-Is 's2') -eq 'A+ B-x C+' -and $ui.InfoText.Text -eq 'Added 1 chat.') "it can be copied ('$($script:Line)', '$($ui.InfoText.Text)', $(Where-Is 's2'))"
Remove-Chat $C 's2'; Update-All
Ok ($ui.DeletedCard.Visibility -ne 'Visible' -and (Where-Is 's2') -eq 'A+ B-x C-x') 'deleted there again, nothing is asked'
Click $ui.SyncAllBtn; Wait-J; Ok ((Where-Is 's2') -eq 'A+ B-x C-x') 'nor put back'
& $copy $B
Ok ((Where-Is 's2') -eq 'A+ B+ C-x' -and $ui.InfoText.Text -eq 'Added 1 chat.') "also to an account where it was deleted, and only there ('$($script:Line)', $(Where-Is 's2'))"
Click $ui.UndoBtn; Wait-J; Wait-J; Ok ((Where-Is 's2') -eq 'A+ B-x C-x') 'undo puts that back as it was'

# 4. Bringing one back ends it
Open-DeletedPage; Pump 300; $at = @(@($ui.DeletedList.ItemsSource) | ForEach-Object { $_.Key }).IndexOf('local_s2'); Click (Get-Button $at 'restore'); Wait-J; Wait-J
Ok ((Where-Is 's2') -eq 'A+ B+ C+' -and -not (Read-DismissedChats).Contains('local_s2')) "bring back puts it in every account ($(Where-Is 's2'))"
Remove-Chat $B 's2'; Update-All
Ok ($ui.DeletedTitle.Text -like '1 chat was deleted*' -and $ui.DeletedCard.Visibility -eq 'Visible') 'and deleted in one again, it asks again'
Invoke-Dismiss @(& { Open-DeletedPage; $ui.DeletedList.ItemsSource })[0] -Keys; Pump 100
Ok ((Get-Shown) -like '*local_s2 dismissed*') 'with the keyboard too'

# 5. The rest of this page
$field = $script:Win.FindResource('Field'); $caret = foreach ($th in 'light', 'dark') { Set-Theme $th; Pump 100; foreach ($f in $ui.SyncFind, $ui.CopyFind, $ui.DlgInput) { "$($f.CaretBrush.Color)" } }
Ok (($caret -join ' ') -eq '#FF1B1B1B #FF1B1B1B #FF1B1B1B #FFF3F3F3 #FFF3F3F3 #FFF3F3F3') 'the blinking cursor can be seen, light and dark'
Ok ($ui.VersionText.Text -eq "Version $($script:Version)") 'Home says the version'
"errors: $($Error.Count) $($Error[0])"
$script:Win.Close(); Stop-Worker
