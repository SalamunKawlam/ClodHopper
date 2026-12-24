# Finding chats on the page for syncing single ones: the search, the account, and ticks that stay.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { if ($b -is [System.Windows.Controls.CheckBox]) { $b.IsChecked = -not $b.IsChecked }; $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Pick($menu, [string]$id) { @($menu.Items | ? { $_.Tag.Item -eq $id })[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))) }
function Shown { (@($ui.SyncList.ItemsSource) | % { $_.Title }) -join ', ' }
function Snap($el, [string]$to) {
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]($el.ActualWidth * 1.5)), ([int]($el.ActualHeight * 1.5)), 144, 144, ([System.Windows.Media.PixelFormats]::Pbgra32); $bmp.Render($el)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp)); $fs = [IO.File]::Create($to); $enc.Save($fs); $fs.Close()
}
$A = 'aaaaaaaa-0000-0000-0000-000000000001'; $B = 'bbbbbbbb-0000-0000-0000-000000000002'; $C = 'cccccccc-0000-0000-0000-000000000003'; $D = $env:USERPROFILE
$script:Win.WindowStartupLocation = 'Manual'; $script:Win.Left = -20000; $script:Win.ShowInTaskbar = $false; $script:Win.Show()
Invoke-Refresh -Quiet; while ($script:Job) { Pump 100; Update-Job }
Open-SyncPage; Pump 400
$all = Shown; "   all: $all"
Ok (@($script:SyncRows).Count -eq 3 -and @($ui.SyncList.ItemsSource).Count -eq 3 -and $ui.SyncCount.Text -eq '3 chats') 'at first every chat is there'

# Chats from the same folder are together, with its path above them
function Heads { (@($ui.SyncList.ItemsSource) | % { if ($_.Head) { "[$($_.Head)]" }; $_.Title }) -join ' ' }
$row = @{}; foreach ($r in $script:SyncRows) { $row[$r.Title] = $r }; $cut = "D:\$([char]0x2026)\Internal tools\2026\Winter sale\webshop frontend"
Ok ((Heads) -eq "[$cut] Only in A [D:\Work\Shop] Split chat [No folder] Only in C") "each folder has its line, a worktree counts as its project, a long one loses its middle: $(Heads)"
Ok ($row['Only in A'].Tip.StartsWith("D:\Work\Webshops and stores\Internal tools\2026\Winter sale\webshop frontend`nNot in ")) 'pointing at a chat shows all of it'
Ok (-not (@($script:SyncRows) | ? { $_.Detail -match 'Not in|Out of date|\\' }) -and $row['Split chat'].Detail -like '*Continued separately') 'what the avatars and the line show is not said again'
Ok ((Format-Folder ('D:\' + 'x' * 80)) -eq ('D:\' + 'x' * 80) -and (Format-Folder 'D:\a') -eq 'D:\a' -and (Format-Folder '') -eq '') 'odd ones are fine'
$script:Win.UpdateLayout(); $lines = @(foreach ($i in 0..2) { $q = $ui.SyncList.ItemContainerGenerator.ContainerFromIndex($i); $q = [System.Windows.Media.VisualTreeHelper]::GetChild($q, 0); $q.Children[0] })
Ok (@($lines | ? { $_.IsVisible }).Count -eq 3 -and $lines[1].ToolTip -eq 'D:\Work\Shop') 'the lines are drawn'
$ui.SyncFind.Text = 'winter SHOP'; Pump 50; Ok ((Shown) -eq 'Only in A') 'the search looks at folders too'
$ui.SyncFind.Text = 'in c'; Pump 50; Ok ((Heads) -eq 'Only in C') 'without any folder there is no line'; $ui.SyncFind.Text = ''
$menu = New-SortMenu; Ok ((@($menu.Items | % { $_.Header }) -join ', ') -eq 'Newest first, Oldest first, Name') 'sorting has its menu'
Pick $menu 'old'; Pump 50; Ok ((Shown) -eq 'Split chat, Only in A, Only in C') "oldest first: $(Shown)"
Open-SyncPage; Pump 50; Ok ((Shown) -eq 'Split chat, Only in A, Only in C') 'it stays when the page is opened again'; Set-SyncSort 'new'
$keep = $script:State.Rows; $t = @($keep)[0]; $i = 0
$script:State.Rows = @(foreach ($x in 'b 1|D:\Zoo\alpha', 'c 2|D:\Any\beta', 'a 3|d:\zoo\Alpha\', 'd 4|', 'e 5|D:\Any\beta') { $n = $t.PSObject.Copy(); $n.Title, $n.Folder = $x -split '\|'; $n.Key = "local_$x"; $n.Progress = 1700000900000 - $i++; $n.Status = @{ $A = 'ok'; $B = 'behind'; $C = 'missing' }; $n.DeletedAt = @{}; $n })
Open-SyncPage; Pump 50; Ok ((Heads) -eq '[D:\Zoo\alpha] b 1 a 3 [D:\Any\beta] c 2 e 5 [No folder] d 4') "newest first: $(Heads)"
Set-SyncSort 'old'; Ok ((Heads) -eq '[D:\Any\beta] e 5 c 2 [d:\zoo\Alpha\] a 3 b 1 [No folder] d 4') "oldest first: $(Heads)"
Set-SyncSort 'name'; Ok ((Heads) -eq '[d:\zoo\Alpha\] a 3 b 1 [D:\Any\beta] c 2 e 5 [No folder] d 4') "by name: $(Heads)"
Pump 200; Snap $script:Win.Content "$D\sorted.png"
Set-SyncSort 'new'; $script:State.Rows = $keep; Open-SyncPage; Pump 50; $all = Shown
# 1. The search
$ui.SyncFind.Text = 'ONLY'; Pump 50
Ok ((Shown) -like 'Only in *, Only in *' -and $ui.SyncCount.Text -eq '2 of 3 chats') "a word, in capitals or not: $(Shown)"
$ui.SyncFind.Text = ' c  only '; Pump 50; Ok ((Shown) -eq 'Only in C') "every word counts, in any order: $(Shown)"
$ui.SyncFind.Text = '[a-z]*'; Pump 50; Ok (-not @($ui.SyncList.ItemsSource).Count) 'signs are just signs'
Ok ($ui.SyncNone.Visibility -eq 'Visible' -and $ui.SyncListCard.Visibility -eq 'Collapsed' -and $ui.SyncEmpty.Visibility -eq 'Collapsed' -and $ui.SyncTools.Visibility -eq 'Visible') "nothing found: it says so ('$($ui.SyncNoneText.Text)')"
Snap $script:Win.Content "$D\none.png"
Click $ui.SyncShowAll; Pump 50; Ok ((Shown) -eq $all -and $ui.SyncFind.Text -eq '' -and $ui.SyncNone.Visibility -eq 'Collapsed') 'and one click shows all again'

# 2. The account
$menu = New-SideMenu 'filter'
Ok ($menu.Items.Count -eq 4 -and $menu.Items[0].Tag.Item -eq '' -and $menu.Items[0].IsChecked) 'its menu has all accounts, and each one'
Pick $menu $A; Pump 50; Ok ((Shown) -match 'Only in A' -and (Shown) -match 'Split chat' -and (Shown) -notmatch 'Only in C' -and $ui.SyncWhoName.Text -eq 'Alex') "the chats Alex has: $(Shown)"
Pick (New-SideMenu 'filter') $B; Pump 50; Ok ((Shown) -eq 'Split chat') "the chats Sam has: $(Shown)"
Ok (@((New-SideMenu 'filter').Items | ? { $_.IsChecked })[0].Tag.Item -eq $B) 'the menu ticks the one picked'
$ui.SyncFind.Text = 'only'; Pump 50; Ok (-not @($ui.SyncList.ItemsSource).Count -and $ui.SyncNoneText.Text -like 'Sam *') "both together ('$($ui.SyncNoneText.Text)')"
$ui.SyncFind.Text = ''; Pick (New-SideMenu 'filter') ''; Pump 50; Ok ((Shown) -eq $all -and $ui.SyncWhoName.Text -eq 'All accounts') 'and back to all'
$width = $ui.SyncWho.ActualWidth; Set-SyncAccount $C; Pump 50; Ok ($ui.SyncWho.ActualWidth -eq $width) 'the button stays as wide'; Set-SyncAccount ''

# 3. Ticks stay while other chats are looked up
$ui.SyncFind.Text = 'in a'; Pump 50; Click $ui.SyncSelectAll; Pump 50
Ok ($ui.SyncSelectAll.IsChecked -eq $true -and (@($script:SyncRows | ? { $_.Ticked }) | % { $_.Title }) -eq 'Only in A' -and $ui.SyncGo.Content -eq 'Sync 1 chat') 'Select all ticks only what is shown'
$ui.SyncFind.Text = 'split'; Pump 50
Ok ($ui.SyncSelectAll.IsChecked -eq $false -and $ui.SyncGo.Content -eq 'Sync 1 chat' -and $ui.SyncNote.Text -like 'Includes 1 chat not shown*') "a tick stays, and it says so: '$($ui.SyncNote.Text)'"
Click $ui.SyncSelectAll; Pump 50; Ok ($ui.SyncGo.Content -eq 'Sync 2 chats' -and $ui.SyncCount.Text -eq '2 of 3 selected') 'another one joins it'
Snap $script:Win.Content "$D\search.png"
$ui.SyncFind.Text = ''; Pump 200; Ok ($null -eq $ui.SyncSelectAll.IsChecked -and $ui.SyncNote.Text -like 'Nothing is deleted*') 'with the search gone both are there, ticked'
Set-SyncAccount $A; Pump 200; Snap $script:Win.Content "$D\account.png"; Set-SyncAccount ''
$ui.SyncFind.Text = 'x'; Ok ($ui.SyncFindClear.Visibility -eq 'Visible') 'the cross is there once something is typed'; Click $ui.SyncFindClear; Ok ($ui.SyncFind.Text -eq '' -and $ui.SyncFindClear.Visibility -eq 'Collapsed') 'and clears it'
Open-SyncPage; Pump 50; Ok (-not @($script:SyncRows | ? { $_.Ticked }).Count) 'opened anew, nothing is ticked'
$ui.SyncFind.Text = 'x'; Set-SyncAccount $C; Show-Page 'home'; Open-SyncPage; Pump 50; Ok ((Shown) -eq $all -and $ui.SyncFind.Text -eq '' -and $ui.SyncWhoName.Text -eq 'All accounts') 'and nothing is left of the last search'

# 4. Only the ticked chats are synced, shown or not
$script:TestAnswer = { param($t) [pscustomobject]@{ Ok = $true; Text = ''; Switch = $false } }
$ui.SyncFind.Text = 'in a'; Click $ui.SyncSelectAll; $ui.SyncFind.Text = 'in c'; Click $ui.SyncGo
$n = 0; while (($script:Job -or $script:BusyOn) -and $n++ -lt 600) { Pump 100; Update-Job }
$has = { param($id, $s) [bool](Get-ChildItem "$env:APPDATA\Claude\claude-code-sessions\$id" -Recurse -Filter "local_$s.json") }
Ok ((& $has $B s2) -and (& $has $C s2) -and -not (& $has $A s3) -and -not (& $has $B s3)) 'the ticked chat is synced though it was not shown, and the shown one is not'

# 5. Many chats
$t = @($script:State.Rows)[0]; $script:State.Rows = @(foreach ($i in 1..2000) { $x = $t.PSObject.Copy(); $x.Title = "Chat $i about something"; $x.Key = "local_$i"; $x.Status = @{ $A = 'ok'; $B = 'behind'; $C = 'missing' }; $x.DeletedAt = @{}; $x })
Open-SyncPage; Pump 300; $clock = [Diagnostics.Stopwatch]::StartNew(); $ui.SyncFind.Text = 'something 1999'; $script:Win.UpdateLayout(); $ms = $clock.ElapsedMilliseconds
Ok ((Shown) -eq 'Chat 1999 about something' -and $ms -lt 1500) "one of 2000 chats is found in $ms ms"
"errors: $($Error.Count) $($Error[0])"
$script:Win.Close(); Stop-Worker
