# Telling Claude Desktop from Claude Code, finding Claude's data folder, and
# remembering which accounts were removed.
$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$W = [IO.Path]::GetFullPath("$env:USERPROFILE\..")
function Ok($cond, $what) { "   {0,-78} {1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }

# 1. Programs called claude.exe that say what they are, or don't.
$exe = @{}
foreach ($x in @('desktop', 'Claude'), @('code', 'Claude Code'), @('silent', '')) {
    $exe[$x[0]] = "$W\$($x[0]).exe"
    $about = $(if ($x[1]) { '[assembly: System.Reflection.AssemblyProduct("' + $x[1] + '")] ' })
    Add-Type -OutputType ConsoleApplication -OutputAssembly $exe[$x[0]] -TypeDefinition ($about + 'public class P' + $x[0] + ' { public static void Main() { System.Threading.Thread.Sleep(60000); } }')
}
foreach ($t in @(
    @('desktop', 'Users\me\AppData\Local\AnthropicClaude\app-1.2.3', $false),
    @('desktop', 'Users\npm\AppData\Local\AnthropicClaude\app-1.2.3', $false),
    @('desktop', 'Users\claude-code\AppData\Local\AnthropicClaude', $false),
    @('code', 'Users\me\.local\bin', $true),
    @('code', 'Users\me\.vscode\extensions\anthropic.claude-code-2.0.0-win32-x64\resources\native-binary', $true),
    @('code', 'Tools', $true),
    @('silent', 'Users\me\.local\bin', $true),
    @('silent', 'Users\me\AppData\Local\Microsoft\WinGet\Packages\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe', $true),
    @('silent', 'Users\me\AppData\Roaming\npm\node_modules\@anthropic-ai\claude-code\bin', $true),
    @('silent', 'Users\me\AppData\Local\AnthropicClaude', $false))) {
    $dir = "$W\pc\$($t[1])"; [void][IO.Directory]::CreateDirectory($dir)
    [IO.File]::Copy($exe[$t[0]], "$dir\claude.exe", $true); $script:ProgramKinds = @{}
    Ok ((Test-ClaudeCode "$dir\claude.exe") -eq $t[2]) "1. $($t[0]) in ...$($t[1].Substring([Math]::Max(0, $t[1].Length - 44))): $(if ($t[2]) { 'Claude Code' } else { 'Claude Desktop' })"
}
$desktop = Start-Process "$W\pc\Users\npm\AppData\Local\AnthropicClaude\app-1.2.3\claude.exe" -PassThru -WindowStyle Hidden
$code = Start-Process "$W\pc\Tools\claude.exe" -PassThru -WindowStyle Hidden
try {
    $all = Get-ClaudeProcesses
    Ok ($all.Desktop.Id -contains $desktop.Id -and $all.Cli.Id -notcontains $desktop.Id) '2. running Claude Desktop is seen, for a user called npm too'
    Ok ($all.Cli.Id -contains $code.Id -and $all.Desktop.Id -notcontains $code.Id) '   running Claude Code is not taken for it'
    # The real function; the copy under test has a stand-in so it can't meet the real Claude.
    $text = [IO.File]::ReadAllText("$PSScriptRoot\ClaudeAccountsCore.ps1")
    $body = [regex]::Match($text, '(?s)function Test-ClaudeDesktopRunning \{ return \[bool\]\$env:FAKE_CLAUDE_RUNNING(.*?)\n\}').Groups[1].Value
    Invoke-Expression "function Test-Running { $body`n}"
    function Get-ClaudeProcesses { [pscustomobject]@{ Desktop = @($desktop | ? { -not $_.HasExited }); Cli = @() } }
    $script:SeenClaude = $null
    Ok ((Test-Running) -and (Test-Running)) '   open: yes'
    Stop-Process -Id $desktop.Id -Force; $desktop.WaitForExit()
    Ok (-not (Test-Running)) '   closed: no'
    $script:SeenClaude = [pscustomobject]@{ Id = $PID; Path = 'C:\gone\claude.exe' }
    Ok (-not (Test-Running)) '   still no when Windows gave its number to another program'
} finally { foreach ($p in $desktop, $code) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force } } }

# 3. Data folders. Each case: folders made (oldest first), and the one Claude uses.
$P = 'Claude_pzs8sxrjxfjjc'
$roaming = $env:APPDATA; $local = $env:LOCALAPPDATA
$n = 0
foreach ($t in @(
    @('nothing', @(), $null),
    @('the usual one', @('R\Claude\config.json', 'R\Claude\claude-code-sessions\a\b\local_1.json'), 'R\Claude'),
    @('no Code chats yet', @('R\Claude\config.json'), 'R\Claude'),
    @('Store package', @("L\Packages\$P\LocalCache\Roaming\Claude\config.json"), "L\Packages\$P\LocalCache\Roaming\Claude"),
    @('moved, old one left behind', @('R\Claude\claude-code-sessions\a\b\local_1.json', 'R\Claude\config.json', "L\Claude-Data\$P\config.json", "R\Claude\.user-data-left.$P"), "L\Claude-Data\$P"),
    @('moved, old one touched later', @("L\Claude-Data\$P\config.json", "R\Claude\.user-data-left.$P", 'R\Claude\claude-code-sessions\a\b\local_1.json', 'R\Claude\config.json'), "L\Claude-Data\$P"),
    @('moved and went back', @("L\Claude-Data\$P\config.json", "R\Claude\.user-data-left.$P", "R\Claude\.user-data-back.$P", 'R\Claude\config.json'), 'R\Claude'),
    @('move was cut short', @('R\Claude\config.json', "L\Claude-Data\~copying.$P\config.json", "L\Claude-Data\~copying.$P\claude-code-sessions\a\b\local_1.json"), 'R\Claude'),
    @('older files kept by Claude', @('R\Claude\config.json', "L\Claude-Data\$P\from-old-data-folder\claude-code-sessions\a\b\local_1.json", "L\Claude-Data\$P\config.json"), "L\Claude-Data\$P"),
    @('chats in one, newer settings in another', @('R\Claude\claude-code-sessions\a\b\local_1.json', 'R\Claude\config.json', "L\Claude-Data\$P\config.json"), "L\Claude-Data\$P"))) {
    $n++; $env:APPDATA = "$W\f$n\R"; $env:LOCALAPPDATA = "$W\f$n\L"
    [void][IO.Directory]::CreateDirectory($env:APPDATA); [void][IO.Directory]::CreateDirectory($env:LOCALAPPDATA)
    $at = [DateTime]::UtcNow.AddHours(-20)
    foreach ($f in $t[1]) { $at = $at.AddHours(1); $x = "$W\f$n\$f"; [void][IO.Directory]::CreateDirectory((Split-Path $x)); [IO.File]::WriteAllText($x, '{}'); [IO.File]::SetLastWriteTimeUtc($x, $at) }
    $got = Get-ClaudeDataRoot
    $want = $(if ($t[2]) { "$W\f$n\$($t[2])\claude-code-sessions" })
    Ok ($got -eq $want) "3. $($t[0]): $(if ($got) { $got.Substring("$W\f$n\".Length) } else { 'none' })"
    $listed = Find-ClaudeDataRoots
    if ($want -and (Test-Path $want)) { Ok ($listed.Count -and $listed[0].Path -eq $want) '   first in the terminal version too' }
}
$env:APPDATA = $roaming; $env:LOCALAPPDATA = $local

# 4. Removed accounts (nobody is signed in to these)
[IO.File]::WriteAllText("$roaming\Claude\config.json", '{}')
$ids = $A, $B, $C
foreach ($k in 0..3) {
    if (Test-Path $script:RemovedPath) { Remove-Item $script:RemovedPath }
    for ($i = 0; $i -lt $k; $i++) { Set-AccountRemoved $ids[$i] $true }
    $left = @(Read-ClaudeAccounts | % { $_ } | % { $_.Name })
    Ok ((Get-RemovedAccounts).Count -eq $k -and $left.Count -eq 3 - $k) "4. $k removed: all of them stay removed"
}
[IO.File]::WriteAllText($script:RemovedPath, "[`"$A $B`"]")
Ok ((Get-RemovedAccounts).Count -eq 2) '   a list saved wrongly by an earlier version is read right'
[void][IO.Directory]::CreateDirectory("$script:LoginStore\$B"); [IO.File]::WriteAllText("$script:LoginStore\$B\login.json", '{"oauth:tokenCache":"T"}')
$gone = Get-RemovedAccounts
Ok ($gone.Count -eq 1 -and $gone.Contains($A) -and (Read-RemovedAccounts).Count -eq 1) '   one that was signed in to again comes back'
$script:Win.Close()
