$cs="$env:APPDATA\Claude\claude-code-sessions"; $B='bbbbbbbb-0000-0000-0000-000000000002'; $D='dddddddd-0000-0000-0000-000000000004'
$script:TestAnswer = { param($t, $x, $in) "   dialog: $t"; [pscustomobject]@{ Ok = $true; Text = $in } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Ok($cond, $what) { "   {0,-64}{1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Sub($id) { @($ui.AccountList.ItemsSource | ? { $_.Id -like "$id*" })[0].Sub }
function List { "   $((@($ui.AccountList.ItemsSource) | % { "$($_.Name) [$($_.Sub)]" }) -join '; ')" }
function Snap { (Get-ChildItem "$cs\$B\0rg*" -Recurse -File | % { $_.Name + (Get-FileHash $_.FullName).Hash }) -join '|' }
$old = Snap
Invoke-Refresh -Quiet; Wait-J; List
Ok ((Sub bbbb) -eq '0 chats') 'chats in a workspace that is not open are not counted'
Ok ((Sub dddd) -eq '0 chats') 'new account without a chat folder is listed'
Ok ((Sub eeee) -like 'Open its Code tab*') 'account with an unknown workspace says what to do'
Ok ($ui.SyncTitle.Text -notlike 'Every account has*') 'not reported as already the same'
Click $ui.OpenCopyPage; Ok ($ui.CopyPage.Visibility -eq 'Visible') 'copy page opens'; Show-Page 'home'
Click $ui.SyncAllBtn; Wait-J; List
"   home: $($ui.SyncTitle.Text) / $($ui.InfoText.Text)"
Ok (@(Get-ChildItem "$cs\$B\0e000000-0000-0000-0000-00000000000e\local_*.json" -EA SilentlyContinue).Count -eq 3) 'account 2: every chat in its open workspace'
Ok (@(Get-ChildItem "$cs\$D\0d000000-0000-0000-0000-00000000000d\local_*.json" -EA SilentlyContinue).Count -eq 3) 'new account: every chat in its open workspace'
Ok ((Snap) -eq $old) 'copies in the other workspace untouched'
Ok ((Sub bbbb) -eq '3 chats' -and (Sub dddd) -eq '3 chats') 'counts after sync'
Ok ($ui.SyncTitle.Text -like 'Every account has*') 'now reported as the same'
$script:Win.Close()