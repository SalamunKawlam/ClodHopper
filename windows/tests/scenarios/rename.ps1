$A='aaaaaaaa-0000-0000-0000-000000000001'
function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
Invoke-Refresh -Quiet; Wait-J
$item = @($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0]
"before: '$($item.Name)' here=$($item.Here); names file exists: $(Test-Path $script:NamesPath) ($script:NamesPath)"
# Drive the real dialog: once it is up, type a name and press Save.
$script:T2 = New-Object System.Windows.Threading.DispatcherTimer
$script:T2.Interval = [TimeSpan]::FromMilliseconds(300)
$script:T2.Add_Tick({
    if ($ui.DialogLayer.Visibility -eq 'Visible') {
        $script:T2.Stop()
        "   dialog: '$($ui.DlgTitle.Text)' input visible: $($ui.DlgInput.Visibility) prefilled: '$($ui.DlgInput.Text)'"
        $ui.DlgInput.Text = 'Office'
        $ui.DlgPrimary.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
    }
})
$script:T2.Start()
try {
    $mi = @((New-AccountMenu $item).Items | ? { $_.Header -eq 'Rename' })[0]
    $mi.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent)))
} catch { "ERROR: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
"after: '$(@($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0].Name)'; names file: $(if (Test-Path $script:NamesPath) { Get-Content $script:NamesPath -Raw } else { 'missing' })"
Invoke-Refresh; Wait-J
"after a refresh: '$(@($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0].Name)'"
$now = @($ui.AccountList.ItemsSource | ? { $_.Id -eq $A })[0].Name
$(if ($now -eq 'Office' -and (Get-Content $script:NamesPath -Raw) -match 'Office') { 'PASS' } else { 'FAIL' }) + ' the new name is saved and still there after a refresh'
$script:Win.Close()
