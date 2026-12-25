$A='aaaaaaaa-0000-0000-0000-000000000001'; $B='bbbbbbbb-0000-0000-0000-000000000002'; $C='cccccccc-0000-0000-0000-000000000003'
$cs = "$env:APPDATA\Claude\claude-code-sessions"
function Ok($cond, $what) { "{0,-72}{1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Wait-J { $n = 0; while ($script:Job -and $n++ -lt 600) { Pump 40; Update-Job } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Token { (Get-Content "$env:APPDATA\Claude\config.json" -Raw | ConvertFrom-Json).'oauth:tokenCache' }
function Cookie { [IO.File]::ReadAllText("$env:APPDATA\Claude\Network\Cookies") }
function Has($acct, $sid) { [bool](Get-ChildItem "$cs\$acct" -Recurse -Filter "$sid.json" -EA SilentlyContinue) }
function Item($id) { @($ui.AccountList.ItemsSource | ? { $_.Id -eq $id })[0] }
function Starts { @(Get-Content "$env:USERPROFILE\claude-actions.txt" -EA SilentlyContinue | ? { $_ -eq 'start' }).Count }
function Set-File($p, $t) { New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null; [IO.File]::WriteAllText($p, $t) }
# Presses a key in the window's own key handler (no real keyboard input).
function Press($key) {
    $src = [System.Windows.PresentationSource]::FromVisual($script:Win)
    $ev = New-Object System.Windows.Input.KeyEventArgs ([System.Windows.Input.Keyboard]::PrimaryDevice, $src, 0, $key)
    $ev.RoutedEvent = [System.Windows.Input.Keyboard]::PreviewKeyDownEvent
    $script:Win.RaiseEvent($ev); return $ev.Handled
}
# Runs $script:Step (after the dialog has opened) while a real dialog is up.
function With-Dialog([scriptblock]$step, [scriptblock]$open) {
    $script:Step = $step
    $script:DT = New-Object System.Windows.Threading.DispatcherTimer; $script:DT.Interval = [TimeSpan]::FromMilliseconds(350)
    $script:DT.Add_Tick({ if ($script:DlgFrame) { $script:DT.Stop(); & $script:Step } })      # on a busy PC it can open later
    $script:DT.Start(); & $open
}
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.ShowActivated=$false
$script:Win.Show()

# 1. Work started during the first (quiet) check waits for it instead of being ignored
$script:TestAnswer = { param($t, $x, $in, $sw) $script:Seen = @{ Title = $t; Text = $x; Switch = $sw }; [pscustomobject]@{ Ok = $true; Text = $in; Switch = $script:Pick } }
Invoke-Refresh -Quiet
Ok ($script:Job -and $script:Job.Quiet) 'quiet check is running'
Start-Sync $null $null $null 'Sync all accounts?' '' 'Sync'
Ok ($script:Job -and -not $script:Job.Quiet) 'sync asked for meanwhile starts once the check is done'
Wait-J; Wait-J
Ok (Has $C 'local_s2') 'and it really synced'
Click $ui.UndoBtn; Wait-J; Wait-J
Ok (-not (Has $C 'local_s2')) 'undo works'

# 2. Switching, with the sync switch
Set-File "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$B\login.json" "{`"oauth:tokenCache`":`"TOKEN-B`",`"lastKnownAccountUuid`":`"$B`"}"
Set-File "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$B\Network\Cookies" 'cookie-B'
Update-Accounts
Ok ($script:Settings.SwitchSync -eq 'ask' -and $ui.ModeName.Text -eq 'Ask each time') 'starts on Ask each time'
$script:Pick = $false; Invoke-SwitchTo (Item $B); Wait-J; Wait-J
Ok ($script:Seen.Switch -eq $true) 'ask: dialog has the switch, on at first'
Ok ((Token) -eq 'TOKEN-B' -and (Cookie) -eq 'cookie-B') 'switched'
Ok (-not (Has $C 'local_s2')) 'switch off: chats not synced'
Ok ($ui.InfoText.Text -like '*Chats weren''t synced*') 'and the result says so'
Ok ($ui.ClaudeState.Text -eq 'Opening Claude...' -and -not $ui.ClaudeBtn.IsEnabled) 'footer says Claude is opening'
$script:OpeningUntil = (Get-Date).AddSeconds(-1); Update-ClaudeState
Ok ($ui.ClaudeState.Text -eq 'Claude is closed' -and $ui.ClaudeBtn.IsEnabled) 'and stops saying it if Claude never shows up'
$script:Seen = $null; Set-SwitchMode 'never'; Invoke-SwitchTo (Item $A); Wait-J; Wait-J
Ok ((Token) -eq 'TOKEN-A' -and -not $script:Seen -and -not (Has $C 'local_s2')) 'never: switches without asking or syncing'
Ok ((Read-AppSettings).SwitchSync -eq 'never' -and (Read-AppSettings).LastSync -eq $false) 'choices are saved'
Set-SwitchMode 'always'; Invoke-SwitchTo (Item $B); Wait-J; Wait-J
Ok ((Token) -eq 'TOKEN-B' -and (Has $C 'local_s2')) 'always: syncs, then switches'
Set-SwitchMode 'ask'; $script:Pick = $true; Invoke-SwitchTo (Item $A); Wait-J; Wait-J
Ok ($script:Seen.Switch -eq $false -and (Read-AppSettings).LastSync) 'ask: starts on what was picked last time'

# 3. Failures while switching
$n = Starts
$lock = [IO.File]::Open("$env:APPDATA\Claude\Network\Cookies", 'Open', 'Read', 'None')
Start-Switch 'switch' $B $false $true; Wait-J; Wait-J; $lock.Close()
Ok ((Token) -eq 'TOKEN-A' -and (Cookie) -eq 'cookie-A') 'sign-in file can''t be copied: nothing is removed'
Ok ($script:Seen.Title -eq "Couldn't switch" -and (Starts) -eq $n + 1) 'reason shown, and Claude opened again'
$lock = [IO.File]::Open("$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$B\Network\Cookies", 'Open', 'Read', 'None')
Start-Switch 'switch' $B $false $true; Wait-J; Wait-J; $lock.Close()
Ok ((Token) -eq 'TOKEN-A' -and (Cookie) -eq 'cookie-A') 'fails half way: the previous sign-in is put back'
Ok ($script:Seen.Text -like '*still signed in*') 'and it says so'
Set-File "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$C.old\login.json" '{}'; Repair-SavedLogins
Ok (Test-Path "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$C\login.json") 'a sign-in save that was cut short is recovered'
Ok ((Format-SyncResult ([pscustomobject]@{ Joined=0; Updated=2; Added=0; Failed=1; ChatsBack=0; ChatsDeleted=0 })) -like '*1 chat couldn''t be synced*') 'chats that fail to sync are mentioned'

# 4. Real dialogs and keys
$script:TestAnswer = $null
With-Dialog { $ui.DlgSwitch.IsChecked = $false; Update-DialogSwitch; $script:Txt = $ui.DlgSwitchText.Text; Close-Dialog 'primary' } { $script:R = Show-Dialog -Title 'T' -Primary 'Go' -Secondary 'Cancel' -Switch $true }
Ok ($script:R.Ok -and $script:R.Switch -eq $false -and $script:Txt -like '*until you sync') 'switch in the real dialog is read back'
With-Dialog { [void](Press 'Return') } { $script:R = Show-Dialog -Title 'T' -Primary 'Go' -Secondary 'Cancel' }
Ok ($script:R.Ok) 'Enter confirms'
With-Dialog { [void](Press 'Escape') } { $script:R = Show-Dialog -Title 'T' -Primary 'Go' -Secondary 'Cancel' }
Ok (-not $script:R.Ok) 'Esc cancels'
Pump 250
Ok ($ui.DialogLayer.Visibility -eq 'Collapsed') 'dialog is gone after its fade'
Show-Page 'sync'; Set-Busy 'x' 'y'
Ok ((Press 'Escape') -and $ui.SyncPage.Visibility -eq 'Visible') 'keys do nothing behind the working overlay'
Clear-Busy; Pump 250
Ok ($ui.Busy.Visibility -eq 'Collapsed') 'overlay is gone after its fade'
[void](Press 'Escape'); Ok ($ui.HomePage.Visibility -eq 'Visible') 'Esc goes back from a page'
With-Dialog { $script:Err = $ui.DlgText.Text; Close-Dialog 'primary' } { $script:Err = $null; $null = $script:Win.Dispatcher.BeginInvoke([Action]{ throw 'boom' }); for ($n = 0; $n -lt 50 -and -not $script:Err; $n++) { Pump 200 } }
Ok ($script:Err -like '*boom*' -and -not $script:Closed) 'an unexpected error is shown and the app goes on'
Set-Busy 'x' 'y'; $script:Win.Close(); Ok (-not $script:Closed) 'window stays while something is being changed'; Clear-Busy
# 5. Menu for the setting
# (Windows closes a menu when another test's window comes to the front, so it gets a few tries.)
$lit = $false; for ($n = 0; $n -lt 5 -and -not $lit; $n++) { Click $ui.ModeBtn; Pump 200; $lit = $ui.ModeBtn.Background.Color.ToString() -eq '#FFF3F3F3' }
Ok ($script:MenuBtn -eq $ui.ModeBtn -and $lit) 'setting menu opens, its button stays lit'
# 6. Closing the window with a dialog open ends the dialog (and the app: the runner checks)
With-Dialog { $script:Win.Close() } { $script:R = Show-Dialog -Title 'T' -Primary 'Go' -Secondary 'Cancel' }
Ok ($script:Closed -and -not $script:R.Ok) 'closing the window cancels an open dialog'
Stop-Worker
