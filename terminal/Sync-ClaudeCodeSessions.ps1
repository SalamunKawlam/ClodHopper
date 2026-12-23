#requires -Version 5.1
<#
.SYNOPSIS
  Shows your Claude Code sessions in the Claude Desktop "Code" tab sidebar
  of other Claude accounts on this PC. (Text version; for the window with
  account switching, open ClodHopper.)

.DESCRIPTION
  Claude Desktop keeps two separate things for Code sessions:
    1. The conversations (transcripts) in %USERPROFILE%\.claude\projects.
       These belong to no account, so every account can already use them.
    2. Small sidebar "cards" (local_*.json), stored in one folder per account.
       This is why another account's Code tab looks empty.

  This script copies cards between the account folders. Two modes:
    1. Merge all accounts: every account ends up listing every session.
    2. Copy from one account to another: you pick the source, the
       destination, and (optionally) which sessions.
  You can also give accounts names (e.g. "Work") so they're easy to tell apart.

  A card also remembers how far its chat has got (its last message). When you
  keep chatting in one account, the other account's card goes stale and its
  Code tab stops short of your newer messages. So when an account already
  lists a session but its card is behind, the script refreshes it from the
  most up-to-date copy, keeping that account's own settings (connectors,
  starred, archived, remote-control links).

  Chats continued in two accounts: if you chat in account B before syncing,
  B's new messages branch off from where B's stale card stopped, beside the
  messages you sent in account A. Each account then shows only its own
  branch. The script joins them into one thread: the branch you used last
  is linked on after the end of the other one, so every message and reply
  from both accounts shows, in both accounts. Only that one link changes
  (one field on one line of the conversation file); no message is removed
  or rewritten, and the file is backed up first.

  What it will NOT do:
    - It never deletes or rewrites messages, transcripts or project folders.
    - It never deletes cards. It only adds copies and refreshes stale ones.
    - It does not touch regular claude.ai chats (those live on Anthropic's
      servers, per account, and can't be moved by any local script).

  Safety:
    - Stops if Claude Desktop is running.
    - Backs up the whole card index, and any conversation file it joins,
      before changing anything.
    - Shows you the plan and asks before changing anything.
    - Safe to run again; it skips sessions that are already up to date.
    - -Undo removes the cards the last run added, puts back the cards it
      refreshed, and splits joined chats back the way they were (messages
      you've sent since are kept).

.USAGE
  Double-click "Sync Claude Sessions.cmd", or in PowerShell:
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Sync-ClaudeCodeSessions.ps1
  Preview only:  add -DryRun      Undo last run: add -Undo

  Unofficial. Not made or supported by Anthropic. Claude Desktop updates may
  change these files; if the plan looks wrong, answer N and nothing changes.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Undo
)

$ErrorActionPreference = 'Stop'
# Started from PowerShell 7, this would use that one's modules, which Windows PowerShell can't load.
if ($env:PSModulePath -notlike "$PSHOME\Modules;*") { $env:PSModulePath = "$PSHOME\Modules;$env:PSModulePath" }
. (Join-Path (Split-Path $PSScriptRoot) 'windows\ClaudeAccountsCore.ps1')

function Say([string]$Message, [string]$Color = 'Gray') {
    Write-Host $Message -ForegroundColor $Color
}
$SayBlock = { param($m, $c) if (-not $c) { $c = 'Gray' }; Write-Host "  $m" -ForegroundColor $c }

function Stop-WithError([string]$Message) {
    Write-Host ""
    Write-Host $Message -ForegroundColor Red
    Write-Host ""
    exit 1
}

# Returns a 0-based index, or -1 if the answer is empty and AllowEmpty is set.
function Read-Number([string]$Prompt, [int]$Max, [switch]$AllowEmpty) {
    while ($true) {
        $answer = Read-Host $Prompt
        if ($null -eq $answer) { Stop-WithError "No input. Nothing was changed." }
        if ([string]::IsNullOrWhiteSpace($answer) -and $AllowEmpty) { return -1 }
        $n = 0
        if ([int]::TryParse($answer.Trim(), [ref]$n) -and $n -ge 1 -and $n -le $Max) {
            return ($n - 1)
        }
        Say "  Please type a number from 1 to $Max." 'Yellow'
    }
}

# Parses "1,3,5-7" into 0-based indexes. Returns $null if invalid.
function Read-Selection([string]$Text, [int]$Max) {
    $result = New-Object System.Collections.Generic.List[int]
    foreach ($part in ($Text -split '[,\s]+' | Where-Object { $_ })) {
        if ($part -match '^(\d+)-(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($a -lt 1 -or $b -gt $Max -or $a -gt $b) { return $null }
            for ($i = $a; $i -le $b; $i++) { if (-not $result.Contains($i - 1)) { $result.Add($i - 1) } }
        } elseif ($part -match '^\d+$') {
            $v = [int]$part
            if ($v -lt 1 -or $v -gt $Max) { return $null }
            if (-not $result.Contains($v - 1)) { $result.Add($v - 1) }
        } else {
            return $null
        }
    }
    if ($result.Count -eq 0) { return $null }
    return ,$result
}

# ---------------------------------------------------------------------------
# 1. Claude Desktop must be fully closed (it rewrites these files on exit).
# ---------------------------------------------------------------------------
if (Test-ClaudeDesktopRunning) {
    Stop-WithError "Claude Desktop is still running. Right-click its icon in the system tray, choose Quit, then run this again. Nothing was changed."
}

# ---------------------------------------------------------------------------
# 2. Find Claude Desktop's Code-tab index (installer build or Store build).
# ---------------------------------------------------------------------------
$found = Find-ClaudeDataRoots
if ($found.Count -eq 0) {
    Stop-WithError "Couldn't find Claude Desktop's Code-tab data. Sign in to Claude Desktop, open the Code tab once, quit Claude, then run this again."
}
$root = $found[0].Path
if ($found.Count -gt 1) {
    Say ""
    Say "Found more than one Claude Desktop data folder:" 'Yellow'
    for ($i = 0; $i -lt $found.Count; $i++) {
        Say ("  [{0}] {1}  (last used {2})" -f ($i + 1), $found[$i].Path, $found[$i].LastUsed)
    }
    $pick = Read-Number "Which one? (Enter = 1)" $found.Count -AllowEmpty
    if ($pick -ge 0) { $root = $found[$pick].Path }
}

Say ""
Say "Claude Desktop data: $root" 'Cyan'
Initialize-SyncCore $root

# ---------------------------------------------------------------------------
# Undo: reverse exactly what the last run did.
# ---------------------------------------------------------------------------
if ($Undo) {
    if (-not (Test-CanUndoSync)) { Stop-WithError "Nothing to undo: no previous run of this script was found." }
    $r = Invoke-SyncUndo $SayBlock
    Say ""
    Say ("Removed {0} card(s) the last run added, put back {1} refreshed card(s) and split {2} joined chat(s) back. No messages were deleted." -f $r.Removed, $r.Restored, $r.Unjoined) 'Green'
    if ($r.KeptInUse) { Say ("Left {0} change(s) in place: those chats were used after the sync, and undoing them would hide newer messages." -f $r.KeptInUse) 'Yellow' }
    if ($r.Failed + $r.Problems) { Say ("{0} change(s) couldn't be undone (see above); no messages are missing. Run this again to try once more." -f ($r.Failed + $r.Problems)) 'Yellow' }
    exit 0
}

# ---------------------------------------------------------------------------
# 3. Read every account folder and its cards.
# ---------------------------------------------------------------------------
$accounts = Read-ClaudeAccounts
if ($accounts.Count -lt 2) {
    Stop-WithError "Only one Claude account has used the Code tab on this PC. Sign in to Claude Desktop with your other account, open the Code tab once, quit Claude, then run this again. Nothing was changed."
}
$names = Read-AccountNames
$cli = Get-CliLogin

function Show-Accounts {
    Say ""
    Say "Accounts found on this PC:" 'Cyan'
    for ($i = 0; $i -lt $accounts.Count; $i++) {
        $a = $accounts[$i]
        $extra = ''
        if ($cli -and $cli.AccountId -eq $a.Name -and $cli.Email) {
            $extra = "  <- Claude Code terminal login: $($cli.Email)"
        }
        Say ("  [{0}] {1}: {2} session(s){3}" -f ($i + 1), (Get-AccountLabel $a.Name $names), $a.Chats, $extra)
    }
}

# ---------------------------------------------------------------------------
# 4. Menu.
# ---------------------------------------------------------------------------
$plan = $null
while ($null -eq $plan) {
    Show-Accounts
    Say ""
    Say "What do you want to do?" 'Cyan'
    Say "  [1] Merge all accounts (every account gets every session)"
    Say "  [2] Copy from one account to another (you pick source and destination)"
    Say "  [3] Name the accounts (e.g. Work, Personal)"
    Say "  [4] Quit"
    $choice = Read-Number "Choose 1-4" 4

    switch ($choice) {
        0 {
            $script:skippedMissing = 0
            Say "Checking chats..." 'DarkGray'
            $plan = Build-Plan $accounts $accounts
        }
        1 {
            Say ""
            $s = Read-Number ("Copy FROM which account? (1-{0})" -f $accounts.Count) $accounts.Count
            $d = Read-Number ("Copy TO which account? (1-{0})" -f $accounts.Count) $accounts.Count
            if ($s -eq $d) {
                Say "  Source and destination must be different." 'Yellow'
                continue
            }
            $source = $accounts[$s]
            $dest   = $accounts[$d]
            $script:skippedMissing = 0
            Say "Checking chats..." 'DarkGray'
            $all = Build-Plan @($source) @($dest)
            $candidates = @($all | Where-Object { $_.Actions.Count -gt 0 -or $_.Joins.Count -gt 0 })
            $leftAlone  = @($all | Where-Object { $_.Actions.Count -eq 0 -and $_.Joins.Count -eq 0 })

            if ($candidates.Count -eq 0) {
                Say ""
                Say ("{0} is up to date with every session from {1}." -f (Get-AccountLabel $dest.Name $names), (Get-AccountLabel $source.Name $names)) 'Green'
                if ($leftAlone.Count -eq 0) { continue }
                $plan = $all
                continue
            }

            Say ""
            Say ("Sessions in {0} that {1} is missing or is behind on:" -f (Get-AccountLabel $source.Name $names), (Get-AccountLabel $dest.Name $names)) 'Cyan'
            for ($i = 0; $i -lt $candidates.Count; $i++) {
                Say ("  [{0}] {1}  ({2})" -f ($i + 1), $candidates[$i].Title, $candidates[$i].Tag)
            }
            $sel = $null
            while ($null -eq $sel) {
                $ans = Read-Host "Press Enter for all, or type numbers (e.g. 1,3,5-7)"
                if ($null -eq $ans) { Stop-WithError "No input. Nothing was changed." }
                if ([string]::IsNullOrWhiteSpace($ans)) {
                    $sel = 0..($candidates.Count - 1)
                } else {
                    $sel = Read-Selection $ans $candidates.Count
                    if ($null -eq $sel) { Say "  Please use numbers from the list, like 1,3,5-7." 'Yellow' }
                }
            }
            $plan = New-Object System.Collections.Generic.List[object]
            foreach ($i in $sel) { $plan.Add($candidates[$i]) }
            foreach ($e in $leftAlone) { $plan.Add($e) }
        }
        2 {
            Say ""
            Say "Type a name for each account, or press Enter to keep it as it is." 'Cyan'
            foreach ($a in $accounts) {
                $ans = Read-Host ("  {0} ({1} sessions)" -f (Get-AccountLabel $a.Name $names), $a.Chats)
                if ($null -eq $ans) { break }
                if (-not [string]::IsNullOrWhiteSpace($ans)) { $names[$a.Name] = $ans.Trim() }
            }
            Save-AccountNames $names
            Say "Names saved." 'Green'
        }
        3 {
            Say "Nothing was changed." 'Yellow'
            exit 0
        }
    }
}

# ---------------------------------------------------------------------------
# 5. Show the plan and confirm.
# ---------------------------------------------------------------------------
if ($script:skippedMissing -gt 0) {
    Say ""
    Say ("Skipping {0} card(s) whose conversation file no longer exists." -f $script:skippedMissing) 'DarkGray'
}
if ($script:skippedDeleted -gt 0) {
    Say ""
    Say ("Not putting {0} chat(s) back in the account that deleted them (the other accounts still get them). Open ClodHopper to bring them back or delete them everywhere." -f $script:skippedDeleted) 'Yellow'
}

$problemEntries = @($plan | Where-Object { $_.Problem })
if ($problemEntries.Count -gt 0) {
    Say ""
    Say ("Left alone {0} chat(s) that were continued in more than one account but can't be joined safely." -f $problemEntries.Count) 'Yellow'
    Say "Each account keeps showing its own messages for these; nothing is lost:" 'Yellow'
    foreach ($e in $problemEntries) { Say ("    - {0} ({1})" -f $e.Title, $e.Problem) 'Yellow' }
}

$joinEntries = @($plan | Where-Object { $_.Joins.Count -gt 0 })
$allActions  = @($plan | ForEach-Object { $_.Actions } | Where-Object { $_ })
$addCount  = @($allActions | Where-Object { $_.Kind -eq 'Add' }).Count
$updCount  = @($allActions | Where-Object { $_.Kind -eq 'Update' }).Count

if ($joinEntries.Count -eq 0 -and $allActions.Count -eq 0) {
    Say ""
    Say "Nothing to do: every account already lists these sessions, up to date." 'Green'
    exit 0
}

Say ""
Say "Plan:" 'Cyan'
if ($joinEntries.Count -gt 0) {
    Say ("  Join {0} chat(s) that were continued separately in different accounts." -f $joinEntries.Count)
    Say "  Every message and reply from both is kept, in one thread (the one you used last comes last):"
    foreach ($e in $joinEntries) { Say "    - $($e.Title)" }
}
foreach ($a in $accounts) {
    foreach ($kind in 'Add', 'Update') {
        $items = @($plan | Where-Object { @($_.Actions | Where-Object { $_.Account -eq $a.Name -and $_.Kind -eq $kind }).Count })
        if ($items.Count -eq 0) { continue }
        if ($kind -eq 'Add') {
            Say ("  Add {0} session(s) to {1}:" -f $items.Count, (Get-AccountLabel $a.Name $names))
        } else {
            Say ("  Bring {0} session(s) in {1} up to date (newer messages):" -f $items.Count, (Get-AccountLabel $a.Name $names))
        }
        foreach ($it in ($items | Select-Object -First 20)) { Say "    - $($it.Title)" }
        if ($items.Count -gt 20) { Say ("    ...and {0} more" -f ($items.Count - 20)) }
    }
}

if ($DryRun) {
    Say ""
    Say "Dry run: nothing was changed." 'Yellow'
    exit 0
}

if ($joinEntries.Count -gt 0 -and (Get-ClaudeProcesses).Cli.Count -gt 0) {
    Say ""
    Say "Claude Code seems to be open in a terminal. Close it first if it's working in one of the chats above." 'Yellow'
}

Say ""
$confirm = Read-Host ("Join {0} chat(s), add {1} card(s) and refresh {2}? No messages are deleted. (Y/N)" -f $joinEntries.Count, $addCount, $updCount)
if ($confirm -notmatch '^\s*[Yy]') {
    Say "Cancelled. Nothing was changed." 'Yellow'
    exit 0
}

# ---------------------------------------------------------------------------
# 6. Back up, then join, add and refresh.
# ---------------------------------------------------------------------------
Say ""
$r = Invoke-SyncPlan $plan $SayBlock

Say ""
Say ("Done. Joined {0} chat(s), added {1} card(s) and refreshed {2}." -f $r.Joined, $r.Added, $r.Updated) 'Green'
if ($r.Failed -gt 0) { Say ("{0} change(s) couldn't be made and were left as they were; no messages were lost." -f $r.Failed) 'Yellow' }
Say "Open Claude Desktop and go to the Code tab."
Say "To undo: double-click Undo Claude Sync.cmd."
