$A='aaaaaaaa-0000-0000-0000-000000000001'
$script:Asked = New-Object System.Collections.Generic.List[string]
$script:TestAnswer = { param($t, $x, $in) $script:Asked.Add("$t :: $x"); [pscustomobject]@{ Ok = $true; Text = $in } }
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Ok($cond, $what) { "   {0,-60}{1}" -f $what, $(if ($cond) { 'PASS' } else { 'FAIL' }) }
"1. window opened; data folder: $script:Root"
Ok (-not (Test-Path $script:Root)) 'no Code-tab folder yet (fresh PC)'
Invoke-Refresh -Quiet; Wait-J
$items = @($ui.AccountList.ItemsSource)
"   accounts: $(($items | % { "$($_.Name) [$($_.Sub)] $($_.Action)" }) -join '; ')"
Ok ($items.Count -eq 1 -and $items[0].Here) 'signed-in account listed'
"   chats card: '$($ui.SyncTitle.Text)' / '$($ui.SyncText.Text)'"
Ok ($ui.SyncTitle.Text -notmatch "Couldn't") 'chat check finished without an error'
Ok ($script:Asked.Count -eq 0) 'no error dialogs'
# Add another account works (saves the current sign-in, opens Claude to sign in)
$ui.AddBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))); Wait-J
Ok (Test-Path "$env:LOCALAPPDATA\ClaudeAccountSwitcher\logins\$A\login.json") 'Add account: current sign-in saved'
$cfg = Get-Content "$env:APPDATA\Claude\config.json" -Raw | ConvertFrom-Json
Ok (-not $cfg.'oauth:tokenCache') 'Claude left on its sign-in screen'
"   info: $($ui.InfoText.Text)"
"--- dialogs:"; $script:Asked | % { "   $_" }
$script:Win.Close()
