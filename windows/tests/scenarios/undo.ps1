# Syncs and undos that are cut short at every step (as when the PC turns off), and
# undo when files have gone, moved or changed since.
$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$app = "$env:APPDATA\Claude"; $cs = "$app\claude-code-sessions"; $projects = "$env:USERPROFILE\.claude\projects"
$O = (Get-ChildItem "$cs\$A" -Directory)[0].Name
function Ok($cond, $what) { "   {0,-78} {1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }

# 'Only in A' was deleted in B: the plan below brings it back.
[IO.File]::WriteAllText("$cs\$B\$O\deleted_s2", [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
$start = [IO.Path]::GetFullPath("$env:USERPROFILE\..\start")
Copy-Folder $app "$start\app"; Copy-Folder $projects "$start\projects"
function Reset {
    foreach ($d in $app, $projects, "$env:LOCALAPPDATA\Claude-Data") { if (Test-Path $d) { Remove-Folder $d } }
    Copy-Folder "$start\app" $app; Copy-Folder "$start\projects" $projects
    $script:TranscriptCache = @{}
    Initialize-SyncCore $cs
}
# Everything a sync may change, as one text.
function Snap([string]$Sessions = $cs) {
    $out = foreach ($r in $Sessions, $projects) { foreach ($f in Get-ChildItem $r -Recurse -File -Force | Sort-Object FullName) { $f.FullName.Substring($r.Length) + ' ' + (Get-FileHash $f.FullName).Hash } }
    $out -join "`n"
}
# Joins a chat, updates cards, adds some, brings one chat back and deletes one.
function Plan { Update-TranscriptIndex; $x = Read-ClaudeAccounts; Build-Plan $x $x @{ local_s2 = 'restore'; local_s3 = 'delete' } }
function Record { if (Test-Path $script:ManifestPath) { [IO.File]::ReadAllText($script:ManifestPath) } else { '' } }

# From step $DieAt on nothing reaches the disk any more: what's there then is what a PC
# that turned off at that moment has.
$real = @{}
$script:DieAt = 0; $script:Step = 0
function Step { $script:Step++; if ($script:DieAt -and $script:Step -ge $script:DieAt) { throw 'the PC is off' } }
foreach ($f in 'Add-UndoLine', 'Write-WholeFile', 'Remove-File', 'Set-TranscriptLink', 'Close-UndoRecord') { $real[$f] = (Get-Item "function:$f").ScriptBlock }
function Add-UndoLine { Step; & $real['Add-UndoLine'] @args }
function Write-WholeFile { Step; & $real['Write-WholeFile'] @args }
function Remove-File { Step; & $real['Remove-File'] @args }
function Set-TranscriptLink { Step; & $real['Set-TranscriptLink'] @args }
function Close-UndoRecord($r) { if ($script:DieAt -and $script:Step -ge $script:DieAt) { if ($r.Stream) { $r.Stream.Dispose() } } else { & $real['Close-UndoRecord'] $r } }

Reset
$before = Snap
$r = Invoke-SyncPlan (Plan)
$steps = $script:Step
"1. A whole sync: $steps steps, joined $($r.Joined), updated $($r.Updated), added $($r.Added), brought back $($r.ChatsBack), deleted $($r.ChatsDeleted), failed $($r.Failed)"
Ok ($r.Joined -eq 1 -and $r.Updated -ge 1 -and $r.Added -ge 3 -and $r.ChatsBack -eq 1 -and $r.ChatsDeleted -eq 1 -and $r.Failed -eq 0) 'every kind of change was made'
$after = Snap
$script:Step = 0
$u = Invoke-SyncUndo
$undoSteps = $script:Step
Ok ((Snap) -eq $before -and $u.Failed + $u.Problems + $u.KeptInUse -eq 0) 'undo puts back every byte'
Ok (-not (Test-CanUndoSync)) 'and then there is nothing left to undo'

$bad = @()
foreach ($n in 1..$steps) {
    Reset; $plan = Plan
    $script:Step = 0; $script:DieAt = $n
    try { [void](Invoke-SyncPlan $plan) } catch { }
    $script:DieAt = 0
    if (Test-CanUndoSync) { $u = Invoke-SyncUndo; if ($u.Failed + $u.Problems + $u.KeptInUse) { $bad += "$n (undo had trouble)" } }
    if ((Snap) -ne $before) { $bad += $n }
}
"2. Syncs cut short at each of $steps steps, then undone. Wrong: $($bad -join ', ')"
Ok ($bad.Count -eq 0) 'always everything back as it was'

$bad = @()
foreach ($n in 1..$undoSteps) {
    Reset; [void](Invoke-SyncPlan (Plan))
    $script:Step = 0; $script:DieAt = $n
    try { [void](Invoke-SyncUndo) } catch { }
    $script:DieAt = 0
    if (Test-CanUndoSync) { $u = Invoke-SyncUndo; if ($u.Failed + $u.Problems + $u.KeptInUse) { $bad += "$n (trouble)" } }
    if ((Snap) -ne $before) { $bad += $n }
}
"3. Undos cut short at each of $undoSteps steps, then done again. Wrong: $($bad -join ', ')"
Ok ($bad.Count -eq 0) 'the second undo finishes the first'

# 4. The record of the sync before
Reset; [void](Invoke-SyncPlan (Plan)); $first = Record
$talk = (Get-ChildItem $projects -Directory)[0].FullName + '\44444444-0000-0000-0000-000000000004.jsonl'; [IO.File]::WriteAllText($talk, '')
[IO.File]::WriteAllText("$cs\$A\$O\local_s4.json", '{"sessionId":"local_s4","cliSessionId":"44444444-0000-0000-0000-000000000004","title":"Later","lastActivityAt":1700000900000}')
function Write-WholeFile { throw 'the disk is full' }
Update-TranscriptIndex; $x = Read-ClaudeAccounts
$r = Invoke-SyncPlan (Build-Plan $x $x)
function Write-WholeFile { Step; & $real['Write-WholeFile'] @args }
"4. A sync in which nothing worked: failed $($r.Failed)"
Ok ($r.Failed -gt 0 -and $first -and (Record) -eq $first -and -not (Test-Path "$script:ManifestPath.prev")) 'the sync before can still be undone'
Remove-Item "$cs\$A\$O\local_s4.json", $talk
[void](Invoke-SyncUndo)
Ok ((Snap) -eq $before) 'and undoing it works'

# 5. Backups
Reset; 1..10 | % { [void][IO.Directory]::CreateDirectory(("$app\claude-code-sessions_backup_20990101_0000{0:00}" -f $_)) }
$r = Invoke-SyncPlan (Plan)
Ok (Test-Path $r.Backup) '5. a new backup stays, even beside ten with later dates'
[void](Invoke-SyncUndo); Ok ((Snap) -eq $before) '   and undo works'
Reset; $r = Invoke-SyncPlan (Plan)
$one = "$($r.Backup)\$A\$O\local_s1.json"; Move-Item $one "$start\one"
$u = Invoke-SyncUndo
Ok ($u.Failed -gt 0 -and $u.Unjoined -eq 0 -and (Test-CanUndoSync)) '   part of the backup gone: says so, the joined chat stays whole'
Move-Item "$start\one" $one; $u = Invoke-SyncUndo
Ok ((Snap) -eq $before -and $u.Failed -eq 0 -and -not (Test-CanUndoSync)) '   there again: undo finishes the rest'

# 6. Things that changed since the sync
Reset; [void](Invoke-SyncPlan (Plan))
Remove-Item (Get-ChildItem $projects -Recurse -Filter '11111111-*.jsonl').FullName
$u = Invoke-SyncUndo
Ok ($u.Problems + $u.Failed -eq 0 -and -not (Test-CanUndoSync)) '6. conversation file deleted since: undo still finishes'
Reset; [void](Invoke-SyncPlan (Plan))
Remove-Item "$cs\$B\$O\local_s1.json"
$u = Invoke-SyncUndo
Ok ($u.Problems + $u.Failed -eq 0 -and -not (Test-Path "$cs\$B\$O\local_s1.json")) '   a chat deleted since does not come back'
Reset; [void](Invoke-SyncPlan (Plan))
[IO.File]::AppendAllText($script:ManifestPath, "UPDATED`t$cs\$A\$O\loc")
$u = Invoke-SyncUndo
Ok ((Snap) -eq $before -and $u.Failed -eq 0) '   a last line that was cut off is skipped'
Reset; [void](Invoke-SyncPlan (Plan))
$new = "$env:LOCALAPPDATA\Claude-Data\Claude_pzs8sxrjxfjjc"
[void][IO.Directory]::CreateDirectory("$env:LOCALAPPDATA\Claude-Data"); [IO.Directory]::Move($app, $new)
Initialize-SyncCore "$new\claude-code-sessions"
$u = Invoke-SyncUndo
Ok ($u.Restored -gt 0 -and $u.Failed + $u.Problems -eq 0 -and (Snap "$new\claude-code-sessions") -eq $before) '   Claude moved its data folder since: undo works there'

# 7. Cards that can't be read or written
Reset
[IO.File]::WriteAllText("$cs\$C\$O\local_s2.json", '')
Update-TranscriptIndex; $x = Read-ClaudeAccounts; $r = Invoke-SyncPlan (Build-Plan $x $x)
Ok ($r.Failed -eq 0 -and (Get-FileHash "$cs\$C\$O\local_s2.json").Hash -eq (Get-FileHash "$cs\$A\$O\local_s2.json").Hash) '7. an empty card is replaced by a good one'
[void](Invoke-SyncUndo); Ok ((Get-Item "$cs\$C\$O\local_s2.json").Length -eq 0) '   undo puts that back as well'
Reset
$odd = [IO.File]::ReadAllText("$cs\$A\$O\local_s1.json").Replace('{"sessionId"', '{"x":{"k":1,"K":2},"sessionId"')
[IO.File]::WriteAllText("$cs\$A\$O\local_s1.json", $odd)      # names that differ only in case: PowerShell can't read these
$org = Get-Item "$cs\$B\$O"; $org.LastWriteTimeUtc = '2020-01-02'
Update-TranscriptIndex; $x = Read-ClaudeAccounts; $r = Invoke-SyncPlan (Build-Plan $x $x)
Ok ($r.Failed -eq 1 -and (Test-Path "$cs\$C\$O\local_s2.json") -and (Test-Path "$cs\$A\$O\local_s3.json")) '   one card that can''t be synced does not stop the others'
Ok ((Get-Item "$cs\$B\$O").LastWriteTimeUtc -eq [DateTime]'2020-01-02') '   a synced folder keeps its date'
Ok (-not @(Get-ChildItem $cs -Recurse -Force -Filter '~clodhopper*').Count) '   no half files left behind'
$script:Win.Close()
