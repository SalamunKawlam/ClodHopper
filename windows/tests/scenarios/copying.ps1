# Finding chats on the copy page: the search, the filter, the folders, and ticks that stay.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { [void][System.Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [System.Reflection.BindingFlags]'Instance,NonPublic').Invoke($b, @()) }      # as the mouse does it
function Pick($menu, [string]$id) { @($menu.Items | ? { $_.Tag.Item -eq $id })[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))) }
function Snap($el, [string]$to) {
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]($el.ActualWidth * 1.5)), ([int]($el.ActualHeight * 1.5)), 144, 144, ([System.Windows.Media.PixelFormats]::Pbgra32); $bmp.Render($el)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp)); $fs = [IO.File]::Create($to); $enc.Save($fs); $fs.Close()
}
function Find-Boxes($el) { if ($el -is [System.Windows.Controls.CheckBox]) { $el }; for ($n = 0; $n -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $n++) { Find-Boxes ([System.Windows.Media.VisualTreeHelper]::GetChild($el, $n)) } }
function Folders { $script:Win.UpdateLayout(); @(Find-Boxes $ui.CopyList | ? { $_.Tag -eq 'folder' }) }
function Heads { (@($ui.CopyList.ItemsSource) | % { if ($_.Start) { "[$($_.Folder.Path)]" }; $_.Title }) -join ' ' }
function Ticked { "$(@($script:Lists.Copy.Rows | ? { $_.Ticked } | % { $_.Title } | sort) -join ',') $($ui.CopyGo.Content)" }
$A = 'aaaaaaaa-0000-0000-0000-000000000001'; $B = 'bbbbbbbb-0000-0000-0000-000000000002'; $C = 'cccccccc-0000-0000-0000-000000000003'; $D = $env:USERPROFILE
$script:Win.WindowStartupLocation = 'Manual'; $script:Win.Left = -20000; $script:Win.ShowInTaskbar = $false; $script:Win.Show()
Invoke-Refresh -Quiet; while ($script:Job) { Pump 100; Update-Job }

# 1. The chats of one account that the other lacks something of, on a card for each folder
$keep = $script:State.Rows; $t = @($keep)[0]; $i = 0
$script:State.Rows = @(foreach ($x in 'b 1|D:\Zoo\alpha|missing', 'c 2|D:\Any\beta|behind', 'a 3|d:\zoo\Alpha\|split', 'd 4||missing', 'e 5|D:\Any\beta|missing', 'same 6|D:\Any\beta|ok') {
    $n = $t.PSObject.Copy(); $n.Title, $n.Folder, $is = $x -split '\|'; $n.Key = "local_$x"; $n.Progress = 1700000900000 - $i++; $n.Status = @{ $A = 'ok'; $B = $is; $C = 'missing' }; $n.DeletedAt = @{}; $n })
$script:CopyFrom = $A; $script:CopyTo = $B; Open-CopyPage; Pump 400
$all = '[D:\Zoo\alpha] b 1 a 3 [D:\Any\beta] c 2 e 5 [No folder] d 4'
Ok ((Heads) -eq $all) "each folder has its card: $(Heads)"
Ok ((Ticked) -eq ' Copy' -and -not $ui.CopyGo.IsEnabled -and $ui.CopyCount.Text -eq '5 chats' -and $ui.CopyNote.Text -eq 'Tick the chats to copy.') 'nothing is ticked at first, and it says what to do'
$row = @{}; foreach ($r in $script:Lists.Copy.Rows) { $row[$r.Title] = $r }
Ok ($row['b 1'].Detail -eq 'Not in Sam yet' -and $row['b 1'].Tip -eq "D:\Zoo\alpha`nNot in Sam yet" -and $row['d 4'].Tip -eq 'Not in Sam yet' -and $row['b 1'].When) 'a chat says how it differs and when it was used, and pointing at it shows its folder'

# 2. The search and the filter
$ui.CopyFind.Text = 'zoo A'; Pump 50; Ok ((Heads) -eq '[D:\Zoo\alpha] b 1 a 3' -and $ui.CopyCount.Text -eq '2 of 5 chats' -and $ui.CopyFindClear.Visibility -eq 'Visible') "the search looks at titles and folders: $(Heads)"
Click $ui.CopyFindClear; Pump 50; Ok ((Heads) -eq $all -and $ui.CopyFind.Text -eq '') 'the cross clears it'
$menu = New-SideMenu 'kind'; Ok ((@($menu.Items | % { $_.Header }) -join ', ') -eq 'All chats, Not there yet, Newer messages, Split chats') 'the filter has its menu'
$width = $ui.CopyOnly.ActualWidth
foreach ($k in @('missing', '[D:\Zoo\alpha] b 1 [D:\Any\beta] e 5 [No folder] d 4', 'Not there yet'), @('behind', '[D:\Any\beta] c 2', 'Newer messages'), @('split', '[d:\zoo\Alpha\] a 3', 'Split chats')) {
    Pick (New-SideMenu 'kind') $k[0]; Pump 50; Ok ((Heads) -eq $k[1] -and $ui.CopyOnlyName.Text -eq $k[2] -and $ui.CopyOnly.ActualWidth -eq $width) "$($k[2]): $(Heads)"
}
$ui.CopyFind.Text = 'beta'; Pump 50
Ok (-not @($ui.CopyList.ItemsSource).Count -and $ui.CopyNone.Visibility -eq 'Visible' -and $ui.CopyListCard.Visibility -eq 'Collapsed' -and $ui.CopyEmpty.Visibility -eq 'Collapsed' -and $ui.CopyTools.Visibility -eq 'Visible') "nothing is both: '$($ui.CopyNoneText.Text)'"
Snap $script:Win.Content "$D\copy-none.png"
Click $ui.CopyShowAll; Pump 50; Ok ((Heads) -eq $all -and $ui.CopyOnlyName.Text -eq 'All chats' -and $ui.CopyNone.Visibility -eq 'Collapsed') 'one click shows all again'

# 3. Ticks
Click (Folders)[1]; Ok ((Ticked) -eq 'c 2,e 5 Copy 2 chats' -and $null -eq $ui.CopySelectAll.IsChecked -and $ui.CopyNote.Text -eq 'Only Sam changes, and you can undo it.') "a folder's box ticks its chats: $(Ticked)"
$ui.CopyFind.Text = 'd 4'; Pump 50; Click $ui.CopySelectAll
Ok ((Ticked) -eq 'c 2,d 4,e 5 Copy 3 chats' -and $ui.CopyCount.Text -eq '3 of 5 selected' -and $ui.CopyNote.Text -like 'Includes 2 chats not shown*') "ticks stay while others are looked up: '$($ui.CopyNote.Text)'"
$ui.CopyFind.Text = ''; Pump 300; Snap $script:Win.Content "$D\copy-light.png"
Set-Theme 'dark'; $size = $script:Win.Width, $script:Win.Height; $script:Win.Width = $script:Win.MinWidth; $script:Win.Height = $script:Win.MinHeight; Pump 500
Ok ($ui.CopyList.ActualHeight -gt 90 -and $ui.CopyFind.ActualWidth -gt 180) "the smallest window still has room for chats ($([int]$ui.CopyList.ActualHeight)) and the search ($([int]$ui.CopyFind.ActualWidth))"
Snap $script:Win.Content "$D\copy-dark-small.png"; Set-Theme 'light'; $script:Win.Width, $script:Win.Height = $size

# 4. Sorting, which both pages share
Click $ui.CopySelectAll; Pump 50; Ok ((Ticked) -like '*Copy 5 chats') 'Select all ticks the rest'
Pick (New-SortMenu) 'name'; Pump 50; Ok ((Heads) -eq '[d:\zoo\Alpha\] a 3 b 1 [D:\Any\beta] c 2 e 5 [No folder] d 4' -and (Ticked) -like '*Copy 5 chats') "by name, and the ticks stay: $(Heads)"
Open-SyncPage; Pump 50; Ok (@($ui.SyncList.ItemsSource)[0].Title -eq 'a 3') 'the sync page is sorted the same way'
Open-CopyPage; Pump 50; Ok ((Heads) -like '`[d:\zoo\Alpha\`] a 3*' -and (Ticked) -eq ' Copy') 'opened again it stays sorted, with nothing ticked'
Set-ChatSort 'new'

# 5. Other accounts
$ui.CopyFind.Text = 'beta'; Pump 50; Set-CopyPick 'to' $C; Pump 300
Ok ((Heads) -eq '[D:\Any\beta] c 2 e 5 same 6' -and $ui.CopyFind.Text -eq 'beta' -and (Ticked) -eq ' Copy') "another account keeps the search and shows its own chats: $(Heads)"
Click $ui.SwapBtn; Pump 300; Ok ($ui.CopyEmpty.Visibility -eq 'Visible' -and $ui.CopyTools.Visibility -eq 'Collapsed' -and $ui.CopyNone.Visibility -eq 'Collapsed' -and $ui.CopyBar.Visibility -eq 'Collapsed') 'nothing to copy: no search either'
Show-Page 'home'; $script:CopyFrom = $A; $script:CopyTo = $B; Open-CopyPage; Pump 50; Ok ((Heads) -eq $all -and $ui.CopyFind.Text -eq '') 'opened anew, nothing is left of the last search'

# 6. Many chats
$script:State.Rows = @(foreach ($i in 1..2000) { $x = $t.PSObject.Copy(); $x.Title = "Chat $i about something"; $x.Key = "local_$i"; $x.Status = @{ $A = 'ok'; $B = 'missing'; $C = 'missing' }; $x.DeletedAt = @{}; $x })
Open-CopyPage; Pump 300; $clock = [Diagnostics.Stopwatch]::StartNew(); $ui.CopyFind.Text = 'something 1999'; $script:Win.UpdateLayout(); $ms = $clock.ElapsedMilliseconds
Ok ((Heads) -like '*Chat 1999 about something' -and $ui.CopyCount.Text -eq '1 of 2000 chats' -and $ms -lt 1500) "one of 2000 chats is found in $ms ms"

# 7. Only the ticked chats are copied, shown or not, and only to that account
$script:State.Rows = $keep; $script:CopyTo = $C; Open-CopyPage; Pump 50; "   from Alex to the third: $(Heads)"
$script:TestAnswer = { param($t) [pscustomobject]@{ Ok = $true; Text = ''; Switch = $false } }
$ui.CopyFind.Text = 'only in a'; Click $ui.CopySelectAll; $ui.CopyFind.Text = 'split'; Pump 50; Ok ((Ticked) -eq 'Only in A Copy 1 chat') 'one real chat is ticked, and not shown'
Click $ui.CopyGo; $n = 0; while (($script:Job -or $script:BusyOn) -and $n++ -lt 600) { Pump 100; Update-Job }
$has = { param($id, $s) [bool](Get-ChildItem "$env:APPDATA\Claude\claude-code-sessions\$id" -Recurse -Filter "local_$s.json") }
Ok ((& $has $C s2) -and -not (& $has $B s2) -and -not (& $has $C s1) -and -not (& $has $A s3)) 'it is copied to that account, and nothing else is'
"errors: $($Error.Count) $($Error[0])"
$script:Win.Close(); Stop-Worker
