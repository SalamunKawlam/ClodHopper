# Builds "ClodHopper for Mac.zip" on Windows. Needs Go; downloads nothing.
$ErrorActionPreference = 'Stop'
$cores = [Math]::Max(1, [Environment]::ProcessorCount - 2)   # leave 2 threads free
[Diagnostics.Process]::GetCurrentProcess().ProcessorAffinity = [IntPtr][long]([Math]::Pow(2, $cores) - 1)
$here = $PSScriptRoot
$work = Join-Path $env:TEMP ('claude-accounts-mac-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
try {
    # Icon: the Windows app's icon drawn larger, with the margin Mac icons have.
    Add-Type -AssemblyName PresentationCore, PresentationFramework, WindowsBase
    . (Join-Path (Split-Path $here) 'assets\Icon.ps1')
    foreach ($s in 128, 256, 512, 1024) { [IO.File]::WriteAllBytes((Join-Path $work "$s.png"), (Get-Png (Render-Icon $s))) }

    Push-Location $here
    $env:GOTOOLCHAIN = 'local'; $env:CGO_ENABLED = '0'; $env:GOFLAGS = "-p=$cores"; $env:GOOS = 'darwin'
    foreach ($a in 'amd64', 'arm64') {
        $env:GOARCH = $a
        go build -trimpath -ldflags '-s -w' -o (Join-Path $work $a) .
        if ($LASTEXITCODE) { throw "The $a build failed" }
    }
    $env:GOOS = ''; $env:GOARCH = ''
    $dist = Join-Path (Split-Path $here) 'dist'
    New-Item -ItemType Directory -Force $dist | Out-Null
    $zip = Join-Path $dist 'ClodHopper for Mac.zip'
    go run ./build $work (Join-Path $here 'Read me first.txt') $zip
    if ($LASTEXITCODE) { throw 'Packing failed' }
    "Built $zip ({0:n1} MB)" -f ((Get-Item $zip).Length / 1MB)
} finally {
    $env:GOOS = ''; $env:GOARCH = ''
    Pop-Location
    Remove-Item -LiteralPath $work -Recurse -Force
}
