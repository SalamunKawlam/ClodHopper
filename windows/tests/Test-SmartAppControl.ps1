# Would Smart App Control in Windows 11 block ClodHopper? Asked on one of GitHub's PCs (see
# .github/workflows/build.yml): this loads the rules Windows ships as an example of it, in
# audit mode, where Windows only writes down what it would have blocked. It changes the
# PC's security rules, so it refuses to run anywhere else.
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { "Only for GitHub's PCs."; exit 1 }
function Say($Text) { "::notice title=Smart App Control::$Text" }

$example = "$env:WINDIR\schemas\CodeIntegrity\ExamplePolicies\SmartAppControl.xml"
if (-not (Test-Path $example)) { "::warning title=Smart App Control::This PC doesn't have the example rules, so nothing was tested."; exit 1 }
$xml = New-Object System.Xml.XmlDocument
$xml.Load($example)
$options = @($xml.SiPolicy.Rules.Rule | ForEach-Object { $_.Option })
Say "the rules leave scripts alone: $($options -contains 'Disabled:Script Enforcement')"
foreach ($r in @($xml.SiPolicy.Rules.Rule)) {
    if ($r.Option -eq 'Enabled:Conditional Windows Lockdown Policy') { [void]$r.ParentNode.RemoveChild($r) }      # only Windows' own copy may have it
}
$file = Join-Path $env:TEMP 'sac.xml'
$xml.Save($file)
Set-RuleOption -FilePath $file -Option 3      # audit mode
$id = [regex]::Match((Set-CIPolicyIdInfo -FilePath $file -PolicyName 'ClodHopper test' -ResetPolicyID), '\{[0-9A-Fa-f-]{36}\}').Value
$binary = Join-Path $env:TEMP "$id.cip"
[void](ConvertFrom-CIPolicy -XmlFilePath $file -BinaryFilePath $binary)
& appidtel.exe start | Out-Null
& CiTool.exe --update-policy $binary -json
if ($LASTEXITCODE) { "::warning title=Smart App Control::The rules couldn't be loaded, so nothing was tested."; exit 1 }
Start-Sleep -Seconds 5

# Runs one test, and lists the ClodHopper files Windows would have blocked meanwhile.
function Get-Blocked([string]$World, [string[]]$More) {
    $from = Get-Date
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\Run-Tests.ps1" -Name flow -World $World @More | Out-Host
    if ($LASTEXITCODE) { "::error title=Smart App Control::The test itself failed."; exit 1 }
    Start-Sleep -Seconds 3
    $all = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-CodeIntegrity/Operational'; Id = 3076; StartTime = $from } -ErrorAction SilentlyContinue)
    $all | ForEach-Object { ($_.Message -replace '\s+', ' ') } | Out-Host
    # The app, and anything Windows PowerShell or the app loaded. (Building the test's exe is not the app.)
    @($all | Where-Object { $_.Message -match 'test\.exe|powershell\.exe' -and $_.Message -match '\\(Temp|sac-\w+)\\' })
}
$exe = @(Get-Blocked (Join-Path $env:TEMP 'sac-exe') @())
$scripts = @(Get-Blocked (Join-Path $env:TEMP 'sac-scripts') @('-Scripts'))
Say "blocked with the exe: $($exe.Count); with the scripts: $($scripts.Count)"
if (-not $exe.Count) { "::warning title=Smart App Control::Not even the unsigned exe would be blocked, so this test proves nothing."; exit 1 }
if ($scripts.Count) { "::error title=Smart App Control::The script version would be blocked too."; exit 1 }
Say 'it would block the unsigned exe, and nothing in the script version'
