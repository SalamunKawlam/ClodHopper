# A Windows user whose name has letters from outside this PC's language, starting the
# app from PowerShell 7 (Run-Tests.ps1 sets both up).
$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$cs = "$env:APPDATA\Claude\claude-code-sessions"
function Ok($cond, $what) { "   {0,-60} {1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
$script:TestAnswer = { param($t, $x, $in) [pscustomobject]@{ Ok = $true; Text = $in } }
Ok ($env:LOCALAPPDATA -match '[^\x00-\xFF]') 'the user folder has such a name'
if ($script:Splash) { Ok ([ClaudeAccounts.ThreadScanner].Assembly.Location -like '*\ClaudeAccountsCore.dll') 'the ready-made code is used; nothing is compiled' }
else {
    $rules = @([IO.Directory]::GetAccessControl($env:TEMP).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    Ok ($env:TEMP -like "$env:ProgramData\ClodHopper-S-1-*" -and $rules.Count -eq 1 -and $rules[0].IdentityReference -eq [Security.Principal.WindowsIdentity]::GetCurrent().User) 'compiled in a folder that only this user can open'
    Ok ([bool]('ClaudeAccounts.Dpi' -as [type])) "Windows' own functions are there too"
}
Invoke-Refresh -Quiet; Wait-J
Ok (@($ui.AccountList.ItemsSource).Count -eq 3 -and $ui.SyncTitle.Text -notmatch "Couldn't") "chats checked: '$($ui.SyncTitle.Text)'"
Click $ui.SyncAllBtn; Wait-J; Wait-J
Ok (@(Get-ChildItem $cs -Recurse -Filter 'local_s*.json').Count -eq 9) "synced: '$($ui.InfoText.Text)'"
Click $ui.UndoBtn; Wait-J; Wait-J
Ok (@(Get-ChildItem $cs -Recurse -Filter 'local_s*.json').Count -eq 4) "undone: '$($ui.InfoText.Text)'"
Click $ui.AddBtn; Wait-J; Wait-J
Ok (Test-Path "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$A\Network\Cookies") 'sign-in saved'
$old = "$env:TEMP\ClaudeAccounts\99999999-old"; [void][IO.Directory]::CreateDirectory($old)
Stop-Worker; Invoke-Refresh -Quiet; Wait-J
Ok (-not (Test-Path $old) -and $script:Inbox -like "*\$PID-*") 'work left by a window that has gone is cleared, never run'
$script:Win.Close()
