# A worker that never takes its work is replaced, so the window can't wait forever.
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Wait-J { $n = 0; while ($script:Job -and $n++ -lt 600) { Start-Sleep -Milliseconds 100; Update-Job } }
$real = $script:WorkerPath; $asleep = "$env:USERPROFILE\asleep.ps1"
[IO.File]::WriteAllText($asleep, 'Start-Sleep 300')

# The first worker is stuck, the second one isn't
$script:WorkerPath = $asleep; $script:TakeLimit = 2
Invoke-Refresh -Quiet; $first = $script:WorkerProc
Update-Job; Ok ($script:WorkerProc -eq $first -and -not $script:Job.Again) 'a new worker gets time to start'
$script:WorkerPath = $real
$n = 0; while ($script:Job -and -not $script:Job.Again -and $n++ -lt 100) { Start-Sleep -Milliseconds 100; Update-Job }
$script:TakeLimit = 60
Ok ($first.HasExited -and $script:WorkerProc.Id -ne $first.Id) 'a stuck one is stopped, and another takes its place'
Wait-J
Ok (-not $script:Job -and @($ui.AccountList.ItemsSource).Count -eq 3) 'and the check is done after all'

# Work that has begun is never taken back, however long it takes
Invoke-Refresh -Quiet; $job = $script:Job; $p = $script:WorkerProc
$n = 0; while ((Test-Path "$($job.Dir)\ready") -and $n++ -lt 600) { Start-Sleep -Milliseconds 20 }
$script:TakeLimit = 0; Wait-J
Ok (-not $script:Job -and -not $job.Again -and -not $p.HasExited) 'work that has begun is left alone'

# Every worker is stuck: it says so instead of waiting
Stop-Worker; $script:WorkerPath = $asleep; $script:TakeLimit = 1; $script:State = $null
Invoke-Refresh -Quiet; Wait-J
Ok (-not $script:Job -and -not $script:BusyOn -and $ui.SyncTitle.Text -like "Couldn't*") "if that doesn't help, it says so: '$($ui.SyncTitle.Text)'"
$script:WorkerPath = $real; $script:TakeLimit = 60
Invoke-Refresh -Quiet; Wait-J
Ok ($script:State -and $ui.SyncTitle.Text -notlike "Couldn't*") 'and trying again works'
$script:Win.Close(); Stop-Worker
