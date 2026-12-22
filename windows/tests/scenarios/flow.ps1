$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$cs = "$env:APPDATA\Claude\claude-code-sessions"
$ids = Get-Content "$env:USERPROFILE\..\ids.json" -Raw | ConvertFrom-Json
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add($t); $ok = -not ($env:DLG_NO -and $t -like "*$env:DLG_NO*"); $txt = $in; if ($null -ne $in -and $env:DLG_INPUT) { $txt = $env:DLG_INPUT }; [pscustomobject]@{ Ok = $ok; Text = $txt } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Token { (Get-Content "$env:APPDATA\Claude\config.json" -Raw | ConvertFrom-Json).'oauth:tokenCache' }
function Has($acct, $sid) { [bool](Get-ChildItem "$cs\$acct" -Recurse -Filter "$sid.json" -EA SilentlyContinue) }
function Where-Chat($sid) { $o = ''; if (Has $A $sid) { $o += 'A' }; if (Has $B $sid) { $o += 'B' }; if (Has $C $sid) { $o += 'C' }; $o }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Thread { $f = Get-ChildItem "$env:USERPROFILE\.claude\projects" -Recurse -Filter '11111111-*.jsonl'; $map=@{}; foreach ($ln in [IO.File]::ReadAllLines($f.FullName)) { $o = $ln | ConvertFrom-Json; $map[$o.uuid] = $o.parentUuid }; $x = $ids.a3; $n = @(); while ($x) { $n = @(($ids.PSObject.Properties | ? { $_.Value -eq $x }).Name) + $n; $x = $map[$x] }; $n -join '>' }
function Find-Visual($root, [scriptblock]$test) { $q = New-Object System.Collections.Queue; $q.Enqueue($root); while ($q.Count) { $v = $q.Dequeue(); if (& $test $v) { return $v }; for ($k=0; $k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($v); $k++) { $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($v,$k)) } }; $null }
function Account-Button($name) { $script:Win.UpdateLayout(); $c = $ui.AccountList.ItemContainerGenerator.ContainerFromItem(@($ui.AccountList.ItemsSource | ? { $_.Name -eq $name })[0]); Find-Visual $c { param($v) $v -is [System.Windows.Controls.Button] -and $v.Tag -eq 'go' } }
function Home { "   home: '$($ui.SyncTitle.Text)' | info: '$(if ($ui.InfoBar.Visibility -eq 'Visible') { $ui.InfoText.Text })' | undo shown: $($ui.UndoCard.Visibility -eq 'Visible')" }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false
$script:Win.Show()
Invoke-Refresh -Quiet; Wait-J; $script:Win.UpdateLayout()
"1. Accounts: $(@($ui.AccountList.ItemsSource | % { "$($_.Name) [$($_.Sub)] $(if ($_.Here) { 'Signed in' } else { $_.Action })" }) -join '; ')"; Home

# 2. Copy page: from Work(C) to Alex(A)
Click $ui.OpenCopyPage
"2. Copy page opened: from $(Get-ShortName $script:CopyFrom) to $(Get-ShortName $script:CopyTo): '$($ui.CopySummary.Text)' button '$($ui.CopyGo.Content)'"
(@($ui.FromChips.Children | ? { $_.Tag -eq $C })[0]).IsChecked = $true
"   picked from=cccccccc: to-chip for C disabled: $(-not (@($ui.ToChips.Children | ? { $_.Tag -eq $C })[0]).IsEnabled); list: $(@($script:CopyRows | % { "$($_.Title) ($($_.Detail))" }) -join '; ')"
(@($ui.ToChips.Children | ? { $_.Tag -eq $A })[0]).IsChecked = $true
"   to=Alex: '$($ui.CopySummary.Text)' button '$($ui.CopyGo.Content)'"
Click $ui.CopyGo; Wait-J
"   After copy: 'Only in C' in $(Where-Chat local_s3) (want AC); page: home=$($ui.HomePage.Visibility -eq 'Visible')"; Home

# 3. Sync specific: tick 'Only in A' by clicking its row checkbox
Open-SyncPage; $script:Win.UpdateLayout()
"3. Sync page rows: $(@($script:SyncRows | % { "$($_.Title) ($($_.Detail))" }) -join '; '); button '$($ui.SyncGo.Content)' enabled $($ui.SyncGo.IsEnabled)"
$row = @($script:SyncRows | ? { $_.Title -eq 'Only in A' })[0]
$cb = Find-Visual ($ui.SyncList.ItemContainerGenerator.ContainerFromItem($row)) { param($v) $v -is [System.Windows.Controls.CheckBox] }
$cb.IsChecked = $true; $cb.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
"   ticked by row: button '$($ui.SyncGo.Content)'"
Click $ui.SyncGo; Wait-J
"   After: 'Only in A' in $(Where-Chat local_s2) (want ABC); split chat thread untouched: $(Thread)"; Home

# 4. Sync all
Click $ui.SyncAllBtn; Wait-J
"4. Sync all: thread $(Thread); 'Only in C' in $(Where-Chat local_s3)"; Home
Open-SyncPage; "   sync page now empty message shown: $($ui.SyncEmpty.Visibility -eq 'Visible')"; Click $ui.SyncBack

# 5. Undo
Click $ui.UndoBtn; Wait-J
"5. Undo: thread $(Thread)"; Home

# 5b. Undo after the chat was used since the sync: the join stays
Click $ui.SyncAllBtn; Wait-J
$tf = (Get-ChildItem "$env:USERPROFILE\.claude\projects" -Recurse -Filter '11111111-*.jsonl').FullName
[IO.File]::AppendAllText($tf, ('{"parentUuid":"' + $ids.a3 + '","uuid":"99999999-0000-0000-0000-000000000009","type":"user"}' + [char]10))
Click $ui.UndoBtn; Wait-J
"5b. Undo after more messages: thread $(Thread) (want u1>a1>u2>a2>u3>a3)"; Home
# 6. Set up Sam (no saved sign-in) from its account button
$btn = Account-Button 'Sam'; "6. Sam button: '$($btn.Content)'"
Click $btn; Wait-J
"   token '$(Token)'"; Home
[IO.File]::WriteAllText("$env:APPDATA\Claude\config.json", '{"oauth:tokenCache":"TOKEN-B","lastKnownAccountUuid":"'+$B+'","keepMe":{"x":[1,[2,3]]}}')
[IO.File]::WriteAllText("$env:APPDATA\Claude\Network\Cookies", 'cookie-B')
Update-ClaudeState -Force; Invoke-Refresh -Quiet; Wait-J; $script:Win.UpdateLayout()
"7. Signed in to Sam: accounts $(@($ui.AccountList.ItemsSource | % { "$($_.Name):$(if ($_.Here) { 'here' } else { $_.Action })" }) -join ', ')"
Click (Account-Button 'Alex'); Wait-J
"   Switch to Alex: token '$(Token)', cookies '$(Get-Content "$env:APPDATA\Claude\Network\Cookies")', settings kept $((Get-Content "$env:APPDATA\Claude\config.json" -Raw) -match 'keepMe')"; Home
$script:Win.UpdateLayout()
Click (Account-Button 'Sam'); Wait-J
"   Switch to Sam: token '$(Token)', cookies '$(Get-Content "$env:APPDATA\Claude\Network\Cookies")'"

# 8. Claude open: cancel, then won't close
$env:FAKE_CLAUDE_RUNNING='1'; Update-ClaudeState -Force; $script:Win.UpdateLayout()
"8. footer: '$($ui.ClaudeState.Text)' / '$($ui.ClaudeBtn.Content)'"
$env:DLG_NO='Switch to'; Click (Account-Button 'Alex'); Wait-J; $env:DLG_NO=''
"   cancelled: token '$(Token)'"
$sw=[Diagnostics.Stopwatch]::StartNew(); Click (Account-Button 'Alex'); Wait-J
"   won't close: token '$(Token)' after $([int]$sw.Elapsed.TotalSeconds)s; actions $((Get-Content "$env:USERPROFILE\claude-actions.txt") -join ',')"
$env:FAKE_CLAUDE_RUNNING=''; Update-ClaudeState -Force

# 9. Rename via menu, forget via menu
$item = @($ui.AccountList.ItemsSource | ? { $_.Id -eq $C })[0]
$m = New-AccountMenu $item; "9. Menu for $($item.Name): $(@($m.Items | % Header) -join ', ')"
$env:DLG_INPUT='Work'; $m.Items[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))); $env:DLG_INPUT=''
"   renamed: $(@($ui.AccountList.ItemsSource | % Name) -join ', ')"
$hItem = @($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0]; $m2 = New-AccountMenu $hItem
$m2.Items[1].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent)))
"   forgot Alex: Alex action now '$(@($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0].Action)'"

# 10. Remove accounts
function Menu-Click($id, $header) {
    $it = @($ui.AccountList.ItemsSource | ? { $_.Id -eq $id })[0]
    $mi = @((New-AccountMenu $it).Items | ? { $_.Header -eq $header })[0]
    $mi.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))); Wait-J
}
function Ok($cond, $what) { "   {0,-64}{1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Ids { @($ui.AccountList.ItemsSource | % { $_.Id }) }
function Snap($acct) { (Get-ChildItem "$cs\$acct" -Recurse -File -EA SilentlyContinue | % { $_.FullName + (Get-FileHash $_.FullName).Hash }) -join '|' }
"10. menu for Work: $(@((New-AccountMenu (@($ui.AccountList.ItemsSource | ? { $_.Id -eq $C })[0])).Items | % { if ($_.Header) { $_.Header } else { '---' } }) -join ', ')"
# make C differ from the others so a sync would change it
$before = Snap $C
Menu-Click $C 'Remove account'
Ok (-not ((Ids) -contains $C)) 'removed account gone from the list'
Ok ($script:Asked[-1] -like 'Remove Work*') 'asked first'
Ok (-not (@(Read-ClaudeAccounts | % { $_.Name }) -contains $C)) 'left out of what sync reads'
Start-Sync $null $null $null 'Sync all chats?' '' 'Sync'; Wait-J
Ok ((Snap $C) -eq $before) 'sync leaves its chats exactly as they were'
Ok ((Test-Path "$cs\$C")) 'its chats are still on disk'
Menu-Click $B 'Remove account'
Ok (((Ids) -contains $B) -and $script:Asked[-1] -like 'Claude is signed in*') 'signed-in account: refused with a reason'
Menu-Click $A 'Remove and delete its chats'
Ok (-not (Test-Path "$cs\$A") -and -not ((Ids) -contains $A)) 'delete: folder gone, not listed'
Ok ((Test-Path "$env:USERPROFILE\.claude\projects")) 'conversation files kept'
# signing in to the removed account again brings it back
$cfg = Get-Content "$env:APPDATA\Claude\config.json" -Raw | ConvertFrom-Json; $cfg.lastKnownAccountUuid = $C
$cfg | ConvertTo-Json -Depth 20 | Set-Content "$env:APPDATA\Claude\config.json" -Encoding UTF8
Invoke-Refresh; Wait-J
Ok ((Ids) -contains $C) 'signed in to it again: back in the list'

"--- dialogs asked:"; $script:Asked | % { "   $_" }
$script:Win.Close()
