# Makes a pretend PC for one test: three accounts, three chats, and a copy of the
# app whose close, stop and start functions are replaced, so a test never
# touches the real Claude or your real chats.
param($W, [switch]$Still)
if (Test-Path $W) { Remove-Item $W -Recurse -Force }
$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'; $O='0rg00000-0000-0000-0000-000000000000'
$cs="$W\appdata\Claude\claude-code-sessions"; $proj="$W\home\.claude\projects\D--test"
New-Item -ItemType Directory "$cs\$A\$O","$cs\$B\$O","$cs\$C\$O",$proj,"$W\local","$W\appdata\Claude\Network" -Force | Out-Null
$NL = [string][char]10
function Guid { [guid]::NewGuid().ToString() }
$cli1='11111111-0000-0000-0000-000000000001'
$i=@{}; foreach ($k in 'u1','a1','u2','a2','u3','a3') { $i[$k]=Guid }
function Msg($p, $type, $u) { if ($p) { return '{"parentUuid":"' + $p + '","type":"' + $type + '","uuid":"' + $u + '"}' } else { return '{"parentUuid":null,"type":"' + $type + '","uuid":"' + $u + '"}' } }
$l = @((Msg $null user $i.u1), (Msg $i.u1 assistant $i.a1), (Msg $i.a1 user $i.u2), (Msg $i.u2 assistant $i.a2), (Msg $i.a1 user $i.u3), (Msg $i.u3 assistant $i.a3))
[IO.File]::WriteAllText("$proj\$cli1.jsonl", [string]::Join($NL, $l) + $NL)
$cli2='22222222-0000-0000-0000-000000000002'; $x2=Guid; [IO.File]::WriteAllText("$proj\$cli2.jsonl", '{"parentUuid":null,"type":"user","uuid":"'+$x2+'"}'+$NL)
$cli3='33333333-0000-0000-0000-000000000003'; $x3=Guid; [IO.File]::WriteAllText("$proj\$cli3.jsonl", '{"parentUuid":null,"type":"user","uuid":"'+$x3+'"}'+$NL)
function Card($acct,$sid,$cli,$leaf,$title,$t,$folder) { [IO.File]::WriteAllText("$cs\$acct\$O\$sid.json", '{"sessionId":"'+$sid+'","cliSessionId":"'+$cli+'","lastAssistantUuid":"'+$leaf+'","title":"'+$title+'","lastActivityAt":'+$t+','+$folder+'"isStarred":true}') }
$shop = '"cwd":"D:\\Work\\Shop\\.claude\\worktrees\\odd-name","originCwd":"D:\\Work\\Shop",'
Card $A local_s1 $cli1 $i.a2 'Split chat' 1700000000000 $shop; Card $B local_s1 $cli1 $i.a3 'Split chat' 1700000100000 $shop
Card $A local_s2 $cli2 $x2 'Only in A' 1700000200000 '"cwd":"D:\\Work\\Webshops and stores\\Internal tools\\2026\\Winter sale\\webshop frontend",'
Card $C local_s3 $cli3 $x3 'Only in C' 1700000300000
[IO.File]::WriteAllText("$W\appdata\Claude\config.json", '{"oauth:tokenCache":"TOKEN-A","lastKnownAccountUuid":"'+$A+'","keepMe":{"x":[1,[2,3]]}}')
[IO.File]::WriteAllText("$W\appdata\Claude\Network\Cookies", 'cookie-A')
[IO.File]::WriteAllText("$W\appdata\Claude\claude-code-sessions_account-names.json", '{"'+$A+'":"Alex","'+$B+'":"Sam"}')
# Light, so the colours checked don't depend on this PC's own setting.
New-Item -ItemType Directory "$W\local\ClaudeAccountSwitcher" | Out-Null; [IO.File]::WriteAllText("$W\local\ClaudeAccountSwitcher\settings.json", '{"Theme":"light"}')
$i | ConvertTo-Json | Set-Content "$W\ids.json"
# What only tests need isn't in the app itself: it's put into the copy here. Stops if the app changed so that it doesn't fit.
function Swap([string]$Text, [string]$Old, [string]$New) { if (-not $Text.Contains($Old)) { throw "not in the app any more: $Old" }; $Text.Replace($Old, $New) }
foreach ($f in 'ClaudeAccountsCore.ps1','Claude-Accounts.ps1','ClaudeAccountsWorker.ps1') {
  $src = (Get-Content "$(Split-Path $PSScriptRoot)\$f" -Raw).Replace("`r`n", "`n")
  if ($f -eq 'ClaudeAccountsCore.ps1') {
    $src = Swap $src 'function Move-ToRecycleBin([string]$Dir) {' 'function Move-ToRecycleBin([string]$Dir) { Remove-Folder $Dir; return'
  }
  if ($f -eq 'Claude-Accounts.ps1') {
    $src = Swap $src '    if ($RenderTo) { [Console]::Error' '    if ($true) { [Console]::Error'    # an error mustn't wait for a click
    $src = Swap $src "'https://github.com/SalamunKawlam/ClodHopper/releases'" "'http://127.0.0.1:1'"      # a test never goes online
    $src = Swap $src "'https://api.github.com/" "'http://127.0.0.1:1/"
    if ($Still) { $src = Swap $src '[bool]([System.Windows.SystemParameters]::ClientAreaAnimation)' '$false' }
    $src = Swap $src 'if (-not $RenderTo) {' 'if ($false) {'                               # several windows at once are fine
    $src = Swap $src "if (`$RenderTo) {`n    `$script:Win.ShowInTaskbar" ". `"`$PSScriptRoot\..\..\..\..\actions.ps1`"; Stop-App; return`nif (`$RenderTo) {`n    `$script:Win.ShowInTaskbar"
  }
  $src = $src.Replace('function Test-ClaudeDesktopRunning {', 'function Test-ClaudeDesktopRunning { return [bool]$env:FAKE_CLAUDE_RUNNING')
  $src = $src.Replace('function Request-ClaudeClose {', 'function Request-ClaudeClose { Add-Content "$env:USERPROFILE\claude-actions.txt" close; return')
  $src = $src.Replace('function Stop-ClaudeDesktop {', 'function Stop-ClaudeDesktop { Add-Content "$env:USERPROFILE\claude-actions.txt" forcequit; return')
  $src = $src.Replace('function Start-ClaudeDesktop {', 'function Start-ClaudeDesktop { Add-Content "$env:USERPROFILE\claude-actions.txt" start; return')
  $src = $src.Replace("function Show-Message([string]`$Text, [string]`$Icon = 'Information', [string]`$Buttons = 'OK') {",
    "function Show-Message([string]`$Text, [string]`$Icon = 'Information', [string]`$Buttons = 'OK') {`n    Add-Content `"`$env:USERPROFILE\dialogs.txt`" (`"[`$Buttons] `" + `$Text.Replace([string][char]10,' ')); if (`$env:DLG_NO -and `$Text -like `"*`$env:DLG_NO*`") { return 'Cancel' }; if (`$Buttons -eq 'YesNo') { return 'Yes' }; return 'OK'")
  [IO.File]::WriteAllText("$W\$f", $src, (New-Object Text.UTF8Encoding $true))
}
Copy-Item "$(Split-Path $PSScriptRoot)\Native.cs", "$(Split-Path $PSScriptRoot)\Splash.cs", "$(Split-Path $PSScriptRoot)\ClaudeAccountsUpdate.ps1" $W
$build = (Get-Content "$(Split-Path $PSScriptRoot)\Build-Exe.ps1" -Raw).Replace("`r`n", "`n")
[IO.File]::WriteAllText("$W\Build-Exe.ps1", (Swap $build 'if (!ClaudeAccounts.Splash.Start()) return 0;' ''))      # tests drive the window themselves
$all = (Get-Content "$W\ClaudeAccountsCore.ps1","$W\Claude-Accounts.ps1" -Raw) -join ''
foreach ($p in 'Request-ClaudeClose { Add-Content','Stop-ClaudeDesktop { Add-Content','Start-ClaudeDesktop { Add-Content','return [bool]$env:FAKE_CLAUDE_RUNNING') { if (-not $all.Contains($p)) { throw "stub missing: $p" } }
"world ready, transcript lines: $((Get-Content "$proj\$cli1.jsonl").Count)"
