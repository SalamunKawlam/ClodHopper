# Saved sign-ins: switches that are cut short, damaged settings, and Add account
# bringing back the same account.
$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'
$app = "$env:APPDATA\Claude"; $logins = "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins"
function Ok($cond, $what) { "   {0,-78} {1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Put($path, $text) { [void][IO.Directory]::CreateDirectory((Split-Path $path)); [IO.File]::WriteAllText($path, $text) }
$parts = 'Local Storage\leveldb\1.log', 'Session Storage\1.log', 'IndexedDB\https_claude.ai_0\1.log', 'Network\Cookies', 'Network\Cookies-journal'
function Config($id, $t) { '{"oauth:tokenCache":"TOKEN-' + $t + '","lastKnownAccountUuid":"' + $id + '"}' }
function Reset {
    foreach ($d in $logins, "$app\Local Storage", "$app\Session Storage", "$app\IndexedDB", "$app\Network") { if (Test-Path $d) { Microsoft.PowerShell.Management\Remove-Item $d -Recurse -Force } }
    Put "$app\config.json" ('{"keepMe":1,' + (Config $A 'A').Substring(1))
    foreach ($p in $parts) { Put "$app\$p" 'A'; Put "$logins\$B\$p" 'B' }
    Put "$logins\$B\login.json" (Config $B 'B')
}
# Who is signed in, and whose files are there: 'A AAAAA' is all of A.
function Now {
    $id = Get-SignedInAccountId
    $(if ($id -eq $A) { 'A' } elseif ($id -eq $B) { 'B' } else { '-' }) + ' ' + (($parts | % { if (Test-Path "$app\$_") { [IO.File]::ReadAllText("$app\$_") } else { '.' } }) -join '')
}

Reset; Switch-ClaudeLogin $B; $there = Now; Switch-ClaudeLogin $A
Ok ($there -eq 'B BBBBB' -and (Now) -eq 'A AAAAA') "1. there and back: '$there', then '$(Now)'"
Ok ([IO.File]::ReadAllText("$app\config.json") -match 'keepMe') '   other settings kept'

# 2. The PC turns off while A's files are being taken out, after any number of them
$script:DieAt = 0; $script:Step = 0
function Remove-Item { $script:Step++; if ($script:DieAt -and $script:Step -ge $script:DieAt) { throw 'the PC is off' }; Microsoft.PowerShell.Management\Remove-Item @args }
$bad = @()
foreach ($n in 1..6) {
    Reset; [void](Save-CurrentLogin)
    $script:Step = 0; $script:DieAt = $n
    try { Remove-ActiveLogin } catch { }
    $script:DieAt = 0
    Repair-SavedLogins
    Switch-ClaudeLogin $B; $there = Now
    Switch-ClaudeLogin $A
    if ($there -ne 'B BBBBB' -or (Now) -ne 'A AAAAA') { $bad += "$n ('$there', '$(Now)')" }
}
Ok ($bad.Count -eq 0) "2. cut short, then there and back: nothing lost. Wrong: $($bad -join ', ')"

# 3. What an earlier version left when it was cut short: signed in, but files missing
Reset; [void](Save-CurrentLogin)
foreach ($p in 'Local Storage', 'Session Storage', 'Network\Cookies') { Remove-Item "$app\$p" -Recurse -Force }
Put "$app\Network\Cookies-journal" 'x'
Switch-ClaudeLogin $B; Switch-ClaudeLogin $A
Ok ((Now) -eq 'A AAAAA') "3. missing files come from the saved copy: '$(Now)'"
Reset; [void](Save-CurrentLogin)
Put "$app\Network\Cookies" 'n'; Remove-Item "$app\Network\Cookies-journal"
Switch-ClaudeLogin $B; Switch-ClaudeLogin $A
Ok ((Now) -eq 'A AAAn.') "   newer cookies never get an older journal: '$(Now)'"

# 4. Settings
Reset; Put "$app\config.json" ''
Switch-ClaudeLogin $B
Ok ((Now) -eq 'B BBBBB') "4. empty settings file: the switch really happens: '$(Now)'"
Reset; Put "$app\config.json" '{"oauth:tokenCache":'
$err = ''; try { Switch-ClaudeLogin $B } catch { $err = "$_" }
Ok ($err -and [IO.File]::ReadAllText("$app\config.json") -eq '{"oauth:tokenCache":' -and (Test-Path "$app\Network\Cookies")) '   damaged settings file: refused, nothing changed'

# 5. Add account
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add("$t :: $x"); [pscustomobject]@{ Ok = $true; Text = $in } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
Reset; Update-ClaudeState -Force; Invoke-Refresh -Quiet; Wait-J
Click $ui.AddBtn; Wait-J; Wait-J
Ok ($script:Asked[0] -like '*If a browser opens*' -and $ui.InfoText.Text -like 'Claude is opening*') '5. Add account says to look at the browser too'
Start-Sleep -Milliseconds 50; Put "$app\config.json" (Config $A 'A'); Update-Look; Wait-J
Ok ($ui.InfoText.Text -like 'Claude signed in to Alex again, not a different account*') "   the same account came back: '$($ui.InfoText.Text)'"
Click $ui.AddBtn; Wait-J; Wait-J
Start-Sleep -Milliseconds 50; Put "$app\config.json" (Config $B 'B'); Update-Look; Wait-J
Ok ($ui.InfoText.Text -like 'Claude is opening on its sign-in screen*' -and -not $script:AddingFrom) '   another account: nothing to warn about'
$script:Win.Close()
