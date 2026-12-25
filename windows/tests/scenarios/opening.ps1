# The first picture (Splash.cs): shown while the window loads, right on top of
# where the real one appears, and gone once that is drawn.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
Add-Type -Namespace T -Name Win -MemberDefinition '[StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; } [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r); [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l); [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint what); public static string Box(IntPtr h) { R r; GetWindowRect(h, out r); return r.L + "," + r.T + " " + (r.Rt - r.L) + "x" + (r.B - r.T); }'
function Get-First { [ClaudeAccounts.Splash].GetField('sheet', 'NonPublic,Static').GetValue($null).Handle }
$S = [ClaudeAccounts.Splash]
$S::At = New-Object System.Drawing.Point (-20000, 100)

# Closed while still loading
Ok ($S::Start() -and $S::Showing) 'the first picture shows'
[void][T.Win]::PostMessage((Get-First), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Pump 500
Ok ($S::Closed -and -not $S::Showing) 'closing it closes the app'
$S::Close(); $S::Closed = $false

# Accounts are listed before the first check, as many as last time
$ids = 'aaaaaaaa-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000003'
Update-Accounts; Ok (@($ui.AccountList.ItemsSource).Count -eq 1) 'first time ever: only the account signed in to is known'
$script:Settings.Known = $ids; Update-Accounts; Ok (@($ui.AccountList.ItemsSource).Count -eq 3) 'later: every account, before anything is checked'
Set-AccountRemoved $ids[2] $true; Update-Accounts; Ok (@($ui.AccountList.ItemsSource).Count -eq 2) 'but not one that was removed'
Set-AccountRemoved $ids[2] $false; $script:Settings.Known = @(); Update-Accounts

# Opened a second time while loading, and after
Ok ($S::Start() -and $S::Showing) 'after closing, a new start counts as the first'
Ok (-not $S::Start()) 'a second start leaves by itself'
Start-Sleep -Milliseconds 300
$signal = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::AutoReset)
$S::Again = $signal; Ok ($signal.WaitOne(1000)) 'and is remembered until the window is ready'
[void]$S::Start(); Ok ($signal.WaitOne(1000)) 'later ones are passed on at once'

# The real window takes over
$first = Get-First
Start-HandOver
$real = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle
Ok ([T.Win]::Box($first) -eq [T.Win]::Box($real)) "both windows are in the same place ($([T.Win]::Box($first)) and $([T.Win]::Box($real)))"
Ok ([T.Win]::GetWindow($first, 4) -eq $real) 'the first picture stays in front'
Ok (-not $script:Win.ShowActivated) 'the focus stays where it is, if it was elsewhere'
$script:Win.ShowInTaskbar = $false; $script:Seen = $null
$script:Win.Add_ContentRendered({ $script:Seen = @($S::Risen, $ui.SunMove.Y) })
$script:Win.Show(); $n = 0; while (-not $script:Seen -and $n++ -lt 100) { Pump 50 }
$t = [Math]::Min(1.0, $script:Seen[0] / 1.8); $want = 100 * (1 - (1 - [Math]::Cos([Math]::PI * $t)) / 2)
if ($script:Motion) { Ok ([Math]::Abs($script:Seen[1] - $want) -lt 8) ('the drawing carries on where it was ({0:n2} s, at {1:n1}, expected {2:n1})' -f $script:Seen[0], $script:Seen[1], $want) }
Pump 900; Ok (-not $S::Showing) 'then the first picture is gone'
Ok ($script:Win.IsVisible -and [T.Win]::Box($real) -ne '') 'and the window stays'
$k = [System.Windows.PresentationSource]::FromVisual($script:Win).CompositionTarget.TransformToDevice.M11
Ok ($script:MaxButton::Scale -eq $k -and $ui.BarRow.Height -eq 32 + [ClaudeAccounts.Dpi]::Edge($real) / $k) 'which knows where its Maximize button is, and how thick its border'

# What the next start needs is kept
Invoke-Refresh -Quiet; $n = 0; while ($script:Job -and $n++ -lt 400) { Update-Job; Pump 100 }
Ok (((Read-AppSettings).Known -join ' ') -eq ($ids -join ' ')) 'the accounts are remembered for next time'
$S::Close(); $S::Close(); $script:Win.Close(); Stop-Worker
