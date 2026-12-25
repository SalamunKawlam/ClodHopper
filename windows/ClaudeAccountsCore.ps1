#requires -Version 5.1
<#
  Shared logic for "ClodHopper" (the window) and Sync-ClaudeCodeSessions.ps1
  (the double-click script). Dot-source this file, then call Initialize-SyncCore.

  Two jobs:
    1. Sync Code-tab chats between accounts. Each account has its own sidebar
       "cards" (local_*.json); the conversations themselves are shared files in
       %USERPROFILE%\.claude\projects. Missing cards are copied, stale ones are
       refreshed, and chats continued separately in two accounts are joined
       into one thread (one link changed on one line; no message is removed).
    2. Switch the account Claude Desktop is signed in to, without signing out.
       Signing out revokes the sign-in on Anthropic's side, so instead, while
       Claude is closed, the current account's sign-in files are set aside and
       the other account's are put back. They stay encrypted with your Windows
       login (they only work for this Windows user on this PC).

  Unofficial. Not made or supported by Anthropic.
#>

# For the C# below (see Claude-Accounts.ps1).
if ($env:TEMP -match '[^\x00-\x7F]') { try { $env:TEMP = $env:TMP = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($env:TEMP).ShortPath } catch { } }

Add-Type -AssemblyName System.Web.Extensions
$script:JsonReader = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$script:JsonReader.MaxJsonLength  = [int]::MaxValue
$script:JsonReader.RecursionLimit = 1000

$script:Utf8NoBom  = New-Object System.Text.UTF8Encoding $false
# Throws on bytes that aren't valid UTF-8, so a rewrite can't silently alter them.
$script:Utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)

# Claude Code is also called claude.exe. Its file says so (see Test-ClaudeCode);
# these are the places it's kept, for when the file can't be read.
$script:CliPathPattern = '\\\.local\\|\\npm\\|node_modules|\\nodejs\\|\\\.claude\\|\\claude-code\\|\\extensions\\anthropic\.claude-code|\\WinGet\\Packages\\Anthropic\.ClaudeCode'
$script:ProgramKinds = @{}

# Card fields that belong to one account and must survive a refresh.
$script:AccountOwnFields = @(
    'lastFocusedAt', 'isStarred', 'isArchived',
    'remoteMcpServersConfig', 'enabledMcpTools', 'connectorKeyHolders',
    'bridgeSessionIds', 'pinCopyId', 'remoteControlAutoEligible', 'remoteControlUserEnabled',
    'toolSurfaceSnapshot', 'promptAppendSnapshot', 'cliMcpAppServerNames',
    'terminalClaudeTabOrdinal', 'workedElsewhereAt'
)

# What makes up Claude Desktop's sign-in (relative to its data folder).
$script:LoginDirs       = @('Local Storage', 'Session Storage', 'IndexedDB')
$script:LoginFiles      = @('Network\Cookies', 'Network\Cookies-journal')
$script:LoginConfigKeys = @('oauth:tokenCache', 'oauth:tokenCacheV2', 'lastKnownAccountUuid', 'lastActiveOrgUuid')

# ===========================================================================
# Files with long paths. Claude keeps some files under names so long that their
# full path, above all inside a backup, goes past the 260 characters Windows
# normally allows; Copy-Item and Remove-Item then fail. The \\?\ form has no limit.
# ===========================================================================

function Get-LongPath([string]$Path) {
    if ($Path.StartsWith('\\?\')) { return $Path }
    if ($Path.StartsWith('\\')) { return '\\?\UNC\' + $Path.Substring(2) }
    return '\\?\' + $Path
}

function Test-File([string]$Path) { return [System.IO.File]::Exists((Get-LongPath $Path)) }

function Copy-File([string]$From, [string]$To) { [System.IO.File]::Copy((Get-LongPath $From), (Get-LongPath $To), $true) }

# Deletes a file, also a read-only one. Fine if there is none.
function Remove-File([string]$Path) {
    $p = Get-LongPath $Path
    if (-not [System.IO.File]::Exists($p)) { return }
    [System.IO.File]::SetAttributes($p, [IO.FileAttributes]::Normal)
    [System.IO.File]::Delete($p)
}

# Writes a file in one go: whatever happens half way (the PC turns off, the disk is
# full), there's either the old file or the whole new one. $Written: the date it
# gets. Its folder keeps its own date, because Read-ClaudeAccounts tells by that
# which workspace was used last.
function Write-WholeFile([string]$Path, [byte[]]$Bytes, $Written) {
    $to = Get-LongPath $Path
    $dir = Get-LongPath (Split-Path -Parent $Path)
    $dated = [System.IO.Directory]::GetLastWriteTimeUtc($dir)
    $tmp = "$dir\~clodhopper-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
    try {
        $fs = New-Object System.IO.FileStream ($tmp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try { $fs.Write($Bytes, 0, $Bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
        if ($Written) { [System.IO.File]::SetLastWriteTimeUtc($tmp, $Written) }
        for ($i = 1; ; $i++) {
            try {
                if ([System.IO.File]::Exists($to)) { [System.IO.File]::Replace($tmp, $to, [NullString]::Value) } else { [System.IO.File]::Move($tmp, $to) }
                break
            } catch {
                if ($i -ge 10) { throw }          # something else may be reading it just now
                Start-Sleep -Milliseconds 100
            }
        }
    } finally {
        try { [System.IO.File]::Delete($tmp) } catch { }
        try { [System.IO.Directory]::SetLastWriteTimeUtc($dir, $dated) } catch { }
    }
}

# Has Windows write a file's contents to the disk now, not in a while: they must be
# there before the only other copy is changed or deleted.
function Save-FileToDisk([string]$Path) {
    try {
        $fs = New-Object System.IO.FileStream ((Get-LongPath $Path), [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::ReadWrite)
        try { $fs.Flush($true) } finally { $fs.Dispose() }
    } catch { }
}

# Puts a file from a backup back, with its date.
function Restore-File([string]$From, [string]$To) {
    Write-WholeFile $To ([System.IO.File]::ReadAllBytes((Get-LongPath $From))) ([System.IO.File]::GetLastWriteTimeUtc((Get-LongPath $From)))
}

# Copies a folder with everything in it. Links to other places aren't followed.
function Copy-Folder([string]$From, [string]$To) {
    $dir = New-Object System.IO.DirectoryInfo (Get-LongPath $From)
    $dest = Get-LongPath $To
    [void][System.IO.Directory]::CreateDirectory($dest)
    foreach ($f in $dir.GetFiles()) { [System.IO.File]::Copy("$($dir.FullName)\$($f.Name)", "$dest\$($f.Name)", $true) }
    foreach ($d in $dir.GetDirectories()) {
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        Copy-Folder "$($dir.FullName)\$($d.Name)" "$dest\$($d.Name)"
    }
}

function Remove-Folder([string]$Path) {
    $dir = New-Object System.IO.DirectoryInfo (Get-LongPath $Path)
    foreach ($f in $dir.GetFiles()) {
        $p = "$($dir.FullName)\$($f.Name)"
        [System.IO.File]::SetAttributes($p, [IO.FileAttributes]::Normal)   # a read-only file can't be deleted
        [System.IO.File]::Delete($p)
    }
    foreach ($d in $dir.GetDirectories()) {
        $p = "$($dir.FullName)\$($d.Name)"
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { [System.IO.Directory]::Delete($p) } else { Remove-Folder $p }
    }
    [System.IO.Directory]::Delete($dir.FullName)
}

# ===========================================================================
# Claude Desktop: where it is, whether it's running, starting and quitting it
# ===========================================================================

# $true if this claude.exe is Claude Code (in a terminal, an editor, a script...)
# and not Claude Desktop. The product name inside the file decides; its folder
# only when there is none, because a folder can be called anything.
function Test-ClaudeCode([string]$Path) {
    if ($script:ProgramKinds.ContainsKey($Path)) { return $script:ProgramKinds[$Path] }
    $name = ''
    try { $name = ([string][System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path).ProductName).Trim() } catch { }
    if ($name -ne 'Claude Code' -and $name -ne 'Claude') { return ($Path -match $script:CliPathPattern) }
    $script:ProgramKinds[$Path] = ($name -eq 'Claude Code')
    return $script:ProgramKinds[$Path]
}

# The file a running program was started from: '' if it has ended, $null if Windows won't say.
function Get-ProgramPath([int]$Id) {
    if ('ClaudeAccounts.Programs' -as [type]) { return [ClaudeAccounts.Programs]::PathOf($Id) }
    try { return (Get-Process -Id $Id -ErrorAction Stop).Path } catch { return '' }
}

function Get-ClaudeProcesses {
    $desktop = New-Object System.Collections.Generic.List[object]
    $cli = New-Object System.Collections.Generic.List[object]
    $session = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    foreach ($p in @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue)) {
        $path = Get-ProgramPath $p.Id
        if ($path -eq '') { continue }       # it has just ended
        if ($p.SessionId -ne $session) {
            # Another person signed in to this PC has their own Claude: leave it alone.
            if ($null -eq $path) { continue }
            try { if ((Get-WmiObject Win32_Process -Filter "ProcessId=$($p.Id)").GetOwnerSid().Sid -ne [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { continue } } catch { }
        }
        # If Windows won't say which program it is, it counts as Claude Desktop:
        # nothing is changed while that could be open.
        if ($null -ne $path -and (Test-ClaudeCode $path)) { $cli.Add($p) } else { $desktop.Add($p) }
    }
    return [pscustomobject]@{ Desktop = $desktop.ToArray(); Cli = $cli.ToArray() }
}

function Test-ClaudeDesktopRunning {
    # One of its processes was seen before and still runs: no need to list them all.
    # (The path is compared too, because Windows gives old process numbers out again.)
    if ($script:SeenClaude -and (Get-ProgramPath $script:SeenClaude.Id) -eq $script:SeenClaude.Path) { return $true }
    $script:SeenClaude = $null
    $first = (Get-ClaudeProcesses).Desktop | Select-Object -First 1
    if (-not $first) { return $false }
    $path = Get-ProgramPath $first.Id
    if ($path) { $script:SeenClaude = [pscustomobject]@{ Id = $first.Id; Path = $path } }
    return $true
}

# Asks Claude Desktop's windows to close. It may stay running in the tray.
function Request-ClaudeClose {
    foreach ($p in (Get-ClaudeProcesses).Desktop) {
        try { if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() } } catch { }
    }
}

function Stop-ClaudeDesktop {
    foreach ($p in (Get-ClaudeProcesses).Desktop) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { }
    }
}

function Start-ClaudeDesktop {
    # Two packages exist (from claude.ai and from the Store). With both, the one whose data this is.
    $pkg = @('Claude', 'AnthropicPBC.Claude' | ForEach-Object { Get-AppxPackage -Name $_ -ErrorAction SilentlyContinue }) |
           Sort-Object { "$script:AppDir\" -notlike "*\$($_.PackageFamilyName)\*" } | Select-Object -First 1
    if ($pkg) {
        $app = 'Claude'
        try { $app = @((Get-AppxPackageManifest $pkg).Package.Applications.Application)[0].Id } catch { }
        Start-Process ("shell:AppsFolder\{0}!{1}" -f $pkg.PackageFamilyName, $app)
        return
    }
    foreach ($exe in @(
        (Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Claude\Claude.exe'))) {
        if (Test-Path -LiteralPath $exe) { Start-Process -FilePath $exe; return }
    }
    throw "Couldn't find Claude Desktop to start it. Open it from the Start menu."
}

# A folder's name in full: Windows may give it as C:\Users\SOMEON~1, but lists its files
# under C:\Users\someone.long, and the two are compared.
function Get-FullName([string]$Path) {
    try { return (Get-Item -LiteralPath $Path -Force -ErrorAction Stop).FullName.TrimEnd('\') } catch { return $Path }
}

# This user's app data folders (Roaming and Local).
function Get-AppDataBases {
    $bases = New-Object System.Collections.Generic.List[string]
    foreach ($b in @($env:APPDATA, $env:LOCALAPPDATA)) {
        if (-not $b -or -not (Test-Path -LiteralPath $b)) { continue }
        $full = Get-FullName $b
        if (-not ($bases | Where-Object { $_ -eq $full })) { $bases.Add($full) }
    }
    return ,$bases
}

# $true if Claude has moved its data out of $Dir, into the folder of its package in
# $NewHome. It leaves a file ".user-data-left.<package>" behind, and adds a
# ".user-data-back.<package>" if it went back.
function Test-ClaudeMovedOut([string]$Dir, [string]$NewHome) {
    foreach ($m in @(Get-ChildItem -LiteralPath $Dir -File -Force -Filter '.user-data-left.*' -ErrorAction SilentlyContinue)) {
        $pkg = $m.Name.Substring('.user-data-left.'.Length)
        if ((Test-Path -LiteralPath (Join-Path $NewHome $pkg)) -and -not (Test-Path -LiteralPath (Join-Path $Dir ".user-data-back.$pkg"))) { return $true }
    }
    return $false
}

# The places Claude Desktop keeps its data in, the one it uses now first:
# %LOCALAPPDATA%\Claude-Data\<package> in newer versions, before that
# %APPDATA%\Claude or the same inside its package's folder. An older one can be
# left behind with files still in it, so the settings written last decide.
function Get-ClaudeDataDirs {
    $newHome = Join-Path $env:LOCALAPPDATA 'Claude-Data'
    $dirs = New-Object System.Collections.Generic.List[string]
    foreach ($base in (Get-AppDataBases)) {
        $dirs.Add((Join-Path $base 'Claude'))
        $packages = Join-Path $base 'Packages'
        if (Test-Path -LiteralPath $packages) {
            foreach ($pkg in @(Get-ChildItem -LiteralPath $packages -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'claude|anthropic' })) {
                $dirs.Add((Join-Path $pkg.FullName 'LocalCache\Roaming\Claude'))
            }
        }
    }
    if (Test-Path -LiteralPath $newHome) {
        $dirs.Add($newHome)
        # Not "~copying.<package>" and the like: those are half made.
        foreach ($d in @(Get-ChildItem -LiteralPath $newHome -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^[a-z0-9.-]+_[a-z0-9]+$' })) { $dirs.Add($d.FullName) }
    }
    $found = New-Object System.Collections.Generic.List[object]
    foreach ($d in $dirs) {
        $cfg = Join-Path $d 'config.json'
        $hasConfig = Test-Path -LiteralPath $cfg
        if (-not $hasConfig -and -not (Test-Path -LiteralPath (Join-Path $d 'claude-code-sessions')) -and -not (Test-Path -LiteralPath (Join-Path $d 'Local State'))) { continue }
        $used = $(if ($hasConfig) { (Get-Item -LiteralPath $cfg -Force).LastWriteTimeUtc } else { (Get-Item -LiteralPath $d -Force).LastWriteTimeUtc })
        $found.Add([pscustomobject]@{ Path = $d; Moved = (Test-ClaudeMovedOut $d $newHome); NoConfig = -not $hasConfig; Used = $used })
    }
    return ,@($found | Sort-Object Moved, NoConfig, @{ Expression = 'Used'; Descending = $true } | ForEach-Object { $_.Path })
}

# Folders named claude-code-sessions inside $Dir, up to $Depth levels down.
function Find-SessionDirs([string]$Dir, [int]$Depth, $Into) {
    if ($Depth -lt 0) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $Dir -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($d.Name -eq 'claude-code-sessions') { $Into.Add($d.FullName); continue }
        if ($d.Name -like 'claude-code-sessions_*') { continue }      # this tool's backups
        if ($d.Name -eq 'from-old-data-folder' -or $d.Name.StartsWith('~')) { continue }   # Claude's leftovers from moving its data
        Find-SessionDirs $d.FullName ($Depth - 1) $Into
    }
}

# Every folder that looks like Claude Desktop's Code-tab data: in any Claude- or
# Anthropic-named folder (or Store package) in app data. The one Claude uses now
# comes first, then the most recent.
function Find-ClaudeDataRoots {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($base in (Get-AppDataBases)) {
        foreach ($top in @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($top.Name -match 'claude|anthropic') {
                Find-SessionDirs $top.FullName 2 $candidates
            } elseif ($top.Name -eq 'Packages') {
                # Microsoft Store apps keep their data in their package folder.
                foreach ($pkg in @(Get-ChildItem -LiteralPath $top.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'claude|anthropic' })) {
                    Find-SessionDirs $pkg.FullName 5 $candidates
                }
            }
        }
    }
    $found = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($c in $candidates) {
        if (-not (Test-Path -LiteralPath $c)) { continue }
        $key = $c.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = 1
        $newest = Get-ChildItem -LiteralPath $c -Recurse -File -ErrorAction SilentlyContinue |
                  Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $lastUsed = (Get-Item -LiteralPath $c).LastWriteTime
        if ($newest) { $lastUsed = $newest.LastWriteTime }
        $found.Add([pscustomobject]@{ Path = $c; LastUsed = $lastUsed })
    }
    $rank = @{}
    foreach ($d in (Get-ClaudeDataDirs)) { $rank[(Join-Path $d 'claude-code-sessions').ToLowerInvariant()] = $rank.Count }
    return ,@($found | Sort-Object { $r = $rank[$_.Path.ToLowerInvariant()]; if ($null -eq $r) { 999 } else { $r } }, @{ Expression = 'LastUsed'; Descending = $true })
}

# The Code-tab data folder to use. On a PC where Claude Desktop hasn't had a
# Code-tab chat yet that folder doesn't exist; then it's where Claude will
# create it, inside Claude's own data folder (accounts can still be added and
# switched). $null only if Claude Desktop has never run on this PC.
function Get-ClaudeDataRoot {
    $dirs = Get-ClaudeDataDirs
    if ($dirs.Count -gt 0) { return (Join-Path $dirs[0] 'claude-code-sessions') }
    $found = Find-ClaudeDataRoots       # somewhere unexpected?
    if ($found.Count -gt 0) { return $found[0].Path }
    return $null
}

# Points the core at one Code-tab data folder and indexes the conversation files.
function Initialize-SyncCore([string]$Root) {
    $script:AppDir       = Get-FullName (Split-Path -Parent $Root)          # holds config.json
    $script:SyncRoot     = Join-Path $script:AppDir (Split-Path -Leaf $Root)
    $script:ManifestPath = Join-Path $script:AppDir 'claude-code-sessions_last-sync.txt'
    $script:NamesPath    = Join-Path $script:AppDir 'claude-code-sessions_account-names.json'
    $script:ProjectsDir  = Join-Path (Get-FullName $env:USERPROFILE) '.claude\projects'
    $script:LoginStore   = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\logins'
    $script:RemovedPath  = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\removed-accounts.json'
    $script:DismissedPath = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\dismissed-chats.json'
    $script:SettingsPath = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\settings.json'
    $script:LooksPath    = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\looks.json'
    $script:ThreadCacheDir = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\thread-cache'
    $script:skippedMissing = 0
    $script:transcriptPaths = $null      # listed when first needed: with many chats it takes a while
    Repair-SavedLogins
}

function Update-TranscriptIndex {
    $script:transcriptPaths = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $script:ProjectsDir) {
        foreach ($t in @(Get-ChildItem -LiteralPath $script:ProjectsDir -Recurse -File -Filter '*.jsonl' -ErrorAction SilentlyContinue |
                         Sort-Object LastWriteTime)) {
            $script:transcriptPaths[$t.BaseName] = $t.FullName   # newest copy wins
        }
    }
    $script:checkTranscripts = $script:transcriptPaths.Count -gt 0
    if (-not $script:TranscriptCache) { $script:TranscriptCache = @{} }
}

# ===========================================================================
# Accounts and their names
# ===========================================================================

function Read-CardJson([string]$Path) {
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# How far a card's chat has got: its latest activity time (ms since 1970).
function Get-CardProgress($Json) {
    $best = [double]0
    foreach ($name in 'lastTurnEdgeAt', 'lastActivityAt', 'latestUserFrameAt') {
        $v = $Json.$name
        if ($null -eq $v) { continue }
        try { $d = [double]$v } catch { continue }
        if ($d -gt $best) { $best = $d }
    }
    return $best
}

function Get-CardInfo([System.IO.FileInfo]$File) {
    # Read with the fast parser (only a few fields are needed here); cards that
    # get written back are read with Read-CardJson, which keeps every field as is.
    try { $json = $script:JsonReader.DeserializeObject([System.IO.File]::ReadAllText($File.FullName, [System.Text.Encoding]::UTF8)) } catch { return $null }
    if (-not ($json -is [System.Collections.IDictionary])) { return $null }
    if (-not $json -or -not $json.cliSessionId) { return $null }
    $title = [string]$json.title
    if ([string]::IsNullOrWhiteSpace($title)) { $title = '(untitled session)' }
    # The card's own id stays the same for the life of a chat; the transcript
    # id (cliSessionId) can change as the chat goes on.
    $sessionId = [string]$json.sessionId
    if ([string]::IsNullOrWhiteSpace($sessionId)) { $sessionId = $File.BaseName }
    $leafCli = [string]$json.lastAssistantCliSessionId
    if ([string]::IsNullOrWhiteSpace($leafCli)) { $leafCli = [string]$json.cliSessionId }
    # Conversation files the chat moved on from (say, after a rewind), and when.
    $left = @{}
    $leftAt = $json['priorCliSessionLeftAt']
    if ($leftAt -is [System.Collections.IDictionary]) {
        foreach ($id in @($json['priorCliSessionIds'])) {
            if (-not $id) { continue }
            $v = 0.0
            try { $v = [double]$leftAt[[string]$id] } catch { }
            if ($v -gt 0) { $left[[string]$id] = $v }
        }
    }
    # The project's folder. A chat with a worktree of its own works in another one.
    $folder = [string]$json.originCwd
    if (-not $folder) { $folder = [string]$json.cwd }
    return [pscustomobject]@{
        File         = $File
        Left         = $left
        SessionId    = $sessionId
        CliSessionId = [string]$json.cliSessionId
        Leaf         = [string]$json.lastAssistantUuid   # the last message this account shows
        LeafCli      = $leafCli
        Title        = $title
        Folder       = $folder
        Progress     = (Get-CardProgress $json)
        Archived     = [bool]$json.isArchived
    }
}

# ---- Settings ----
# SwitchSync: sync chats when switching accounts: 'ask', 'always' or 'never'.
# LastSync: what was picked last time it asked.
# Theme: 'system' (as Windows), 'light' or 'dark'.
# Known: the accounts seen last time, so they're listed before the first check is done.
# Newest, AskedAt: the newest version GitHub had, and when it was asked (Unix time).
function Read-AppSettings {
    $s = [pscustomobject]@{ SwitchSync = 'ask'; LastSync = $true; Theme = 'system'; Known = @(); Newest = ''; AskedAt = [long]0 }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.SwitchSync -in 'ask', 'always', 'never') { $s.SwitchSync = [string]$j.SwitchSync }
            if ($j.LastSync -is [bool]) { $s.LastSync = $j.LastSync }
            if ($j.Theme -in 'system', 'light', 'dark') { $s.Theme = [string]$j.Theme }
            $s.Known = @($j.Known | Where-Object { $_ -is [string] -and $_ -match '^[0-9a-fA-F-]{36}$' })
            if ($j.Newest -match '^\d{1,5}\.\d{1,5}\.\d{1,5}$') { $s.Newest = [string]$j.Newest; $s.AskedAt = [long]$j.AskedAt }
        } catch { }
    }
    return $s
}

function Save-AppSettings($Settings) {
    $dir = Split-Path -Parent $script:SettingsPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($script:SettingsPath, ($Settings | ConvertTo-Json), $script:Utf8NoBom)
}

# ---- Avatars ----
# Per account: a colour, and an icon ('' for the first letter of its name).
$LookColors = 'red', 'orange', 'amber', 'yellow', 'lime', 'green', 'teal', 'cyan',
    'blue', 'indigo', 'purple', 'magenta', 'pink', 'brown', 'slate', 'gray'
$LookIcons = 'person', 'work', 'home', 'school', 'code', 'star', 'heart',
    'shop', 'chart', 'book', 'flask', 'bulb', 'bolt', 'coffee', 'music',
    'game', 'camera', 'globe', 'plane', 'leaf', 'sun', 'moon', 'crown'
function Read-AccountLooks {
    $looks = @{}
    if (Test-Path -LiteralPath $script:LooksPath) {
        try {
            $saved = Get-Content -LiteralPath $script:LooksPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $saved.PSObject.Properties) {
                if ($p.Value.Color -notin $LookColors) { continue }
                $looks[$p.Name] = [pscustomobject]@{ Color = [string]$p.Value.Color; Icon = $(if ($p.Value.Icon -in $LookIcons) { [string]$p.Value.Icon } else { '' }) }
            }
        } catch { }
    }
    return $looks
}

function Save-AccountLooks([hashtable]$Looks) {
    $dir = Split-Path -Parent $script:LooksPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $out = [ordered]@{}
    foreach ($k in ($Looks.Keys | Sort-Object)) { $out[$k] = $Looks[$k] }
    [System.IO.File]::WriteAllText($script:LooksPath, ($out | ConvertTo-Json), $script:Utf8NoBom)
}

# A colour for an account that has none: any that no other account has, while there are some.
# The five that are easiest to tell apart go first.
function Get-FreeColor([string[]]$Used) {
    $free = @('orange', 'blue', 'green', 'purple', 'pink' | Where-Object { $Used -notcontains $_ })
    if (-not $free.Count) { $free = @($LookColors | Where-Object { $_ -ne 'gray' -and $Used -notcontains $_ }) }
    if (-not $free.Count) { $free = @($LookColors | Where-Object { $_ -ne 'gray' }) }
    return (Get-Random -InputObject $free)
}

# The letter shown for a name: its first letter or digit, else its first character.
function Get-Initial([string]$Name) {
    $Name = $Name.Trim()
    if (-not $Name) { return '' }
    $i = 0
    for ($n = 0; $n -lt $Name.Length; $n++) { if ([char]::IsLetterOrDigit($Name, $n)) { $i = $n; break } }
    return [System.Globalization.StringInfo]::GetNextTextElement($Name, $i).ToUpper()
}

# ---- Removed accounts ----
# An account removed in the window is left out of the list and out of every
# sync (its chats stay where they are), until Claude is signed in to it again.
function Read-RemovedAccounts {
    $ids = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $script:RemovedPath) {
        try {
            # Into a variable first: straight from the pipeline, PowerShell 5.1 hands over the whole
            # list as one item. (Split: earlier versions did that, and saved several ids as one.)
            $saved = Get-Content -LiteralPath $script:RemovedPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($i in $saved) { foreach ($id in (([string]$i) -split '\s+')) { if ($id) { [void]$ids.Add($id) } } }
        } catch { }
    }
    return ,$ids
}

function Save-RemovedAccounts($Ids) {
    $dir = Split-Path -Parent $script:RemovedPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $list = @($Ids | Sort-Object)
    [System.IO.File]::WriteAllText($script:RemovedPath, (ConvertTo-Json -InputObject $list), $script:Utf8NoBom)
}

function Set-AccountRemoved([string]$AccountId, [bool]$Removed) {
    $ids = Read-RemovedAccounts
    $changed = $(if ($Removed) { $ids.Add($AccountId) } else { $ids.Remove($AccountId) })
    if ($changed) { Save-RemovedAccounts $ids }
}

# The removed accounts, minus any that Claude was signed in to again since: that
# brings it back. (Removing one forgets its saved sign-in, so one that has a
# saved sign-in was used after it was removed.)
function Get-RemovedAccounts {
    $ids = Read-RemovedAccounts
    if ($ids.Count -eq 0) { return ,$ids }
    $back = @((Get-SavedLogins).Keys)
    try { $back += Get-SignedInAccountId } catch { }
    foreach ($id in $back) { if ($id -and $ids.Contains($id)) { Set-AccountRemoved $id $false; [void]$ids.Remove($id) } }
    return ,$ids
}

# ---- Dismissed chats ----
# A chat you chose to keep only where it is: syncing keeps it up to date in the accounts
# that have it and never adds it to another. Listed by their keys (see Group-SessionCards).
function Read-DismissedChats {
    $keys = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $script:DismissedPath) {
        try {
            $saved = Get-Content -LiteralPath $script:DismissedPath -Raw -Encoding UTF8 | ConvertFrom-Json      # into a variable first, as above
            foreach ($k in $saved) { if ($k) { [void]$keys.Add([string]$k) } }
        } catch { }
    }
    return ,$keys
}

function Set-ChatDismissed([string]$Key, [bool]$Dismissed) {
    $keys = Read-DismissedChats
    $changed = $(if ($Dismissed) { $keys.Add($Key) } else { $keys.Remove($Key) })
    if (-not $changed) { return }
    $dir = Split-Path -Parent $script:DismissedPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($script:DismissedPath, (ConvertTo-Json -InputObject @($keys | Sort-Object)), $script:Utf8NoBom)
}

function Move-ToRecycleBin([string]$Dir) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Dir, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

# Removes an account from this PC: forgets its saved sign-in and sends its
# Code-tab chat list to the Recycle Bin. Conversation files are shared by every
# account, so they stay.
function Remove-AccountData([string]$AccountId) {
    if ($AccountId -notmatch '^[0-9a-fA-F-]{36}$') { throw "Unexpected account id; nothing was changed." }
    if ((Get-SignedInAccountId) -eq $AccountId) { throw "Claude is signed in to this account. Switch to another one first." }
    Remove-SavedLogin $AccountId
    $dir = Join-Path $script:SyncRoot $AccountId
    if (Test-Path -LiteralPath $dir) {
        # The Recycle Bin can't take long paths: give the folder a shorter one first.
        $all = [System.IO.Directory]::GetFileSystemEntries((Get-LongPath $dir), '*', 'AllDirectories')
        if (@($all | Where-Object { $_.Length - 4 -ge 248 }).Count) {
            $short = Join-Path $script:AppDir ('removed-' + $AccountId.Substring(0, 8))
            if (Test-Path -LiteralPath $short) { $short += '-' + (Get-Date -Format 'HHmmss') }
            [System.IO.Directory]::Move((Get-LongPath $dir), (Get-LongPath $short))
        } else { $short = $dir }
        try { Move-ToRecycleBin $short }
        catch {
            # Not removed: it goes back to where it was.
            if ($short -ne $dir -and (Test-Path -LiteralPath $short)) { [System.IO.Directory]::Move((Get-LongPath $short), (Get-LongPath $dir)) }
            throw
        }
    }
    Set-AccountRemoved $AccountId $false   # nothing left to hide
}

# The organization (workspace) whose chats Claude last loaded, by account,
# according to Claude's own log.
function Get-OpenedOrgs {
    $orgs = @{}
    $logs = @((Join-Path $script:AppDir 'logs\main.log'), (Join-Path $env:LOCALAPPDATA 'Claude\Logs\main.log')) |
            Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Item -LiteralPath $_ } | Sort-Object LastWriteTime
    foreach ($log in $logs) {
        try {
            # Claude may have it open for writing.
            $fs = New-Object System.IO.FileStream ($log.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
            try { $text = (New-Object System.IO.StreamReader ($fs, $script:Utf8NoBom)).ReadToEnd() } finally { $fs.Dispose() }
        } catch { continue }
        foreach ($m in [regex]::Matches($text, '\[LocalSessionManager\] Initialization succeeded .*accountId=([0-9a-fA-F-]{36}), orgId=([0-9a-fA-F-]{36})')) {
            $orgs[$m.Groups[1].Value] = $m.Groups[2].Value
        }
    }
    return $orgs
}

# The organization each account has open: from its saved sign-in, or for the
# one signed in now, from Claude's settings. If neither says, from Claude's
# log. SignedIn: the accounts Claude is or can be signed in to.
function Get-ActiveOrgs {
    $id = '^[0-9a-fA-F-]{36}$'
    $r = [pscustomobject]@{ Orgs = (Get-OpenedOrgs); SignedIn = @{} }
    foreach ($a in @((Get-SavedLogins).Keys)) {
        if ($a -notmatch $id) { continue }
        $r.SignedIn[$a] = 1
        try {
            $org = [string](Get-Content -LiteralPath (Join-Path (Join-Path $script:LoginStore $a) 'login.json') -Raw -Encoding UTF8 | ConvertFrom-Json).lastActiveOrgUuid
            if ($org -match $id) { $r.Orgs[$a] = $org }
        } catch { }
    }
    try {
        $here = Get-SignedInAccountId
        if ($here -match $id) {
            $r.SignedIn[$here] = 1
            $org = [string](Read-ClaudeConfig).lastActiveOrgUuid
            if ($org -match $id) { $r.Orgs[$here] = $org }
        }
    } catch { }
    # An account that has only ever had one organization open has that one.
    foreach ($a in @($r.SignedIn.Keys)) {
        if ($r.Orgs[$a]) { continue }
        $dir = Join-Path $script:AppDir "local-agent-mode-sessions\$a"
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $only = @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $id })
        if ($only.Count -eq 1) { $r.Orgs[$a] = $only[0].Name }
    }
    return $r
}

function Read-ClaudeAccounts {
    $accounts = New-Object System.Collections.Generic.List[object]
    $removed = Get-RemovedAccounts
    $acctDirs = @()
    if (Test-Path -LiteralPath $script:SyncRoot) { $acctDirs = @(Get-ChildItem -LiteralPath $script:SyncRoot -Directory) }   # none before the first Code-tab chat
    # Claude makes an account's folder only once it has a Code-tab chat, so
    # accounts signed in to but not used in the Code tab are added too.
    $open = Get-ActiveOrgs
    $have = @{}
    foreach ($x in $acctDirs) { $have[$x.Name] = 1 }
    foreach ($id in @($open.SignedIn.Keys)) {
        if (-not $have.ContainsKey($id) -and $open.Orgs[$id]) {
            $acctDirs += [pscustomobject]@{ Name = $id; FullName = (Join-Path $script:SyncRoot $id) }
        }
    }
    foreach ($acct in $acctDirs) {
        if ($removed.Contains($acct.Name)) { continue }
        # Claude only lists the chats of the organization that's open. A card in
        # another one still counts as a source, but the account doesn't show it.
        $active = $open.Orgs[$acct.Name]
        $orgs = @()
        if (Test-Path -LiteralPath $acct.FullName) { $orgs = @(Get-ChildItem -LiteralPath $acct.FullName -Directory | Sort-Object LastWriteTime -Descending) }
        $cards = New-Object System.Collections.Generic.List[object]
        $clis  = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        # Claude marks a chat deleted in this account with a "deleted_<id>" file
        # holding the time it was deleted.
        $markers = @{}
        foreach ($org in $orgs) {
            foreach ($m in @(Get-ChildItem -LiteralPath $org.FullName -File -Filter 'deleted_*')) {
                $at = 0.0
                try { $at = [double]([System.IO.File]::ReadAllText($m.FullName).Trim()) } catch { }
                if ($at -le 0) { $at = [double]([DateTimeOffset]$m.LastWriteTimeUtc).ToUnixTimeMilliseconds() }
                $key = ('local_' + $m.Name.Substring(8)).ToLowerInvariant()
                $markers[$key] = [pscustomobject]@{ Path = $m.FullName; At = $at }
            }
        }
        foreach ($org in $orgs) {
            foreach ($f in @(Get-ChildItem -LiteralPath $org.FullName -File -Filter 'local_*.json')) {
                $info = Get-CardInfo $f
                if ($info) {
                    $info | Add-Member -NotePropertyName OrgName -NotePropertyValue $org.Name
                    $info | Add-Member -NotePropertyName Account -NotePropertyValue $acct.Name
                    # A card older than its account's deleted mark was deleted there
                    # (an earlier sync may have put it back). One used since wasn't.
                    $mk = $markers[$info.SessionId.ToLowerInvariant()]
                    $dead = [bool]($mk -and $info.Progress -lt $mk.At)
                    $info | Add-Member -NotePropertyName DeletedHere -NotePropertyValue $dead
                    $shown = (-not $active -or $org.Name -eq $active)
                    $info | Add-Member -NotePropertyName Shown -NotePropertyValue $shown
                    $cards.Add($info)
                    if ($shown) { [void]$clis.Add($info.CliSessionId) }
                }
            }
        }
        # Chats this account deleted (and hasn't used since).
        $deleted = @{}
        foreach ($k in $markers.Keys) {
            $alive = @($cards | Where-Object { $_.SessionId.ToLowerInvariant() -eq $k -and -not $_.DeletedHere }).Count
            if (-not $alive) { $deleted[$k] = $markers[$k] }
        }
        $accounts.Add([pscustomobject]@{
            Name    = $acct.Name
            Path    = $acct.FullName
            Active  = $active   # the organization it has open, if known
            Orgs    = $orgs
            Cards   = $cards
            Chats   = @($cards | Where-Object { $_.Shown -and -not $_.DeletedHere }).Count   # on its list in Claude
            Clis    = $clis
            Deleted = $deleted
            Markers = $markers
        })
    }
    return ,$accounts
}

function Read-AccountNames {
    $names = @{}
    if (Test-Path -LiteralPath $script:NamesPath) {
        try {
            $saved = Get-Content -LiteralPath $script:NamesPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($prop in $saved.PSObject.Properties) { $names[$prop.Name] = [string]$prop.Value }
        } catch { }
    }
    return $names
}

function Save-AccountNames([hashtable]$Names) {
    $out = [ordered]@{}
    foreach ($k in ($Names.Keys | Sort-Object)) { if ($Names[$k]) { $out[$k] = $Names[$k] } }
    [System.IO.File]::WriteAllText($script:NamesPath, ($out | ConvertTo-Json), $script:Utf8NoBom)
}

function Get-AccountLabel([string]$AccountId, [hashtable]$Names) {
    $short = $AccountId.Substring(0, [Math]::Min(8, $AccountId.Length))
    if ($Names.ContainsKey($AccountId) -and $Names[$AccountId]) {
        return ("{0} ({1}...)" -f $Names[$AccountId], $short)
    }
    return ("Unnamed ({0}...)" -f $short)
}

# The account Claude Code (terminal) is signed in to, if any.
function Get-CliLogin {
    $path = Join-Path $env:USERPROFILE '.claude.json'
    if (Test-Path -LiteralPath $path) {
        try {
            $cj = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cj.oauthAccount) {
                return [pscustomobject]@{
                    AccountId = [string]$cj.oauthAccount.accountUuid
                    Email     = [string]$cj.oauthAccount.emailAddress
                }
            }
        } catch { }
    }
    return $null
}

# ===========================================================================
# Conversation threads. Each message records the message it follows
# (parentUuid; across a context compaction, logicalParentUuid).
# ===========================================================================

# Whether Windows 11's Smart App Control is on or trying itself out.
function Test-SmartAppControl {
    try { return [bool][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\CI\Policy', 'VerifiedAndReputablePolicyState', 0) } catch { return $false }
}

# Conversation files can be hundreds of MB, mostly message text. This reads
# only each line's top-level uuid / parentUuid / logicalParentUuid and skips
# over everything else without decoding it, which is ~50x faster than a full
# JSON parse. Values nested inside messages are never mistaken for these.
if (-not ('ClaudeAccounts.ThreadScanner' -as [type])) {
    $script:ScannerSource = @'
using System;
using System.Collections;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
namespace ClaudeAccounts {
  public static class Programs {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool QueryFullProcessImageNameW(IntPtr h, uint flags, StringBuilder name, ref int size);

    // The file a running program was started from: "" if it has ended, null if
    // Windows won't say. Asks only for "limited information", which Windows also
    // gives about this person's programs that run as administrator.
    public static string PathOf(int pid) {
      IntPtr h = OpenProcess(0x1000, false, pid);
      if (h == IntPtr.Zero) return Marshal.GetLastWin32Error() == 87 ? "" : null;
      try {
        var name = new StringBuilder(32768);
        int size = name.Capacity;
        if (QueryFullProcessImageNameW(h, 0, name, ref size)) return name.ToString();
        return Marshal.GetLastWin32Error() == 31 ? "" : null;
      } finally { CloseHandle(h); }
    }
  }

  public static class ThreadScanner {
    // links: uuid -> the uuid it follows (or null); fields: uuid -> which field linked it.
    // Reads complete lines from byte `offset` on and records each message's
    // link. Works on raw UTF-8 bytes: JSON's structural characters are ASCII,
    // and multi-byte characters never contain ASCII bytes, so nothing needs
    // decoding. Returns the offset just past the last complete line.
    // meta: uuid -> "A" or "-" (an assistant message or not), "S" or "-" (a side
    // thread, such as a subagent's, or not), then the message's timestamp.
    public static long ScanFrom(string path, long offset, Hashtable links, Hashtable fields, Hashtable meta) {
      return ScanFrom(path, offset, links, fields, meta, null);
    }
    // tails: compaction line uuid -> the last message kept from before it.
    public static long ScanFrom(string path, long offset, Hashtable links, Hashtable fields, Hashtable meta, Hashtable tails) {
      using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16)) {
        if (offset < 0 || offset > fs.Length) offset = 0;
        fs.Seek(offset, SeekOrigin.Begin);
        byte[] buf = new byte[1 << 20];
        byte[] carry = new byte[1 << 16];
        int carryLen = 0, read;
        long pos = offset, consumed = offset;
        while ((read = fs.Read(buf, 0, buf.Length)) > 0) {
          int start = 0;
          while (true) {
            int nl = Array.IndexOf(buf, (byte)10, start, read - start);
            if (nl < 0) break;
            if (carryLen > 0) {
              Append(ref carry, ref carryLen, buf, start, nl - start);
              Line(carry, 0, carryLen, links, fields, meta, tails);
              carryLen = 0;
            } else {
              Line(buf, start, nl - start, links, fields, meta, tails);
            }
            start = nl + 1;
            consumed = pos + start;
          }
          if (start < read) Append(ref carry, ref carryLen, buf, start, read - start);
          pos += read;
        }
        return consumed;   // an unfinished last line is read next time
      }
    }

    // ---- Thread walking (kept here because PowerShell loops are far too slow
    // for chats with many thousands of messages) ----

    // Merges several uuid -> value tables into one (later tables win).
    public static Hashtable Merge(object[] tables) {
      var all = new Hashtable();
      foreach (object o in tables) {
        var t = o as Hashtable;
        if (t == null) continue;
        foreach (DictionaryEntry e in t) all[e.Key] = e.Value;
      }
      return all;
    }

    // message -> the messages that follow it.
    public static Hashtable Children(Hashtable links) {
      var kids = new Hashtable();
      foreach (DictionaryEntry e in links) {
        var p = e.Value as string;
        if (string.IsNullOrEmpty(p)) continue;
        var l = kids[p] as ArrayList;
        if (l == null) { l = new ArrayList(); kids[p] = l; }
        l.Add(e.Key);
      }
      return kids;
    }

    // The newest assistant reply (not in a side thread) that continues on from
    // leaf, or leaf itself if there is none.
    public static string Tip(Hashtable kids, Hashtable meta, string leaf) {
      string best = leaf;
      string m = meta[leaf] as string;
      string bestStamp = (m != null && m.Length > 2) ? m.Substring(2) : "";
      var queue = new System.Collections.Generic.Queue<string>();
      var seen = new System.Collections.Generic.HashSet<string>();
      queue.Enqueue(leaf);
      while (queue.Count > 0) {
        var x = queue.Dequeue();
        var children = kids[x] as ArrayList;
        if (children == null) continue;
        foreach (object co in children) {
          var c = (string)co;
          if (!seen.Add(c)) continue;
          var cm = meta[c] as string;
          if (cm != null && cm.Length >= 2 && cm[1] == 'S') continue;
          if (cm != null && cm.Length > 2 && cm[0] == 'A' && string.CompareOrdinal(cm.Substring(2), bestStamp) > 0) {
            best = c; bestStamp = cm.Substring(2);
          }
          queue.Enqueue(c);
        }
      }
      return best;
    }

    // True if earlier is on the thread that leads up to later.
    public static bool Follows(Hashtable links, string earlier, string later) {
      string x = later;
      for (int steps = 0; x != null && steps < 1000000; steps++) {
        if (x == earlier) return true;
        x = links[x] as string;
      }
      return false;
    }

    static void Append(ref byte[] dst, ref int len, byte[] src, int off, int count) {
      if (len + count > dst.Length) {
        byte[] nb = new byte[Math.Max(dst.Length * 2, len + count)];
        Buffer.BlockCopy(dst, 0, nb, 0, len);
        dst = nb;
      }
      Buffer.BlockCopy(src, off, dst, len, count);
      len += count;
    }

    static void Line(byte[] s, int i, int count, Hashtable links, Hashtable fields, Hashtable meta, Hashtable tails) {
      int n = i + count;
      SkipWs(s, ref i, n);
      if (i >= n || s[i] != (byte)'{') return;
      i++;
      string uuid = null, parent = null, logical = null, type = null, stamp = null, tail = null;
      bool closed = false, side = false;
      while (i < n) {
        SkipWs(s, ref i, n);
        if (i >= n) break;
        byte c = s[i];
        if (c == (byte)'}') { closed = true; break; }
        if (c == (byte)',') { i++; continue; }
        if (c != (byte)'"') return;
        int ks, kl; bool kesc;
        if (!StringSpan(s, ref i, n, out ks, out kl, out kesc)) return;
        SkipWs(s, ref i, n);
        if (i >= n || s[i] != (byte)':') return;
        i++;
        SkipWs(s, ref i, n);
        if (i >= n) return;
        int which = kesc ? 0 : Which(s, ks, kl);
        if (which == 7 && s[i] == (byte)'{') {
          // A compaction line: note the last message kept from before it.
          int vstart = i;
          if (!SkipValue(s, ref i, n)) return;
          tail = FindTail(s, vstart, i);
        } else if (which == 6) {
          side = (s[i] == (byte)'t');
          if (!SkipValue(s, ref i, n)) return;
        } else if (which > 0 && s[i] == (byte)'"') {
          int vs, vl; bool vesc;
          if (!StringSpan(s, ref i, n, out vs, out vl, out vesc)) return;
          string v = vesc ? null : Encoding.ASCII.GetString(s, vs, vl);
          if (which == 1) uuid = v; else if (which == 2) parent = v; else if (which == 3) logical = v;
          else if (which == 4) type = v; else stamp = v;
        } else if (!SkipValue(s, ref i, n)) {
          return;
        }
      }
      if (!closed || uuid == null) return;
      if (!string.IsNullOrEmpty(parent)) { links[uuid] = parent; fields[uuid] = "parentUuid"; }
      else if (!string.IsNullOrEmpty(logical)) { links[uuid] = logical; fields[uuid] = "logicalParentUuid"; }
      else { links[uuid] = null; fields[uuid] = "parentUuid"; }
      if (meta != null) meta[uuid] = (type == "assistant" ? "A" : "-") + (side ? "S" : "-") + (stamp ?? "");
      if (tails != null) { if (tail != null) tails[uuid] = tail; else tails.Remove(uuid); }
    }

    // In a compactMetadata object: preservedSegment.tailUuid, the last message
    // kept from before the compaction.
    static readonly byte[] KTail = Encoding.ASCII.GetBytes("\"tailUuid\"");
    static string FindTail(byte[] s, int start, int end) {
      for (int j = start; j + KTail.Length < end; j++) {
        bool hit = true;
        for (int k = 0; k < KTail.Length; k++) if (s[j + k] != KTail[k]) { hit = false; break; }
        if (!hit) continue;
        int p = j + KTail.Length;
        SkipWs(s, ref p, end);
        if (p >= end || s[p] != (byte)':') return null;
        p++;
        SkipWs(s, ref p, end);
        if (p >= end || s[p] != (byte)'"') return null;
        int vs, vl; bool ve;
        if (!StringSpan(s, ref p, end, out vs, out vl, out ve) || ve || vl == 0 || vl > 64) return null;
        return Encoding.ASCII.GetString(s, vs, vl);
      }
      return null;
    }

    static readonly byte[] KUuid = Encoding.ASCII.GetBytes("uuid");
    static readonly byte[] KParent = Encoding.ASCII.GetBytes("parentUuid");
    static readonly byte[] KLogical = Encoding.ASCII.GetBytes("logicalParentUuid");
    static readonly byte[] KType = Encoding.ASCII.GetBytes("type");
    static readonly byte[] KStamp = Encoding.ASCII.GetBytes("timestamp");
    static readonly byte[] KSide = Encoding.ASCII.GetBytes("isSidechain");
    static readonly byte[] KCompact = Encoding.ASCII.GetBytes("compactMetadata");
    static int Which(byte[] s, int start, int len) {
      if (Same(s, start, len, KUuid)) return 1;
      if (Same(s, start, len, KParent)) return 2;
      if (Same(s, start, len, KLogical)) return 3;
      if (Same(s, start, len, KType)) return 4;
      if (Same(s, start, len, KStamp)) return 5;
      if (Same(s, start, len, KSide)) return 6;
      if (Same(s, start, len, KCompact)) return 7;
      return 0;
    }
    static bool Same(byte[] s, int start, int len, byte[] k) {
      if (len != k.Length) return false;
      for (int j = 0; j < len; j++) if (s[start + j] != k[j]) return false;
      return true;
    }
    static void SkipWs(byte[] s, ref int i, int n) {
      while (i < n && (s[i] == 32 || s[i] == 9 || s[i] == 13 || s[i] == 10)) i++;
    }
    // At an opening quote: finds the string's content and moves past it.
    static bool StringSpan(byte[] s, ref int i, int n, out int start, out int len, out bool escaped) {
      start = ++i; escaped = false;
      while (i < n) {
        byte c = s[i];
        if (c == (byte)'\\') { escaped = true; i += 2; continue; }
        if (c == (byte)'"') { len = i - start; i++; return true; }
        i++;
      }
      len = 0;
      return false;
    }
    static bool SkipValue(byte[] s, ref int i, int n) {
      byte c = s[i];
      int a, b; bool e;
      if (c == (byte)'"') return StringSpan(s, ref i, n, out a, out b, out e);
      if (c == (byte)'{' || c == (byte)'[') {
        int depth = 0;
        while (i < n) {
          c = s[i];
          if (c == (byte)'"') { if (!StringSpan(s, ref i, n, out a, out b, out e)) return false; continue; }
          if (c == (byte)'{' || c == (byte)'[') depth++;
          else if (c == (byte)'}' || c == (byte)']') { depth--; if (depth == 0) { i++; return true; } }
          i++;
        }
        return false;
      }
      while (i < n && s[i] != (byte)',' && s[i] != (byte)'}' && s[i] != (byte)']' && s[i] != 32 && s[i] != 9 && s[i] != 13) i++;
      return true;
    }

    // Identifies a file's first `upTo` bytes: its start, its end, and length.
    public static string Fingerprint(string path, long upTo) {
      using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
      using (var sha = SHA1.Create()) {
        if (upTo > fs.Length) return "";
        byte[] head = new byte[(int)Math.Min(4096, upTo)];
        ReadFull(fs, 0, head);
        long tailStart = Math.Max(0, upTo - 4096);
        byte[] tail = new byte[(int)(upTo - tailStart)];
        ReadFull(fs, tailStart, tail);
        sha.TransformBlock(head, 0, head.Length, null, 0);
        sha.TransformFinalBlock(tail, 0, tail.Length);
        return BitConverter.ToString(sha.Hash).Replace("-", "") + ":" + upTo;
      }
    }
    static void ReadFull(Stream s, long at, byte[] b) {
      s.Seek(at, SeekOrigin.Begin);
      int o = 0;
      while (o < b.Length) { int r = s.Read(b, o, b.Length - o); if (r <= 0) break; o += r; }
    }

    public static void Save(string cachePath, long offset, string fingerprint, Hashtable links, Hashtable fields, Hashtable meta, Hashtable tails) {
      string tmp = cachePath + ".tmp";
      using (var w = new StreamWriter(tmp, false, new UTF8Encoding(false))) {
        w.WriteLine("v3\t" + offset + "\t" + fingerprint);
        foreach (DictionaryEntry e in links) {
          w.Write((string)e.Key); w.Write('\t');
          w.Write((string)e.Value ?? ""); w.Write('\t');
          w.Write(((string)fields[e.Key]) == "logicalParentUuid" ? "L" : "P"); w.Write('\t');
          w.Write((string)meta[e.Key] ?? "--"); w.Write('\t');
          w.WriteLine((tails != null ? tails[e.Key] as string : null) ?? "");
        }
      }
      if (File.Exists(cachePath)) File.Delete(cachePath);
      File.Move(tmp, cachePath);
    }

    // Returns the offset the cache covers (or -1), filling links, fields, meta
    // and tails. Older caches (v1, v2) are read again from the start.
    public static long Load(string cachePath, Hashtable links, Hashtable fields, Hashtable meta, Hashtable tails, out string fingerprint) {
      fingerprint = null;
      if (!File.Exists(cachePath)) return -1;
      using (var r = new StreamReader(cachePath, new UTF8Encoding(false))) {
        string head = r.ReadLine();
        if (head == null) return -1;
        string[] h = head.Split('\t');
        long off;
        if (h.Length < 3 || h[0] != "v3" || !long.TryParse(h[1], out off)) return -1;
        fingerprint = h[2];
        string line;
        while ((line = r.ReadLine()) != null) {
          string[] p = line.Split('\t');
          if (p.Length < 5) continue;
          links[p[0]] = p[1].Length == 0 ? null : p[1];
          fields[p[0]] = p[2] == "L" ? "logicalParentUuid" : "parentUuid";
          meta[p[0]] = p[3];
          if (p[4].Length > 0 && tails != null) tails[p[0]] = p[4];
        }
        return off;
      }
    }
  }
}
'@
    # ClodHopper.exe brings it compiled (Build-Exe.ps1): Windows' compiler can't write to a
    # user folder whose name has letters from outside this PC's own language (a Polish or
    # Chinese name on an English PC, say).
    $loaded = $false
    $ready = Join-Path $PSScriptRoot 'ClaudeAccountsCore.dll'
    if (Test-Path -LiteralPath $ready) {
        try { Add-Type -Path $ready; $loaded = [bool]('ClaudeAccounts.ThreadScanner' -as [type]) } catch { }
    }
    # Compiling takes most of a second, and every sync runs in a fresh process,
    # so the compiled code is kept on disk (one file per version of the code).
    # Not with Smart App Control on: it would block that file, with a message each time.
    if (-not $loaded -and -not (Test-SmartAppControl)) { try {
        $sha = [Security.Cryptography.SHA1]::Create()
        $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($script:ScannerSource))).Replace('-', '').Substring(0, 16)
        $binDir = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher\bin'
        $dll = Join-Path $binDir "ThreadScanner-$hash.dll"
        if (-not (Test-Path -LiteralPath $dll)) {
            if (-not (Test-Path -LiteralPath $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }
            $tmpDll = Join-Path $binDir ("ThreadScanner-$hash." + [guid]::NewGuid().ToString('N') + '.tmp.dll')
            Add-Type -Language CSharp -TypeDefinition $script:ScannerSource -OutputAssembly $tmpDll -OutputType Library
            try { [IO.File]::Move($tmpDll, $dll) } catch { }      # another process may have just done the same
            if (Test-Path -LiteralPath $tmpDll) { Remove-Item -LiteralPath $tmpDll -Force -ErrorAction SilentlyContinue }
        }
        if (-not ('ClaudeAccounts.ThreadScanner' -as [type])) { Add-Type -Path $dll }
        $loaded = [bool]('ClaudeAccounts.ThreadScanner' -as [type])
    } catch { } }
    if (-not $loaded) { Add-Type -Language CSharp -TypeDefinition $script:ScannerSource }
}

function Get-ThreadCachePath([string]$Path) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $hash = [BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Path.ToLowerInvariant()))).Replace('-', '')
    return (Join-Path $script:ThreadCacheDir ($hash + '.tsv'))
}

# Forgets what's known about a file's links (after this tool changes one).
function Clear-ThreadCache([string]$Path) {
    if ($script:TranscriptCache) { $script:TranscriptCache.Remove($Path) }
    try {
        $f = Get-ThreadCachePath $Path
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
    } catch { }
}

# The links of one conversation file. Conversation files only grow at the
# end, so a cache on disk is reused and only new lines are read.
function Get-TranscriptLinks([string]$Cli) {
    if ($null -eq $script:transcriptPaths) { Update-TranscriptIndex }
    if (-not $script:transcriptPaths.ContainsKey($Cli)) { return $null }
    $path = $script:transcriptPaths[$Cli]
    $fi = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if (-not $fi) { return $null }
    $cached = $script:TranscriptCache[$path]
    if ($cached -and $cached.Length -eq $fi.Length -and $cached.Written -eq $fi.LastWriteTimeUtc) { return $cached }

    $links = @{}; $fields = @{}; $meta = @{}; $tails = @{}
    $offset = 0
    $cacheFile = $null
    try {
        if (-not (Test-Path -LiteralPath $script:ThreadCacheDir)) { New-Item -ItemType Directory -Path $script:ThreadCacheDir -Force | Out-Null }
        $cacheFile = Get-ThreadCachePath $path
        $fp = $null
        $off = [ClaudeAccounts.ThreadScanner]::Load($cacheFile, $links, $fields, $meta, $tails, [ref]$fp)
        if ($off -gt 0 -and $off -le $fi.Length -and $fp -eq [ClaudeAccounts.ThreadScanner]::Fingerprint($path, $off)) {
            $offset = $off
        } else {
            $links.Clear(); $fields.Clear(); $meta.Clear(); $tails.Clear()
        }
    } catch {
        $links.Clear(); $fields.Clear(); $meta.Clear(); $tails.Clear(); $offset = 0
    }
    $end = [ClaudeAccounts.ThreadScanner]::ScanFrom($path, $offset, $links, $fields, $meta, $tails)
    if ($cacheFile -and ($end -ne $offset -or $offset -eq 0)) {
        try { [ClaudeAccounts.ThreadScanner]::Save($cacheFile, $end, [ClaudeAccounts.ThreadScanner]::Fingerprint($path, $end), $links, $fields, $meta, $tails) } catch { }
    }
    # A compaction line's own link can name a message that was never written
    # to the file; then it continues from the last message the compaction kept
    # (its recorded tail). Those links are read-only (no join edits them).
    $readLinks = $links; $readFields = $fields
    foreach ($u in @($tails.Keys)) {
        $lp = $links[$u]; $t = $tails[$u]
        if ($lp -and -not $links.ContainsKey($lp) -and $links.ContainsKey($t) -and $t -ne $u) {
            if ([object]::ReferenceEquals($readLinks, $links)) { $readLinks = $links.Clone(); $readFields = $fields.Clone() }
            $readLinks[$u] = $t
            $readFields[$u] = 'tailUuid'
        }
    }
    $info = [pscustomobject]@{ Path = $path; Cli = [System.IO.Path]::GetFileNameWithoutExtension($path); Links = $readLinks; Fields = $readFields; Meta = $meta; Length = $fi.Length; Written = $fi.LastWriteTimeUtc }
    $script:TranscriptCache[$path] = $info
    return $info
}

# True if message $Earlier is on the thread that leads up to $Later.
function Test-Follows($Links, [string]$Earlier, [string]$Later) {
    if (-not $Later) { return $false }
    return [ClaudeAccounts.ThreadScanner]::Follows($Links, $Earlier, $Later)
}

# True if card A has got further in its chat than card B.
function Test-CardNewer($A, $B) {
    if ($A.Progress -ne $B.Progress) { return ($A.Progress -gt $B.Progress) }
    return ($A.File.LastWriteTime -gt $B.File.LastWriteTime)
}

# Changes which message one message follows, in a conversation file.
# Overwrites only the old link id with the new one (same length), in place:
# no other byte of the file is written, so anything another program appends
# to the file at the same moment is never lost. Throws (and writes nothing)
# if anything is off.
function Set-TranscriptLink([string]$Path, [string]$Node, [string]$Field, [string]$From, [string]$To) {
    if ($Field -ne 'parentUuid' -and $Field -ne 'logicalParentUuid') { throw "this message's link can't be changed; left as it was" }
    if ($From.Length -ne $To.Length -or $From -notmatch '^[0-9A-Za-z-]+$' -or $To -notmatch '^[0-9A-Za-z-]+$') {
        throw "unexpected message ids; left as it was"
    }
    $fs = New-Object System.IO.FileStream ($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite,
                                           ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
    try {
        $len = $fs.Length
        $before = New-Object byte[] $len
        $got = 0
        while ($got -lt $len) { $n = $fs.Read($before, $got, $len - $got); if ($n -le 0) { break }; $got += $n }
        $skip = 0
        if ($got -ge 3 -and $before[0] -eq 0xEF -and $before[1] -eq 0xBB -and $before[2] -eq 0xBF) { $skip = 3 }
        # Only whole lines: a line still being written has no newline yet.
        $lastNl = [Array]::LastIndexOf($before, [byte]10, $got - 1)
        $end = $(if ($lastNl -ge 0) { $lastNl + 1 } else { $got })
        $text  = $script:Utf8Strict.GetString($before, $skip, $end - $skip)
        $lines = $text.Split([char]10)
        $needle = '"' + $Field + '":"' + $From + '"'
        $at = -1
        $pos = $skip                       # byte offset of the current line
        for ($i = 0; $i -lt $lines.Length; $i++) {
            $line = $lines[$i]
            $lineBytes = $script:Utf8Strict.GetByteCount($line)
            if ($line.IndexOf($Node, [StringComparison]::Ordinal) -ge 0) {
                $d = $null
                try { $d = $script:JsonReader.DeserializeObject($line) } catch { }
                if ($d -is [System.Collections.IDictionary] -and $d.ContainsKey('uuid') -and [string]$d['uuid'] -eq $Node) {
                    if ($at -ge 0) { throw "message $Node appears twice in the conversation file" }
                    $current = $null
                    if ($d.ContainsKey($Field)) { $current = [string]$d[$Field] }
                    if ($current -ne $From) { throw "message $Node isn't linked the way this run expected" }
                    # The top-level field is first on the line for parentUuid; otherwise
                    # it must be the only place this exact text appears on the line.
                    $idx = -1
                    if ($Field -eq 'parentUuid' -and $line.StartsWith('{' + $needle)) { $idx = 1 }
                    elseif ([regex]::Matches($line, [regex]::Escape($needle)).Count -eq 1) { $idx = $line.IndexOf($needle, [StringComparison]::Ordinal) }
                    if ($idx -lt 0) { throw "couldn't find the exact link to change for message $Node" }
                    $prefix = $script:Utf8Strict.GetByteCount($line.Substring(0, $idx))
                    $at = $pos + $prefix + ('"' + $Field + '":"').Length
                }
            }
            $pos += $lineBytes + 1
        }
        if ($at -lt 0) { throw "message $Node wasn't found in the conversation file" }

        # Check the bytes once more right where they'll be written, then write.
        $old = [System.Text.Encoding]::ASCII.GetBytes($From)
        $new = [System.Text.Encoding]::ASCII.GetBytes($To)
        $check = New-Object byte[] $old.Length
        $fs.Seek($at, [System.IO.SeekOrigin]::Begin) | Out-Null
        [void]$fs.Read($check, 0, $check.Length)
        for ($k = 0; $k -lt $old.Length; $k++) { if ($check[$k] -ne $old[$k]) { throw "the conversation file changed while syncing; left as it was" } }
        $fs.Seek($at, [System.IO.SeekOrigin]::Begin) | Out-Null
        $fs.Write($new, 0, $new.Length)
        $fs.Flush($true)
    } finally {
        $fs.Dispose()
    }
    Clear-ThreadCache $Path
}

# Works out, for one session's cards, which card shows the whole chat, which
# branches must be joined first so that card can show it all, and how each
# card stands (behind / split).
# The newest reply that continues on from $Leaf: Claude updates a chat card's
# last message only when a reply finishes, so a reply cut short (Claude closed
# mid-turn, an account switched before the card caught up) can be in the
# conversation file with no card pointing at it yet. Side threads (subagents)
# don't count. $Leaf itself if nothing newer continues from it.
function Get-ThreadTip($Kids, $Meta, [string]$Leaf) {
    return [ClaudeAccounts.ThreadScanner]::Tip($Kids, $Meta, $Leaf)
}

# The conversation file that holds the end of a card's chat.
function Get-EndFile($Files, $Card) {
    foreach ($f in $Files) { if ($f.Links.ContainsKey($Card.Eff)) { return $f.Cli } }
    return $Card.LeafCli
}

# $true if $Old is only what the chat looked like before $Newer moved on to
# another conversation file (say, after a rewind) and nothing was added since.
function Test-Replaced($Files, $Meta, $Old, $Newer) {
    if ($Newer.Left.Count -eq 0) { return $false }
    $m = [string]$Meta[$Old.Eff]
    if ($m.Length -le 2) { return $false }
    try { $at = [DateTimeOffset]::Parse($m.Substring(2), [System.Globalization.CultureInfo]::InvariantCulture).ToUnixTimeMilliseconds() } catch { return $false }
    foreach ($f in $Files) {
        if ($f.Links.ContainsKey($Old.Eff) -and $Newer.Left.ContainsKey($f.Cli) -and $at -le $Newer.Left[$f.Cli]) { return $true }
    }
    return $false
}

# What card $Mine should be brought up to: the card to take, the last message
# to show and the file holding it. $null if it already shows all it can.
function Get-CardUpdate($Res, $Mine) {
    if (-not $Res.Problem) {
        $sameFile = ($Mine.File.FullName -eq $Res.Best.File.FullName)
        if (($Res.Tip -and $Res.Tip -ne $Mine.Leaf) -or (-not $sameFile -and $Res.Best.Progress -gt $Mine.Progress)) {
            return [pscustomobject]@{ From = $Res.Best; Leaf = $Res.Tip; LeafCli = $Res.TipCli }
        }
        return $null
    }
    # Versions that can't be joined: still bring it to the end of its own one.
    if (-not $Mine.Leaf) { return $null }
    for ($i = $Res.Ends.Count - 1; $i -ge 0; $i--) {
        $e = $Res.Ends[$i]
        if (-not (Test-Follows $Res.All $Mine.Leaf $e.Eff)) { continue }
        if ($e.Eff -eq $Mine.Leaf) { return $null }
        return [pscustomobject]@{ From = $e; Leaf = $e.Eff; LeafCli = (Get-EndFile $Res.Files $e) }
    }
    return $null
}

function Resolve-Session($Cards) {
    $newest = $null
    foreach ($c in $Cards) { if (-not $newest -or (Test-CardNewer $c $newest)) { $newest = $c } }
    $result = [pscustomobject]@{
        Best        = $newest
        Joins       = (New-Object System.Collections.Generic.List[object])
        Problem     = $null
        SplitLeaves = @{}
        All         = @{}        # message -> the one it follows, after the joins
        Tip         = $null      # the last message every account should show
        TipCli      = $null      # the conversation file that holds it
        Ends        = @()        # one card per version, oldest first
        Files       = $null
    }
    foreach ($c in $Cards) { $c | Add-Member -NotePropertyName Eff -NotePropertyValue $c.Leaf -Force }

    # Load the conversation files involved (working copies of their links).
    $files = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($c in $Cards) {
        if (-not $c.Leaf) { continue }
        foreach ($cli in @($c.LeafCli, $c.CliSessionId)) {
            if (-not $cli -or $seen.ContainsKey($cli)) { continue }
            $seen[$cli] = 1
            $t = Get-TranscriptLinks $cli
            # Links are copied only if a join has to change them (below).
            if ($t) { $files.Add([pscustomobject]@{ Path = $t.Path; Cli = $t.Cli; Links = $t.Links; Fields = $t.Fields; Meta = $t.Meta; Copied = $false }) }
        }
    }
    if ($files.Count -eq 0) { $result.Tip = $newest.Leaf; $result.TipCli = $newest.LeafCli; return $result }
    if ($files.Count -eq 1) {
        $all = $files[0].Links.Clone(); $meta = $files[0].Meta
    } else {
        $all = [ClaudeAccounts.ThreadScanner]::Merge(@($files | ForEach-Object { $_.Links }))
        $meta = [ClaudeAccounts.ThreadScanner]::Merge(@($files | ForEach-Object { $_.Meta }))
    }
    $kids = [ClaudeAccounts.ThreadScanner]::Children($all)
    $result.All = $all

    # Where each card's chat really ends: its last message, or a newer reply after it.
    foreach ($c in $Cards) {
        if ($c.Leaf -and $all.ContainsKey($c.Leaf)) { $c.Eff = Get-ThreadTip $kids $meta $c.Leaf }
    }

    # One card per distinct end.
    $byLeaf = @{}
    foreach ($c in $Cards) {
        if (-not $c.Eff) { continue }
        # At the same end, a card on an account's list goes before one that isn't
        # (which no sync updates, so it could look different forever).
        $was = $byLeaf[$c.Eff]
        if (-not $was -or ($c.Shown -and -not $was.Shown) -or ($c.Shown -eq $was.Shown -and (Test-CardNewer $c $was))) { $byLeaf[$c.Eff] = $c }
    }

    # An end that's in no conversation file has nothing left to show. Oldest first.
    $stampOf = { $m = [string]$meta[$_.Eff]; if ($m.Length -gt 2) { $m.Substring(2) } else { '' } }
    $ordered = @($byLeaf.Values | Where-Object { $all.ContainsKey($_.Eff) } |
                 Sort-Object -Property @{ Expression = $stampOf }, Progress, @{ Expression = { $_.File.LastWriteTime } })
    if ($ordered.Count -eq 0) { $result.Tip = $newest.Leaf; $result.TipCli = $newest.LeafCli; return $result }

    $result.Ends = $ordered
    $result.Files = $files
    $past = @{}   # ends that a later version replaced
    $cur = $ordered[0]
    for ($i = 1; $i -lt $ordered.Count; $i++) {
        $next = $ordered[$i]
        if ($next.Eff -eq $cur.Eff) { continue }
        if (Test-Follows $all $cur.Eff $next.Eff) { $cur = $next; continue }   # cur was just behind
        if (Test-Follows $all $next.Eff $cur.Eff) { continue }                 # next was just behind

        $file = $null
        foreach ($f in $files) {
            if ($f.Links.ContainsKey($cur.Eff) -and $f.Links.ContainsKey($next.Eff)) { $file = $f; break }
        }
        if (-not $file) {
            if (Test-Replaced $files $meta $cur $next) { $past[$cur.Eff] = 1; $cur = $next; continue }
            if (Test-Replaced $files $meta $next $cur) { $past[$next.Eff] = 1; continue }
        }

        # Split: each account added different messages after a shared point.
        $result.SplitLeaves[$cur.Eff] = 1
        $result.SplitLeaves[$next.Eff] = 1
        if (-not $file) { $result.Problem = 'its two versions are in different conversation files'; return $result }

        $onCur = @{}
        $x = $cur.Eff; $steps = 0
        while ($x -and $steps -lt 1000000) { $onCur[$x] = 1; $x = $file.Links[$x]; $steps++ }
        $first = $null
        $x = $next.Eff; $steps = 0
        while ($x -and -not $onCur.ContainsKey($x) -and $steps -lt 1000000) { $first = $x; $x = $file.Links[$x]; $steps++ }
        if (-not $x -or -not $first) { $result.Problem = 'its two versions share no starting point'; return $result }

        # Link the first message of the newer branch on after the end of the
        # older one. Every message of both branches stays in the thread.
        $result.Joins.Add([pscustomobject]@{
            Path  = $file.Path
            Node  = $first
            Field = $file.Fields[$first]
            Old   = $x
            New   = $cur.Eff
        })
        if (-not $file.Copied) { $file.Links = $file.Links.Clone(); $file.Copied = $true }   # never change the cached copy
        $file.Links[$first] = $cur.Eff
        $all[$first] = $cur.Eff
        $cur = $next
    }
    $result.Best = $cur
    $result.Tip = $cur.Eff
    $result.TipCli = Get-EndFile $files $cur
    # Safety: every card's own last message must be on the thread that ends at
    # the tip, or on a version that was replaced. Otherwise pointing cards at
    # the tip could hide messages.
    foreach ($c in $Cards) {
        if ($c.Leaf -and $all.ContainsKey($c.Leaf) -and -not $past.ContainsKey($c.Eff) -and -not (Test-Follows $all $c.Leaf $result.Tip)) {
            $result.Problem = 'its versions could not be lined up safely'
            return $result
        }
    }
    return $result
}

function Group-SessionCards($Accounts) {
    $groups = @{}
    foreach ($a in $Accounts) {
        foreach ($card in $a.Cards) {
            $key = $card.SessionId.ToLowerInvariant()
            if (-not $groups.ContainsKey($key)) { $groups[$key] = New-Object System.Collections.Generic.List[object] }
            $groups[$key].Add($card)
        }
    }
    return $groups
}

# What to do, per session, so the destination accounts show every message.
# An account that deleted a chat doesn't get it back unless $Decided says so (chat key
# -> 'restore', 'copy' if it was picked to be copied there, or 'delete' to delete it
# everywhere); the other accounts still get it, unless the chat was dismissed.
function Build-Plan($FromAccounts, $ToAccounts, [hashtable]$Decided) {
    if ($null -eq $script:transcriptPaths) { Update-TranscriptIndex }
    $entries = New-Object System.Collections.Generic.List[object]
    $involved = @{}
    foreach ($a in $FromAccounts) { $involved[$a.Name] = $a }
    foreach ($a in $ToAccounts)   { $involved[$a.Name] = $a }
    $fromNames = @{}
    foreach ($a in $FromAccounts) { $fromNames[$a.Name] = 1 }
    $groups = Group-SessionCards $involved.Values
    $script:skippedDeleted = 0
    $dismissed = Read-DismissedChats

    foreach ($key in $groups.Keys) {
        $cards = $groups[$key]
        $deletedIn = @($involved.Values | Where-Object { $_.Deleted.ContainsKey($key) })
        $choice = $null
        if ($Decided -and $Decided.ContainsKey($key)) { $choice = $Decided[$key] }
        $put = $choice -in 'restore', 'copy'
        $stays = -not $put -and $dismissed.Contains($key)

        if ($choice -eq 'delete') {
            # Take it off every account's chat list, the way Claude's own Delete
            # does. The conversation file itself stays where it is.
            $actions = New-Object System.Collections.Generic.List[object]
            $title = $null
            foreach ($c in $cards) {
                if (-not $title -and -not $c.DeletedHere) { $title = $c.Title }
                $marker = Join-Path $c.File.DirectoryName ('deleted_' + $c.File.BaseName.Substring(6))
                $actions.Add([pscustomobject]@{ Kind = 'Remove'; Account = $c.Account; Dest = $c.File.FullName; Marker = $marker })
            }
            if (-not $title) { $title = $cards[0].Title }
            if ($actions.Count) {
                $entries.Add([pscustomobject]@{ Key = $key; Title = $title; Progress = 0; Tag = 'delete everywhere'
                                                Joins = (New-Object System.Collections.Generic.List[object]); Actions = $actions; Problem = $null })
            }
            continue
        }
        if ($deletedIn.Count -and -not $put) {
            # Deleted in one account, still in another: that one waits for the
            # user to choose, the others are kept the same.
            $cards = @($cards | Where-Object { -not $_.DeletedHere })
            if ($cards.Count -eq 0) { continue }
            if (-not $stays) { $script:skippedDeleted++ }
        }

        if (-not @($cards | Where-Object { $fromNames.ContainsKey($_.Account) }).Count) { continue }

        $res  = Resolve-Session $cards
        $best = $res.Best
        $bestMissing = $script:checkTranscripts -and -not $script:transcriptPaths.ContainsKey($best.CliSessionId)
        $actions = New-Object System.Collections.Generic.List[object]

        foreach ($dest in $ToAccounts) {
            if (-not $put -and $dest.Deleted.ContainsKey($key)) { continue }
            $mine = $null
            foreach ($c in $cards) {
                if ($c.Account -eq $dest.Name -and $c.Shown -and (-not $mine -or (Test-CardNewer $c $mine))) { $mine = $c }
            }

            if ($mine) {
                # Already listed: refresh it if it stops short of the full thread,
                # even the card the newest copy came from, when its chat went on
                # past its last message.
                if ($bestMissing) { continue }
                $up = Get-CardUpdate $res $mine
                if (-not $up) { continue }
                $actions.Add([pscustomobject]@{
                    Kind    = 'Update'
                    Account = $dest.Name
                    Source  = $up.From.File.FullName
                    Dest    = $mine.File.FullName
                    Leaf    = $up.Leaf
                    LeafCli = $up.LeafCli
                })
                continue
            }

            if ($stays -or $dest.Clis.Contains($best.CliSessionId)) { continue }
            if ($bestMissing) { $script:skippedMissing++; continue }
            # The organization the destination has open; if unknown, the same one as
            # the source if the destination has it, otherwise its most recently used.
            $destOrg = $best.OrgName
            if ($dest.Active) { $destOrg = $dest.Active }
            elseif ($dest.Orgs.Count -gt 0 -and -not ($dest.Orgs | Where-Object { $_.Name -eq $best.OrgName })) {
                $destOrg = $dest.Orgs[0].Name
            }
            $destPath = Join-Path (Join-Path $dest.Path $destOrg) $best.File.Name
            if ((Test-File $destPath) -and -not (Test-CardDamaged $destPath)) { continue }
            $actions.Add([pscustomobject]@{
                Kind    = 'Add'
                Account = $dest.Name
                Source  = $best.File.FullName
                Dest    = $destPath
                Leaf    = $res.Tip
                LeafCli = $res.TipCli
            })
        }

        # Bringing it back: take away the deleted marks first.
        if ($put) {
            $i = 0
            foreach ($a in $involved.Values) {
                $mk = $a.Markers[$key]
                if ($mk) { $actions.Insert($i, [pscustomobject]@{ Kind = 'Unmark'; Account = $a.Name; Dest = $mk.Path }); $i++ }
            }
        }

        $joins = $res.Joins
        if ($bestMissing) { $joins = New-Object System.Collections.Generic.List[object] }
        if ($actions.Count -eq 0 -and $joins.Count -eq 0 -and -not $res.Problem) { continue }

        $tag = 'new'
        if ($choice -eq 'restore') { $tag = 'bring back' }
        elseif ($choice -eq 'copy') { $tag = 'copy' }
        elseif ($joins.Count -gt 0) { $tag = 'continued in both accounts: will be joined' }
        elseif (@($actions | Where-Object { $_.Kind -eq 'Update' }).Count) { $tag = 'has newer messages' }
        $entries.Add([pscustomobject]@{
            Key      = $key
            Title    = $best.Title
            Progress = $best.Progress
            Tag      = $tag
            Joins    = $joins
            Actions  = $actions
            Problem  = $res.Problem
        })
    }
    return ,@($entries | Sort-Object Progress -Descending)
}

# Every chat with how it stands in each account, for the window's table.
# Status per account: ok, behind, missing, split (will be joined), stuck
# (split but can't be joined), gone (conversation file deleted).
function Get-ChatOverview($Accounts) {
    if ($null -eq $script:transcriptPaths) { Update-TranscriptIndex }
    $rows = New-Object System.Collections.Generic.List[object]
    $groups = Group-SessionCards $Accounts
    foreach ($key in $groups.Keys) {
        # Only copies that weren't deleted count; a chat deleted wherever it is, is gone.
        $cards = @($groups[$key] | Where-Object { -not $_.DeletedHere })
        if ($cards.Count -eq 0) { continue }
        $res  = Resolve-Session $cards
        $best = $res.Best
        $gone = $script:checkTranscripts -and -not $script:transcriptPaths.ContainsKey($best.CliSessionId)
        $status = @{}
        $reach = @{}       # per account: last message it shows, and how far it got
        $deletedAt = @{}   # per account that deleted it: when
        foreach ($a in $Accounts) {
            if ($a.Deleted.ContainsKey($key)) {
                $status[$a.Name] = 'deleted'
                $deletedAt[$a.Name] = $a.Deleted[$key].At
                continue
            }
            $mine = $null
            foreach ($c in $cards) {
                if ($c.Account -eq $a.Name -and $c.Shown -and (-not $mine -or (Test-CardNewer $c $mine))) { $mine = $c }
            }
            if ($mine) { $reach[$a.Name] = [pscustomobject]@{ Leaf = $mine.Eff; Progress = $mine.Progress } }
            if (-not $mine) {
                if ($gone -or $a.Clis.Contains($best.CliSessionId)) { $status[$a.Name] = 'gone' } else { $status[$a.Name] = 'missing' }
                continue
            }
            $behind = -not $gone -and (Get-CardUpdate $res $mine)
            if ($mine.Eff -and $res.SplitLeaves.ContainsKey($mine.Eff)) {
                if ($res.Problem -and -not $behind) { $status[$a.Name] = 'stuck' } else { $status[$a.Name] = 'split' }
                continue
            }
            if ($behind) { $status[$a.Name] = 'behind' } else { $status[$a.Name] = 'ok' }
        }
        $rows.Add([pscustomobject]@{
            Key      = $key
            Title    = $best.Title
            Folder   = $best.Folder
            Progress = $best.Progress
            Gone     = $gone
            Status   = $status
            Reach    = $reach
            DeletedAt = $deletedAt
        })
    }
    return ,@($rows | Sort-Object Progress -Descending)
}

# ===========================================================================
# Running a sync plan, and undoing the last one
# ===========================================================================

# $Say is called with (message, color) for each line worth showing.
function Invoke-SyncPlan($Plan, [scriptblock]$Say) {
    if (-not $Say) { $Say = { param($m, $c) } }
    $open = Test-ClaudeDesktopRunning
    if ($open -and -not (Test-PlanFineWhileOpen $Plan)) { throw "Claude Desktop is running. Quit it first." }
    $lock = Enter-SyncLock
    try { return (Invoke-SyncPlanLocked $Plan $Say $open) } finally { $lock.Dispose() }
}

# Claude keeps the chat list of the account it's signed in to in memory and
# writes it back, so that account's files only change while Claude is closed.
# It doesn't use the other accounts' files, so deleting a chat from those is fine
# while it's open. (Adding or updating isn't: that reads chats Claude may be writing.)
function Test-PlanFineWhileOpen($Plan) {
    $here = $null
    try { $here = Get-SignedInAccountId } catch { }
    if (-not $here) { return $false }
    foreach ($e in $Plan) {
        if ($e.Joins.Count -gt 0 -or -not $e.Actions.Count) { return $false }
        foreach ($a in $e.Actions) { if ($a.Kind -ne 'Remove' -or $a.Account -eq $here) { return $false } }
    }
    return $true
}

# $true if the account Claude is signed in to has a file for this chat (also when
# that can't be told), so Claude has to close before the chat is deleted.
function Test-ChatInOpenAccount([string]$Key) {
    $here = $null
    try { $here = Get-SignedInAccountId } catch { }
    if (-not $here) { return $true }
    $dir = Join-Path $script:SyncRoot $here
    if (-not (Test-Path -LiteralPath $dir)) { return $false }
    foreach ($org in @(Get-ChildItem -LiteralPath $dir -Directory)) {
        if (Test-Path -LiteralPath (Join-Path $org.FullName "$Key.json")) { return $true }
    }
    return $false
}

# Only one sync or undo at a time, even from two windows or the command line.
function Enter-SyncLock {
    $path = Join-Path $script:AppDir 'claude-accounts-sync.lock'
    for ($i = 0; $i -lt 40; $i++) {
        try {
            return (New-Object System.IO.FileStream ($path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite,
                                                      [System.IO.FileShare]::None, 1, [System.IO.FileOptions]::DeleteOnClose))
        } catch [System.IO.IOException] { Start-Sleep -Milliseconds 250 }
    }
    throw "another sync is already running. Try again when it has finished."
}

function Invoke-SyncPlanLocked($Plan, [scriptblock]$Say, [bool]$ClaudeOpen) {
    $r = [pscustomobject]@{ Joined = 0; Added = 0; Updated = 0; Failed = 0; Backup = $null; BroughtBack = 0; Removed = 0; ChatsBack = 0; ChatsDeleted = 0 }
    # Nothing to do: leave the last sync's undo record alone.
    $work = @($Plan | Where-Object { $_.Joins.Count -gt 0 -or $_.Actions.Count -gt 0 })
    if ($work.Count -eq 0) { return $r }

    # Files a sync that was cut short left half written.
    try { foreach ($f in [System.IO.Directory]::GetFiles((Get-LongPath $script:SyncRoot), '~clodhopper-*.tmp', 'AllDirectories')) { Remove-File $f } } catch { }

    $stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backup = Join-Path $script:AppDir ("claude-code-sessions_backup_" + $stamp)
    # Two syncs in the same second get separate backups.
    $n = 2
    while (Test-Path -LiteralPath $backup) {
        $backup = Join-Path $script:AppDir ("claude-code-sessions_backup_{0}_{1}" -f $stamp, $n)
        $n++
    }
    try {
        if ($ClaudeOpen) {
            # Claude may be writing in its own account's folder: back up only the ones that change.
            foreach ($id in @($work | ForEach-Object { $_.Actions } | ForEach-Object { $_.Account } | Sort-Object -Unique)) {
                Copy-Folder (Join-Path $script:SyncRoot $id) (Join-Path $backup $id)
            }
        } else { Copy-Folder $script:SyncRoot $backup }
    } catch {
        $e = $_.Exception
        while ($e.InnerException) { $e = $e.InnerException }
        try { Remove-Folder $backup } catch { }      # half a backup is no backup
        throw "Couldn't make a backup first, so nothing was changed. $($e.Message)"
    }
    $r.Backup = $backup
    & $Say "Backup saved: $backup" 'DarkGray'
    # Keep the 10 most recent backups. The one just made and the one the last sync's
    # undo needs always stay (with a PC clock that was wrong, they may not look recent).
    $keep = @{ (Split-Path -Leaf $backup) = 1 }
    foreach ($line in (Get-UndoLines)) { if ($line -match '\\(claude-code-sessions_backup_[^\\]+)\\') { $keep[$Matches[1]] = 1 } }
    $old = @(Get-ChildItem -LiteralPath $script:AppDir -Directory -Filter 'claude-code-sessions_backup_*' |
             Sort-Object @{ Expression = { $_.FullName -ne $backup } }, @{ Expression = 'Name'; Descending = $true } | Select-Object -Skip 10)
    foreach ($d in $old) { if (-not $keep.ContainsKey($d.Name)) { try { Remove-Folder $d.FullName } catch { } } }

    $backedUp = @{}
    $record = [pscustomobject]@{ Stream = $null; Broken = $null; Changed = $false }
    try {
    foreach ($entry in $Plan) {
        # One chat that can't be synced doesn't stop the others.
        $failed = $false
        $joinOk = $true
        foreach ($j in $entry.Joins) {
            try {
                if (-not $backedUp.ContainsKey($j.Path)) {
                    $tdir = Join-Path $backup 'conversations'
                    if (-not (Test-Path -LiteralPath $tdir)) { New-Item -ItemType Directory -Path $tdir | Out-Null }
                    $tname = (Split-Path -Leaf (Split-Path -Parent $j.Path)) + '__' + (Split-Path -Leaf $j.Path)
                    Copy-File $j.Path (Join-Path $tdir $tname)
                    $backedUp[$j.Path] = 1
                }
                # The file's size (joining doesn't change it): if it has grown by undo
                # time, the chat was used since, and undo leaves it joined.
                $size = (New-Object System.IO.FileInfo (Get-LongPath $j.Path)).Length
                Add-UndoLine $record ("JOINED`t{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $j.Path, $j.Node, $j.Field, $j.Old, $j.New, $size)
                Set-TranscriptLink $j.Path $j.Node $j.Field $j.Old $j.New
                $record.Changed = $true
            } catch {
                & $Say ("Couldn't join '{0}': {1}. Each account keeps its own messages for it." -f $entry.Title, $_.Exception.Message) 'Yellow'
                try { if ((Get-LinkNow $j.Path $j.Node) -eq $j.New) { $record.Changed = $true } } catch { }
                $joinOk = $false
                $failed = $true
                break
            }
        }
        if ($entry.Joins.Count -gt 0 -and $joinOk) { $r.Joined++ }

        foreach ($item in $entry.Actions) {
            # Pointing a card at a thread that wasn't joined would hide messages.
            if (-not $joinOk -and $item.Kind -in 'Update', 'Add') { continue }
            # The backup taken above holds what was here, for undo.
            $orig = Join-Path $backup $item.Dest.Substring($script:SyncRoot.Length).TrimStart('\')
            Save-FileToDisk $orig
            try {
                if ($item.Kind -eq 'Unmark') {
                    if (Test-File $item.Dest) {
                        Add-UndoLine $record "UNMARKED`t$($item.Dest)`t$orig"
                        Remove-File $item.Dest
                        $record.Changed = $true
                    }
                    $r.BroughtBack++
                } elseif ($item.Kind -eq 'Remove') {
                    if (-not (Test-File $orig)) { throw "its backup is missing, so it wasn't deleted" }
                    if (-not (Test-File $item.Marker)) {
                        $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
                        Add-UndoLine $record "MARKED`t$($item.Marker)"
                        Write-WholeFile $item.Marker ($script:Utf8NoBom.GetBytes([string]$now))
                        $record.Changed = $true
                    }
                    Add-UndoLine $record "REMOVED`t$($item.Dest)`t$orig"
                    Remove-File $item.Dest
                    $record.Changed = $true
                    $r.Removed++
                } elseif ($item.Kind -eq 'Update') {
                    $bytes = $script:Utf8NoBom.GetBytes((Get-RefreshedCardText $item.Source $item.Dest $item.Leaf $item.LeafCli))
                    Add-UndoLine $record "UPDATED`t$($item.Dest)`t$orig`t$(Get-Fingerprint $bytes)"
                    Write-WholeFile $item.Dest $bytes
                    $record.Changed = $true
                    $r.Updated++
                } else {
                    # A damaged card (Claude can't read it either) is replaced; undo puts it back.
                    $damaged = Test-File $item.Dest
                    if ($damaged -and -not (Test-CardDamaged $item.Dest)) { throw 'it appeared in that account while syncing' }
                    $destDir = Split-Path -Parent $item.Dest
                    if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force -ErrorAction Stop | Out-Null }
                    $written = $null
                    if ($item.Leaf -and (Get-CardInfo (New-Object System.IO.FileInfo $item.Source)).Leaf -ne $item.Leaf) {
                        # The chat went on past the source card's last message: point the new card at the end.
                        $bytes = $script:Utf8NoBom.GetBytes((Get-RefreshedCardText $item.Source $null $item.Leaf $item.LeafCli))
                    } else {
                        $bytes = [System.IO.File]::ReadAllBytes((Get-LongPath $item.Source))
                        $written = [System.IO.File]::GetLastWriteTimeUtc((Get-LongPath $item.Source))
                    }
                    $print = Get-Fingerprint $bytes
                    Add-UndoLine $record $(if ($damaged) { "UPDATED`t$($item.Dest)`t$orig`t$print" } else { "ADDED`t$($item.Dest)`t$print" })
                    Write-WholeFile $item.Dest $bytes $written
                    $record.Changed = $true
                    $r.Added++
                }
            } catch {
                & $Say ("Couldn't sync '{0}': {1}" -f $entry.Title, $_.Exception.Message) 'Yellow'
                $failed = $true
                if ($item.Kind -in 'Unmark', 'Remove') { break }
            }
        }
        if ($failed) { $r.Failed++; continue }
        if (@($entry.Actions | Where-Object { $_.Kind -eq 'Unmark' }).Count -and $entry.Tag -ne 'copy') { $r.ChatsBack++ }
        if (@($entry.Actions | Where-Object { $_.Kind -eq 'Remove' }).Count) { $r.ChatsDeleted++ }
    }
    } finally { Close-UndoRecord $record }
    return $r
}

# ---- The undo record ----
# One line per change. Each is on the disk before its change is made, so a sync
# that's cut short (the PC turned off) can be undone as well; undo skips a change
# that wasn't made after all. The record of the sync before is kept as ".prev"
# until this one has changed something.
function Add-UndoLine($Record, [string]$Line) {
    if ($Record.Broken) { throw $Record.Broken }
    try {
        if (-not $Record.Stream) {
            if (Test-File $script:ManifestPath) {
                Remove-File "$script:ManifestPath.prev"
                [System.IO.File]::Move((Get-LongPath $script:ManifestPath), (Get-LongPath "$script:ManifestPath.prev"))
            }
            $Record.Stream = New-Object System.IO.FileStream ((Get-LongPath $script:ManifestPath), [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
        }
        $b = $script:Utf8NoBom.GetBytes("$Line`r`n")
        $Record.Stream.Write($b, 0, $b.Length)
        $Record.Stream.Flush($true)
    } catch {
        $Record.Broken = "the undo record couldn't be written ($($_.Exception.Message))"
        throw $Record.Broken
    }
}

function Close-UndoRecord($Record) {
    if ($Record.Stream) { try { $Record.Stream.Dispose() } catch { } }
    if ($Record.Changed) { try { Remove-File "$script:ManifestPath.prev" } catch { }; return }
    # Nothing was changed: the sync before can still be undone.
    if ($Record.Stream) { Remove-File $script:ManifestPath }
    if ((Test-File "$script:ManifestPath.prev") -and -not (Test-File $script:ManifestPath)) {
        [System.IO.File]::Move((Get-LongPath "$script:ManifestPath.prev"), (Get-LongPath $script:ManifestPath))
    }
}

# The lines of the last sync's record. (A last line without its end was cut short,
# before its change was made.)
function Get-UndoLines {
    foreach ($path in $script:ManifestPath, "$script:ManifestPath.prev") {
        if (-not (Test-File $path)) { continue }
        $fs = New-Object System.IO.FileStream ((Get-LongPath $path), [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
        try { $text = (New-Object System.IO.StreamReader ($fs, $script:Utf8NoBom)).ReadToEnd() } finally { $fs.Dispose() }
        $lines = @($text.Substring(0, $text.LastIndexOf([char]10) + 1) -split "`r?`n" | Where-Object { $_.Trim() })
        if ($lines.Count) { return ,$lines }
    }
    return ,@()
}

# A short fingerprint of a file's content, to tell later whether it changed.
function Get-Fingerprint([byte[]]$Bytes) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '') } finally { $sha.Dispose() }
}
function Get-FileFingerprint([string]$Path) { return (Get-Fingerprint ([System.IO.File]::ReadAllBytes((Get-LongPath $Path)))) }

# $true if a chat card can't be read as a card at all (empty, or cut off half way).
function Test-CardDamaged([string]$Path) {
    try { $text = [System.IO.File]::ReadAllText((Get-LongPath $Path), [System.Text.Encoding]::UTF8) } catch { return $false }   # in use, say
    try { return (-not ($script:JsonReader.DeserializeObject($text) -is [System.Collections.IDictionary])) } catch { return $true }
}

# The message that one message of a conversation file follows, as the file is now.
function Get-LinkNow([string]$Path, [string]$Node) {
    $links = @{}
    [void][ClaudeAccounts.ThreadScanner]::ScanFrom($Path, 0, $links, @{}, @{}, @{})
    return $links[$Node]
}

# The newer card's content, with the destination account's own fields kept
# ($StalePath empty: none). $Leaf: the last message to show, if it moved on.
function Get-RefreshedCardText([string]$NewerPath, [string]$StalePath, [string]$Leaf, [string]$LeafCli) {
    $newer = Read-CardJson $NewerPath
    if ($Leaf) {
        foreach ($pair in @(@('lastAssistantUuid', $Leaf), @('lastAssistantCliSessionId', $LeafCli))) {
            if (-not $pair[1]) { continue }
            $p = $newer.PSObject.Properties[$pair[0]]
            if ($p) { $p.Value = $pair[1] } else { $newer | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] }
        }
    }
    if (-not $StalePath) { return ($newer | ConvertTo-Json -Depth 100 -Compress) }
    $stale = Read-CardJson $StalePath
    foreach ($f in $script:AccountOwnFields) {
        $sp = $stale.PSObject.Properties[$f]
        $np = $newer.PSObject.Properties[$f]
        if ($sp) {
            if ($np) { $np.Value = $sp.Value }
            else { $newer | Add-Member -NotePropertyName $f -NotePropertyValue $sp.Value }
        } elseif ($np) {
            $newer.PSObject.Properties.Remove($f)
        }
    }
    return ($newer | ConvertTo-Json -Depth 100 -Compress)
}

function Test-CanUndoSync {
    try { return ((Get-UndoLines).Count -gt 0) } catch { return (Test-Path -LiteralPath $script:ManifestPath) }
}

# Reverses exactly what the last sync did, newest change first.
function Invoke-SyncUndo([scriptblock]$Say) {
    if (-not $Say) { $Say = { param($m, $c) } }
    if (Test-ClaudeDesktopRunning) { throw "Claude Desktop is running. Quit it first." }
    if (-not (Test-CanUndoSync)) { throw "Nothing to undo: no previous sync was found." }
    $lock = Enter-SyncLock
    try { return (Invoke-SyncUndoLocked $Say) } finally { $lock.Dispose() }
}

# Where a file named in the undo record is now: Claude may have moved its data
# to another folder since (newer versions do, once).
function Get-PathNow([string]$Path) {
    if ($Path.StartsWith("$script:AppDir\", [StringComparison]::OrdinalIgnoreCase)) { return $Path }
    if ($Path -match '\\(claude-code-sessions(_backup_[^\\]+)?\\.+)$' -and $Matches[1] -notmatch '\\\.\.(\\|$)') { return (Join-Path $script:AppDir $Matches[1]) }
    return $null
}

# Doing this twice is fine: what is already back as it was is skipped. So if
# something couldn't be put back, the record stays and undo can be used again.
function Invoke-SyncUndoLocked([scriptblock]$Say) {
    $lines = @(Get-UndoLines | ForEach-Object { $_ })
    [array]::Reverse($lines)
    # KeptInUse: left alone, because the chat was used since. Problems: chats that
    # couldn't be split back. Failed: files that couldn't be put back.
    $r = [pscustomobject]@{ Removed = 0; Restored = 0; Unjoined = 0; Problems = 0; KeptInUse = 0; Failed = 0 }
    $keptPaths = @{}
    foreach ($line in $lines) {
        # Lines are "ADDED<tab>card<tab>fingerprint", "UPDATED<tab>card<tab>backup<tab>fingerprint"
        # or "JOINED<tab>transcript<tab>message<tab>field<tab>old link<tab>new link<tab>size".
        # Older runs wrote fewer columns (and just the path of an added card).
        $parts = $line -split "`t"
        $kind = 'ADDED'; $p = $parts[0]
        if ($parts.Count -ge 2) { $kind = $parts[0]; $p = $parts[1] }

        if ($kind -eq 'JOINED') {
            if ($parts.Count -lt 6) { continue }
            # A card that couldn't be put back may point past the join: next time.
            if ($r.Failed -gt 0) { continue }
            try {
                if (-not $p.StartsWith("$script:ProjectsDir\", [StringComparison]::OrdinalIgnoreCase)) { throw 'its conversation file is somewhere else now' }
                if (-not (Test-File $p)) { continue }                 # deleted since
                $now = Get-LinkNow $p $parts[2]
                if ($now -eq $parts[4]) { continue }                  # it never was joined, or is split already
                # Messages added since the sync continue the joined thread; splitting
                # it again would hide some of them, so it stays joined.
                # A chat card left as it is (below) may point past the join, so its
                # chat stays joined too. (Cards are undone before their chat's joins.)
                $grown = ($parts.Count -ge 7 -and (New-Object System.IO.FileInfo (Get-LongPath $p)).Length -ne [long]$parts[6])
                if ($grown -or $now -ne $parts[5] -or $r.KeptInUse -gt 0) {
                    $r.KeptInUse++
                    continue
                }
                Set-TranscriptLink $p $parts[2] $parts[3] $parts[5] $parts[4]
                $r.Unjoined++
            } catch {
                & $Say ("Couldn't split a joined chat back ({0}). It stays joined; no messages are missing." -f $_.Exception.Message) 'Yellow'
                $r.Problems++
            }
            continue
        }

        try {
            $p = Get-PathNow $p
            if (-not $p -or -not $p.StartsWith("$script:SyncRoot\", [StringComparison]::OrdinalIgnoreCase)) { throw "it isn't in Claude's data folder" }
            # An account whose data was deleted since: leave it gone.
            $acctDir = Join-Path $script:SyncRoot (($p.Substring($script:SyncRoot.Length).TrimStart('\') -split '\\')[0])
            if (-not (Test-Path -LiteralPath $acctDir)) { continue }
            $there = Test-File $p
            $orig = $null
            if ($kind -ne 'ADDED' -and $parts.Count -ge 3) { $orig = Get-PathNow $parts[2] }

            if ($kind -eq 'ADDED' -or $kind -eq 'UPDATED') {
                if (-not $there) { continue }                         # never written, or deleted there since
                $is = Get-FileFingerprint $p
                $saved = ($orig -and (Test-File $orig))
                if ($saved -and $is -eq (Get-FileFingerprint $orig)) { continue }   # as it was already
                # A chat card that changed after the sync has been used since: putting
                # the old one back (or removing it) would hide what was said since.
                $fp = $null
                if ($kind -eq 'UPDATED' -and $parts.Count -ge 4) { $fp = $parts[3] }
                if ($kind -eq 'ADDED' -and $parts.Count -ge 3) { $fp = $parts[2] }
                if ($fp -and $is -ne $fp) {
                    $r.KeptInUse++
                    $keptPaths[$p.ToLowerInvariant()] = 1
                    continue
                }
                if ($kind -eq 'ADDED') { Remove-File $p; $r.Removed++; continue }
                if (-not $saved) { throw 'its backup is missing' }
                Restore-File $orig $p
                $r.Restored++
            } elseif ($kind -eq 'REMOVED') {
                # A chat that was deleted everywhere: put its card back.
                if ($there) { continue }
                if (-not $orig -or -not (Test-File $orig)) { throw 'its backup is missing' }
                Restore-File $orig $p
                $r.Restored++
            } elseif ($kind -eq 'MARKED') {
                if ($there) { Remove-File $p }
            } elseif ($kind -eq 'UNMARKED') {
                # A chat that was brought back: mark it deleted again, unless it's
                # been used since (its card was left as it is above).
                $card = Join-Path (Split-Path -Parent $p) ('local_' + (Split-Path -Leaf $p).Substring(8) + '.json')
                if ($there -or $keptPaths.ContainsKey($card.ToLowerInvariant())) { continue }
                if (-not $orig -or -not (Test-File $orig)) { throw 'its backup is missing' }
                Restore-File $orig $p
            }
        } catch {
            & $Say ("Couldn't put a file back ({0}): {1}" -f $_.Exception.Message, $p) 'Yellow'
            $r.Failed++
        }
    }
    if ($r.Problems -eq 0 -and $r.Failed -eq 0) {
        Remove-File $script:ManifestPath
        Remove-File "$script:ManifestPath.prev"
    }
    return $r
}

# ===========================================================================
# Switching the signed-in account (Claude Desktop must be closed)
# ===========================================================================

function Read-ClaudeConfig {
    $path = Join-Path $script:AppDir 'config.json'
    $cfg = $null
    if (Test-Path -LiteralPath $path) { $cfg = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json }
    if ($null -eq $cfg) { return [pscustomobject]@{} }      # no file, or an empty one
    return $cfg
}

function Write-ClaudeConfig($Config) {
    Write-WholeFile (Join-Path $script:AppDir 'config.json') ($script:Utf8NoBom.GetBytes(($Config | ConvertTo-Json -Depth 100)))
}

# The account Claude Desktop is signed in to right now, or $null if none.
function Get-SignedInAccountId {
    $cfg = Read-ClaudeConfig
    $hasToken = $cfg.PSObject.Properties['oauth:tokenCache'] -or $cfg.PSObject.Properties['oauth:tokenCacheV2']
    if (-not $hasToken) { return $null }
    $id = [string]$cfg.lastKnownAccountUuid
    if ([string]::IsNullOrWhiteSpace($id)) { return $null }
    return $id
}

# Account ids with a saved sign-in, and when each was saved.
function Get-SavedLogins {
    $saved = @{}
    if (-not (Test-Path -LiteralPath $script:LoginStore)) { return $saved }
    foreach ($d in @(Get-ChildItem -LiteralPath $script:LoginStore -Directory)) {
        if ($d.Name -match '\.(saving|old)$') { continue }
        $login = Join-Path $d.FullName 'login.json'
        if (-not (Test-Path -LiteralPath $login)) { continue }
        $saved[$d.Name] = [pscustomobject]@{ Id = $d.Name; SavedAt = (Get-Item -LiteralPath $login).LastWriteTime }
    }
    return $saved
}

# If saving a sign-in was cut short (PC turned off half way), its previous copy
# is still there as "<id>.old": use it again.
function Repair-SavedLogins {
    if (-not (Test-Path -LiteralPath $script:LoginStore)) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $script:LoginStore -Directory -Filter '*.old' -ErrorAction SilentlyContinue)) {
        $name = $d.Name.Substring(0, $d.Name.Length - 4)
        if (Test-Path -LiteralPath (Join-Path $script:LoginStore $name)) { continue }
        try { Rename-Item -LiteralPath $d.FullName -NewName $name -ErrorAction Stop } catch { }
    }
}

# The same for everything in a folder.
function Save-FolderToDisk([string]$Path) {
    foreach ($f in @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)) { Save-FileToDisk $f.FullName }
}

# Copies the current sign-in aside under its account id. Returns the id, or
# $null if Claude Desktop isn't signed in.
function Save-CurrentLogin {
    $ErrorActionPreference = 'Stop'   # never report a half-made copy as saved
    if (Test-ClaudeDesktopRunning) { throw "Claude Desktop is running. Quit it first." }
    $id = Get-SignedInAccountId
    if (-not $id) { return $null }
    if ($id -notmatch '^[0-9a-fA-F-]{36}$') { throw "Unexpected account id in Claude's settings; nothing was changed." }

    $dest = Join-Path $script:LoginStore $id
    $tmp  = "$dest.saving"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    New-Item -ItemType Directory -Path (Join-Path $tmp 'Network') -Force | Out-Null

    foreach ($part in $script:LoginDirs + $script:LoginFiles) {
        $src = Join-Path $script:AppDir $part
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $tmp $part) -Recurse }
    }
    # A part that isn't there now but was saved before is kept: a switch that was cut
    # short (the PC turned off) can have taken it away, and then this is the only copy.
    # The cookies' journal belongs with its own cookies file, never with another one.
    foreach ($part in $script:LoginDirs + 'Network\Cookies') {
        $had = Join-Path $dest $part
        if ((Test-Path -LiteralPath (Join-Path $tmp $part)) -or -not (Test-Path -LiteralPath $had)) { continue }
        Copy-Item -LiteralPath $had -Destination (Join-Path $tmp $part) -Recurse
        if ($part -eq 'Network\Cookies') {
            $journal = Join-Path $tmp "$part-journal"
            if (Test-Path -LiteralPath $journal) { Remove-Item -LiteralPath $journal -Force }
            if (Test-Path -LiteralPath "$had-journal") { Copy-Item -LiteralPath "$had-journal" -Destination $journal }
        }
    }
    $cfg = Read-ClaudeConfig
    $sub = [ordered]@{}
    foreach ($k in $script:LoginConfigKeys) {
        $p = $cfg.PSObject.Properties[$k]
        if ($p) { $sub[$k] = $p.Value }
    }
    [System.IO.File]::WriteAllText((Join-Path $tmp 'login.json'), ($sub | ConvertTo-Json -Depth 20), $script:Utf8NoBom)
    Save-FolderToDisk $tmp

    $old = "$dest.old"
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    if (Test-Path -LiteralPath $dest) { Rename-Item -LiteralPath $dest -NewName (Split-Path -Leaf $old) }
    Rename-Item -LiteralPath $tmp -NewName (Split-Path -Leaf $dest)
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    return $id
}

# Saves the current sign-in, or throws if there is one that can't be saved
# (so it's never removed without a copy).
function Save-CurrentLoginOrRefuse {
    $cfg = Read-ClaudeConfig
    $hasToken = $cfg.PSObject.Properties['oauth:tokenCache'] -or $cfg.PSObject.Properties['oauth:tokenCacheV2']
    $id = Save-CurrentLogin
    if ($hasToken -and -not $id) {
        throw "Couldn't tell which account Claude is signed in to, so its sign-in can't be saved. Nothing was changed."
    }
    return $id
}

# Takes Claude Desktop's sign-in files out of its data folder (after they've
# been saved). Claude then shows its sign-in screen. Nothing is signed out.
# Its settings go first: if this is cut short, Claude counts as signed out, so what
# is left here can't be taken for a whole sign-in and saved over the good copy.
function Remove-ActiveLogin {
    $ErrorActionPreference = 'Stop'
    if (Test-ClaudeDesktopRunning) { throw "Claude Desktop is running. Quit it first." }
    $cfgPath = Join-Path $script:AppDir 'config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        if (-not (Test-Path -LiteralPath $script:LoginStore)) { New-Item -ItemType Directory -Path $script:LoginStore -Force | Out-Null }
        Copy-Item -LiteralPath $cfgPath -Destination (Join-Path $script:LoginStore 'config.json.before-switch') -Force
    }
    $cfg = Read-ClaudeConfig
    foreach ($k in $script:LoginConfigKeys) { $cfg.PSObject.Properties.Remove($k) }
    Write-ClaudeConfig $cfg
    foreach ($part in $script:LoginDirs + $script:LoginFiles) {
        $p = Join-Path $script:AppDir $part
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
    }
}

# Signs Claude Desktop in to a saved account: saves the current sign-in
# first, then puts the saved one in place.
function Switch-ClaudeLogin([string]$AccountId) {
    if (Test-ClaudeDesktopRunning) { throw "Claude Desktop is running. Quit it first." }
    $src = Join-Path $script:LoginStore $AccountId
    $loginJson = Join-Path $src 'login.json'
    if (-not (Test-Path -LiteralPath $loginJson)) { throw "No saved sign-in for this account yet." }
    $saved = Get-Content -LiteralPath $loginJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not ($saved.PSObject.Properties['oauth:tokenCache'] -or $saved.PSObject.Properties['oauth:tokenCacheV2'])) {
        throw "The saved sign-in for this account is incomplete. Use 'Add account' to sign in to it once more."
    }

    $previous = Save-CurrentLoginOrRefuse
    try {
        Remove-ActiveLogin
        Restore-SavedLogin $AccountId
    } catch {
        # Half way is no sign-in at all: go back to the account that was signed in.
        $why = $_.Exception.Message
        if ($previous) {
            try { Restore-SavedLogin $previous }
            catch { throw "$why Claude may show its sign-in screen; the sign-in of the account you had open is still saved here." }
            throw "$why You're still signed in to the same account as before."
        }
        throw $why
    }
}

# Takes the sign-in out so Claude shows its sign-in screen (the current one is
# saved first). If that fails part way, everything is put back.
function Clear-ClaudeLogin {
    $previous = Save-CurrentLoginOrRefuse
    try { Remove-ActiveLogin }
    catch {
        $why = $_.Exception.Message
        if ($previous) { try { Restore-SavedLogin $previous } catch { } }
        throw $why
    }
}

# Puts a saved account's sign-in files into Claude's data folder.
function Restore-SavedLogin([string]$AccountId) {
    $ErrorActionPreference = 'Stop'
    $src = Join-Path $script:LoginStore $AccountId
    $saved = Get-Content -LiteralPath (Join-Path $src 'login.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $failed = $null   # one file in use doesn't stop the rest from being put back
    foreach ($dir in $script:LoginDirs) {
        $from = Join-Path $src $dir
        $to = Join-Path $script:AppDir $dir
        if (-not (Test-Path -LiteralPath $from)) { continue }
        try {
            if (Test-Path -LiteralPath $to) { Remove-Item -LiteralPath $to -Recurse -Force }   # else the copy would land inside it
            Copy-Item -LiteralPath $from -Destination $to -Recurse
            Save-FolderToDisk $to
        } catch { if (-not $failed) { $failed = $_.Exception.Message } }
    }
    foreach ($file in $script:LoginFiles) {
        $from = Join-Path $src $file
        if (-not (Test-Path -LiteralPath $from)) { continue }
        $to = Join-Path $script:AppDir $file
        $toDir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $toDir)) { New-Item -ItemType Directory -Path $toDir -Force | Out-Null }
        try { Copy-Item -LiteralPath $from -Destination $to -Force; Save-FileToDisk $to } catch { if (-not $failed) { $failed = $_.Exception.Message } }
    }
    $cfg = Read-ClaudeConfig
    foreach ($p in $saved.PSObject.Properties) {
        if ($cfg.PSObject.Properties[$p.Name]) { $cfg.PSObject.Properties[$p.Name].Value = $p.Value }
        else { $cfg | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value }
    }
    Write-ClaudeConfig $cfg
    if ($failed) { throw $failed }
}

# Forgets a saved sign-in (doesn't touch Claude Desktop's current one).
function Remove-SavedLogin([string]$AccountId) {
    if ($AccountId -notmatch '^[0-9a-fA-F-]{36}$') { return }
    $p = Join-Path $script:LoginStore $AccountId
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
}
