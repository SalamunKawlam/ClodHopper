$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$app = "$env:APPDATA\Claude"; $cs = "$app\claude-code-sessions"
$O = (Get-ChildItem "$cs\$A" -Directory)[0].Name
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add("$t :: $x"); [pscustomobject]@{ Ok = $true; Text = $in } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Ok($name, $cond) { "{0,-78} {1}" -f $name, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Info { $(if ($ui.InfoBar.Visibility -eq 'Visible') { $ui.InfoText.Text }) }
function Actions { (Get-Content "$env:USERPROFILE\claude-actions.txt" -EA SilentlyContinue) -join ',' }
function Backups { @([IO.Directory]::GetDirectories($app, 'claude-code-sessions_backup_*') | Sort-Object) }
# A file whose full path is $Length characters long.
function New-LongFile([string]$Dir, [int]$Length) {
    while ($Length - $Dir.Length -gt 120) { $Dir += '\' + ('d' * 60) }
    [void][IO.Directory]::CreateDirectory("\\?\$Dir")
    $f = $Dir + '\' + ('f' * ($Length - $Dir.Length - 1))
    [IO.File]::WriteAllText("\\?\$f", 'waiting')
    $f
}

# As Claude leaves them: fine where they are (255 characters), too long inside a backup.
$long = New-LongFile "$cs\$B\$O\waiting-input\local_s9" 255
$longer = New-LongFile "$cs\$C\$O\waiting-input\local_s9" 330
[IO.File]::SetAttributes("\\?\$longer", 'ReadOnly')
# Ten old backups, the oldest with a path that's too long.
1..10 | % { [void][IO.Directory]::CreateDirectory("$app\claude-code-sessions_backup_20200101_0000{0:00}" -f $_) }
$oldest = "$app\claude-code-sessions_backup_20200101_000001"
[void](New-LongFile $oldest 330)

$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false
$script:Win.Show()
Invoke-Refresh -Quiet; Wait-J; $script:Win.UpdateLayout()

# 1. Sync with paths that are too long once backed up
Click $ui.SyncAllBtn; Wait-J; Wait-J
"1. Sync: '$(Info)'"
Ok '   the sync worked' ((Info) -notlike 'Stopped*' -and (Test-Path "$cs\$B\$O\local_s3.json"))
$bk = (Backups)[-1]
Ok '   the backup has the long files too' ([IO.File]::Exists('\\?\' + $long.Replace($cs, $bk)) -and [IO.File]::Exists('\\?\' + $longer.Replace($cs, $bk)))
Ok '   the files themselves are untouched' ([IO.File]::ReadAllText("\\?\$long") -eq 'waiting' -and [IO.File]::Exists("\\?\$longer"))
Ok '   10 backups kept, the oldest one gone' ((Backups).Count -eq 10 -and -not [IO.Directory]::Exists($oldest))
Click $ui.UndoBtn; Wait-J; Wait-J
Ok '   undo works' (-not (Test-Path "$cs\$B\$O\local_s3.json") -and (Test-Path "$cs\$C\$O\local_s3.json"))

# 2. A backup that can't be made: nothing changes, and no half backup stays
$n = (Backups).Count
$hold = New-Object IO.FileStream "$cs\$C\$O\local_s3.json", 'Open', 'Read', 'None'
$err = $null
try { Copy-Folder $cs "$app\x-test"; } catch { $err = $_ }
Ok '2. copying a folder with a locked file fails instead of skipping it' ($null -ne $err)
$hold.Dispose(); Remove-Folder "$app\x-test"
Ok '   Remove-Folder clears it, read-only and long files included' (-not (Test-Path "$app\x-test"))

# 3. Delete while Claude is open. Signed in to Alex (A), who deleted s3; only C still has it.
[IO.File]::WriteAllText("$cs\$A\$O\deleted_s3", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
$env:FAKE_CLAUDE_RUNNING = '1'; Stop-Worker; Update-ClaudeState -Force
Invoke-Refresh -Quiet; Wait-J
Update-DeletedPage; $before = Actions; $script:Asked.Clear()
Invoke-DeletedChoice (@($ui.DeletedList.ItemsSource | ? { $_.Key -eq 'local_s3' })[0]) 'delete'; Wait-J; Wait-J
"3. Delete, Claude open: '$(Info)'"
Ok '   deleted from the other account' (-not (Test-Path "$cs\$C\$O\local_s3.json") -and (Test-Path "$cs\$C\$O\deleted_s3"))
Ok '   Claude was not closed, ended or started' ((Actions) -eq $before)
Ok '   and the question does not say it will be' ($script:Asked.Count -eq 1 -and $script:Asked[0] -notlike '*Claude will close*')
Ok '   only the changed account was backed up' ((@([IO.Directory]::GetDirectories((Backups)[-1])) | % { Split-Path $_ -Leaf }) -eq $C)

# 4. A chat the open account still has: Claude has to close, and the core insists
[IO.File]::WriteAllText("$cs\$B\$O\deleted_s2", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
Invoke-Refresh -Quiet; Wait-J
Ok '4. the open account has this chat' (Test-ChatInOpenAccount 'local_s2')
$accts = Read-ClaudeAccounts; $plan = Build-Plan $accts $accts @{ 'local_s2' = 'delete' }; $plan = @($plan | ? { $_.Key -eq 'local_s2' })
$err = ''; try { [void](Invoke-SyncPlan $plan) } catch { $err = "$_" }
Ok '   refused while Claude is open, chat still there' ($err -like '*is running*' -and (Test-Path "$cs\$A\$O\local_s2.json"))
$err = ''; try { [void](Invoke-SyncPlan (Build-Plan $accts $accts)) } catch { $err = "$_" }
Ok '   a sync is refused too' ($err -like '*is running*')
$env:FAKE_CLAUDE_RUNNING = ''; Stop-Worker

# 5. Removing an account with long paths
Remove-AccountData $C
Ok '5. account data with long paths removed' (-not [IO.Directory]::Exists("$cs\$C"))
$script:Win.Close()
