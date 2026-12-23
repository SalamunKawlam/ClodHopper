#requires -Version 5.1
<#
  Does the background work for the ClodHopper window (syncs, checks,
  switches) in its own hidden process, so the window stays smooth. (Inside the
  window's process, .NET's memory clean-up paused the window too.)

  The window starts one of these and leaves it running, so what it has read
  stays in memory between jobs. It sleeps until the window wakes it, then looks
  in -Inbox for job folders. A job
  folder holds job.ps1 (the work) and arg.xml (its argument), and is ready
  once it holds "ready". The worker appends progress lines to progress.txt
  and finally writes result.xml (the result, or the error).
  It stops by itself when the window's process (-Parent) has gone.
#>
param(
    [Parameter(Mandatory)][string]$Inbox,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][int]$Parent
)

# Any failure stops the job: carrying on after, say, a sign-in file that couldn't
# be copied would go on to remove the original.
$ErrorActionPreference = 'Stop'

$utf8 = New-Object System.Text.UTF8Encoding $false
$script:Progress = $null

# The work reports progress through $q.Enqueue('...').
$q = New-Object psobject
$q | Add-Member -MemberType ScriptMethod -Name Enqueue -Value {
    param($m)
    if ($script:Progress) {
        [System.IO.File]::AppendAllText($script:Progress, ([string]$m).Replace("`r", ' ').Replace("`n", ' ') + "`n", (New-Object System.Text.UTF8Encoding $false))
    }
}

$loadError = $null
try {
    . (Join-Path $PSScriptRoot 'ClaudeAccountsCore.ps1')
    Initialize-SyncCore $Root
} catch { $loadError = $_.Exception.Message }

function Invoke-WorkerJob([string]$Dir) {
    $script:Progress = Join-Path $Dir 'progress.txt'
    $outcome = [pscustomobject]@{ Result = $null; Error = $null }
    try {
        if ($loadError) { throw $loadError }
        $work = [scriptblock]::Create([System.IO.File]::ReadAllText((Join-Path $Dir 'job.ps1'), $utf8))
        $arg = $null
        $argPath = Join-Path $Dir 'arg.xml'
        if (Test-Path -LiteralPath $argPath) { $arg = Import-Clixml -LiteralPath $argPath }
        # Errors the work writes without stopping count as failures too.
        $all = @(& $work $q $arg 2>&1)
        $errors = @($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $out = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        if ($out.Count -gt 0) { $outcome.Result = $out[$out.Count - 1] }
        if ($errors.Count -gt 0) { $outcome.Error = $errors[0].Exception.Message }
    } catch {
        $e = $_.Exception
        while ($e.InnerException -and $e -is [System.Management.Automation.MethodInvocationException]) { $e = $e.InnerException }
        $outcome.Error = $e.Message
    }
    $script:Progress = $null
    # Written under another name first, so the window never reads half a file.
    $resultPath = Join-Path $Dir 'result.xml'
    $tmp = "$resultPath.tmp"
    $outcome | Export-Clixml -LiteralPath $tmp -Depth 12
    Move-Item -LiteralPath $tmp -Destination $resultPath -Force
}

# The window deletes a job's folder as soon as it has the result, which can be
# while this loop is looking at it. So each folder is taken only once, and a
# folder that vanishes is skipped: neither may end the worker.
$taken = @{}
$parentProc = $null
try { $parentProc = [System.Diagnostics.Process]::GetProcessById($Parent) } catch { }
# Sleeps until there is work or the window has gone, using no processor time.
$wake = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::AutoReset, "Local\ClaudeAccounts-work-$Parent")
$waits = @($wake); $longest = 5000
try {
    $gone = New-Object System.Threading.ManualResetEvent $false
    $gone.SafeWaitHandle = New-Object Microsoft.Win32.SafeHandles.SafeWaitHandle ($parentProc.Handle, $false)
    $waits = @($wake, $gone); $longest = 60000
} catch { }   # then it looks every 5 seconds whether the window is still there
while ($parentProc -and -not $parentProc.HasExited) {
    $ready = $null
    if (Test-Path -LiteralPath $Inbox) {
        $ready = Get-ChildItem -LiteralPath $Inbox -Directory -ErrorAction SilentlyContinue |
            Where-Object { -not $taken.ContainsKey($_.Name) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'ready')) -and -not (Test-Path -LiteralPath (Join-Path $_.FullName 'result.xml')) } |
            Sort-Object CreationTimeUtc | Select-Object -First 1
    }
    if ($ready) {
        # Taken by renaming "ready". The window does the same to take work back that no worker has begun.
        try { [System.IO.File]::Move((Join-Path $ready.FullName 'ready'), (Join-Path $ready.FullName 'taken')) }
        catch { Start-Sleep -Milliseconds 100; continue }
        $taken[$ready.Name] = 1
        try { Invoke-WorkerJob $ready.FullName }
        catch { if (Test-Path -LiteralPath $ready.FullName) { throw } }   # a real failure (say, a full disk) still shows
        continue
    }
    [void][System.Threading.WaitHandle]::WaitAny([System.Threading.WaitHandle[]]$waits, $longest)
}
