$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$cs = "$env:APPDATA\Claude\claude-code-sessions"
$O = (Get-ChildItem "$cs\$A" -Directory)[0].Name
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add("$t :: $x"); [pscustomobject]@{ Ok = $true; Text = $in } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Has($acct, $sid) { Test-Path "$cs\$acct\$O\$sid.json" }
function Mark($acct, $sid) { Test-Path "$cs\$acct\$O\deleted_$($sid.Substring(6))" }
function State($sid) { $out = ''; foreach ($p in @(@('A',$A),@('B',$B),@('C',$C))) { $out += $p[0] + ':' + $(if (Has $p[1] $sid) { 'card' } else { '-' }) + $(if (Mark $p[1] $sid) { '+mark' } else { '' }) + ' ' }; $out.Trim() }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Home { "   home: '$($ui.SyncTitle.Text)' | deleted card: $(if ($ui.DeletedCard.Visibility -eq 'Visible') { "'$($ui.DeletedTitle.Text)'" } else { 'hidden' }) | info: '$(if ($ui.InfoBar.Visibility -eq 'Visible') { $ui.InfoText.Text })'" }
function Ok($name, $cond) { "{0,-70} {1}" -f $name, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
$now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()

# 'Only in A' (s2) was deleted in B; C still has an old copy that it deleted later (card + newer mark).
[IO.File]::WriteAllText("$cs\$B\$O\deleted_s2", [string]$now)
Copy-Item "$cs\$A\$O\local_s2.json" "$cs\$C\$O\local_s2.json"
[IO.File]::WriteAllText("$cs\$C\$O\deleted_s2", [string]$now)
# A has an old mark for the split chat but used it after: not deleted.
[IO.File]::WriteAllText("$cs\$A\$O\deleted_s1", '1600000000000')
$before = @{}; Get-ChildItem $cs -Recurse -File | ? { $_.Name -like '*s2*' } | % { $before[$_.FullName] = (Get-FileHash $_.FullName).Hash }
$tx = @(Get-ChildItem "$env:USERPROFILE\.claude\projects" -Recurse -Filter '*.jsonl').Count

$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false
$script:Win.Show()
Invoke-Refresh -Quiet; Wait-J; $script:Win.UpdateLayout()
"1. Start: s2 $(State local_s2)"; Home
$row1 = @($script:State.Rows | ? { $_.Key -eq 'local_s1' })[0]
Ok '   chat used after an old deleted mark counts as there' ($row1.Status[$A] -ne 'deleted')
Ok '   home shows 1 chat to review' ($ui.DeletedCard.Visibility -eq 'Visible' -and $ui.DeletedTitle.Text -like '1 chat was deleted*')

Open-SyncPage
Ok '   Sync specific chats does not list it' (-not (@($script:Lists.Sync.Rows | ? { $_.Key -eq 'local_s2' }).Count))
Click $ui.MenuBtn; Ok '   the corner button goes back' ($ui.HomePage.Visibility -eq 'Visible')

# 2. Sync all leaves it alone
Click $ui.SyncAllBtn; Wait-J
"2. After Sync all: s2 $(State local_s2)"; Home
Ok '   not put back in B, C keeps its card and mark' ((State local_s2) -eq 'A:card B:-+mark C:card+mark')

# 3. Review page
Click $ui.DeletedBtn; $script:Win.UpdateLayout()
$item = @($ui.DeletedList.ItemsSource)[0]
"3. Review page: '$($item.Title)' / '$($item.Detail)'"
Ok '   detail names where it was deleted, the avatars where it still is' ($item.Detail -like 'Deleted in Account cccccccc and Sam *' -and ((@($item.Who) | % { "$($_.Tip) $($_.Full)" }) -join ', ') -eq 'In Alex 1, Deleted in Sam 0, Deleted in Account cccccccc 0')

# 4. Bring back, by clicking the row's button
$cont = $ui.DeletedList.ItemContainerGenerator.ContainerFromItem($item)
$q = New-Object System.Collections.Queue; $q.Enqueue($cont); $btn = $null
while ($q.Count) { $v = $q.Dequeue(); if ($v -is [System.Windows.Controls.Button] -and $v.Tag -eq 'restore') { $btn = $v; break }; for ($k=0; $k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v); $k++) { $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v,$k)) } }
Click $btn; Wait-J; Wait-J
"4. Bring back: s2 $(State local_s2)"; Home
Ok '   in every account, no marks left' ((State local_s2) -eq 'A:card B:card C:card')
Ok '   result says so; review card gone' ($ui.InfoText.Text -like 'Brought back 1 deleted chat*' -and $ui.DeletedCard.Visibility -ne 'Visible')

# 5. Undo puts it back as it was
Click $ui.UndoBtn; Wait-J
"5. Undo: s2 $(State local_s2)"; Home
$same = $true; foreach ($k in $before.Keys) { if (-not (Test-Path $k) -or (Get-FileHash $k).Hash -ne $before[$k]) { $same = $false; "   differs: $k" } }
$extra = @(Get-ChildItem $cs -Recurse -File | ? { $_.Name -like '*s2*' -and -not $before.ContainsKey($_.FullName) }); Ok '   every file for this chat exactly as before, none extra' ($extra.Count -eq 0 -and $same)

# 6. Delete everywhere
Click $ui.DeletedBtn; $script:Win.UpdateLayout()
Invoke-DeletedChoice (@($ui.DeletedList.ItemsSource)[0]) 'delete'; Wait-J
"6. Delete everywhere: s2 $(State local_s2)"; Home
Ok '   no card anywhere, every account marked' ((State local_s2) -eq 'A:-+mark B:-+mark C:-+mark')
Ok '   conversation files all kept' (@(Get-ChildItem "$env:USERPROFILE\.claude\projects" -Recurse -Filter '*.jsonl').Count -eq $tx)
Ok '   gone from every list in the window' (-not (@($script:State.Rows | ? { $_.Key -eq 'local_s2' }).Count) -and $ui.DeletedCard.Visibility -ne 'Visible')
Ok '   back on home (nothing left to review)' ($ui.HomePage.Visibility -eq 'Visible')

# 7. Undo the delete
Click $ui.UndoBtn; Wait-J
"7. Undo: s2 $(State local_s2)"; Home
$same = $true; foreach ($k in $before.Keys) { if (-not (Test-Path $k) -or (Get-FileHash $k).Hash -ne $before[$k]) { $same = $false; "   differs: $k" } }
$extra = @(Get-ChildItem $cs -Recurse -File | ? { $_.Name -like '*s2*' -and -not $before.ContainsKey($_.FullName) }); Ok '   every file for this chat exactly as before, none extra' ($extra.Count -eq 0 -and $same)

# 8. Copy page never offers it to an account that deleted it
Open-CopyPage
Set-CopyPick 'from' $A
Set-CopyPick 'to' $B
Ok '8. copy Alex -> Sam does not list it' (-not (@($script:Lists.Copy.Rows | ? { $_.Key -eq 'local_s2' }).Count))
Show-Page 'home'

"--- dialogs:"; $script:Asked | % { "   $_" }
$script:Win.Close()
