function Wait-J { while ($script:Job) { Start-Sleep -Milliseconds 100; Update-Job } }
function Test-That($Ok, $What) { $(if ($Ok) { 'PASS' } else { 'FAIL' }) + " $What" }
function Row($Id) { @($ui.AccountList.ItemsSource | ? { $_.Id -eq $Id })[0] }
function Saved { Get-Content $script:LooksPath -Raw | ConvertFrom-Json }
$script:Win.Left = -20000; $script:Win.Show()

# As when the app is opened again: the accounts are known, the chats not yet.
Invoke-Refresh -Quiet; Wait-J; $script:State = $null; Update-Accounts
$rows = $ui.AccountList.ItemsSource; $first = @($rows)[0]
"before the check: $(($rows | % { "$($_.Name) $($_.Color) '$($_.Letter)'" }) -join '; ')"
Test-That (@($rows.Color | Sort-Object -Unique).Count -eq @($rows).Count -and $rows.Color -notcontains 'gray') 'every account has its own color, and gray only when picked'
$named = @($rows | ? { $script:Names[$_.Id] }); $plain = @($rows | ? { -not $script:Names[$_.Id] })
Test-That ($named.Count -and -not @($named | ? { $_.Letter -cne $_.Name.Substring(0, 1).ToUpper() -or $_.Glyph }).Count) 'a named account shows its first letter'
Test-That (-not @($plain | ? { $_.Letter -or -not $_.Glyph }).Count) 'an account without a name shows a person, not a letter'
$colors = $rows.Color -join ' '; $sub = $first.SkelVis
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
Update-Home; $ui.SyncTitle.Text = 'Checking your chats'
Invoke-Refresh -Quiet; Wait-J
if ($script:Motion) { Test-That ($first.SkelVis -eq 'Visible' -and $first.SubVis -eq 'Visible' -and $ui.SyncWas.Visibility -eq 'Visible' -and $ui.WasTitle.Text -eq 'Checking your chats') 'placeholders stay while the results fade in, so the window never blinks' }
Pump 700
Test-That (-not $script:Crossing -and $ui.SyncWas.Visibility -ne 'Visible' -and $ui.SyncProgress.Visibility -ne 'Visible' -and $ui.SyncTitle.Opacity -eq 1) 'and are gone after that'
Test-That ([object]::ReferenceEquals(@($ui.AccountList.ItemsSource)[0], $first) -and $sub -eq 'Visible' -and $first.SkelVis -ne 'Visible' -and $first.Sub -match '[1-9]\d* chat') "the check fills in the same rows instead of drawing new ones ($($first.Sub))"
# What is drawn, not only what the list holds
function Drawn($i, $Part) { $ui.AccountList.UpdateLayout(); $c = $ui.AccountList.ItemContainerGenerator.ContainerFromIndex($i); $c.ContentTemplate.FindName($Part, $c) }
$n = @($rows).Count
$bad = @(0..($n - 1) | ? { (Drawn $_ 'Skel').IsVisible -or -not (Drawn $_ 'Sub').IsVisible -or (Drawn $_ 'Sub').Opacity -ne 1 -or (Drawn $_ 'Sub').Text -notmatch '\d chat|Open its Code tab' })
Test-That (-not $bad.Count) "every row shows its chats, and no grey bar ($((Drawn 0 'Sub').Text))"
$first.Name = 'Changed'; $first.Sub = '9 chats'
Test-That ((Drawn 0 'Sub').Text -eq '9 chats') 'a change in a row is drawn at once'
Update-Accounts
Test-That (($ui.AccountList.ItemsSource.Color -join ' ') -eq $colors) 'and the colors stay'
Test-That ((Get-Initial ' "zoe') -ceq 'Z' -and (Get-Initial '3 cats') -ceq '3' -and (Get-Initial '  ') -eq '') 'the letter skips quotes and spaces'

# Drive the real dialog: pick a color and an icon, then Save or Cancel.
function Use-Dialog($Id, [scriptblock]$Do, $Button) {
    $script:Do = $Do; $script:Press = $Button
    $script:T2 = New-Object System.Windows.Threading.DispatcherTimer
    $script:T2.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:T2.Add_Tick({
        if ($ui.DialogLayer.Visibility -ne 'Visible') { return }
        $script:T2.Stop(); . $script:Do
        $script:Press.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
    })
    $script:T2.Start(); Invoke-Rename (Row $Id)
}
function Pick($Panel, $What) { @($Panel.Children | ? { $_.Uid -eq $What })[0].IsChecked = $true }
$id = $named[0].Id; $other = @($rows | ? { $_.Id -ne $id })[0]; $was = $other.Color
Use-Dialog $id { Pick $ui.DlgColors 'gray'; Pick $ui.DlgIcons 'star'; $script:Seen = "$($ui.DlgAvatar.Tag) $([bool]$ui.DlgLetter.Text) $($ui.DlgGlyph.Data.Bounds.Width -gt 5)" } $ui.DlgPrimary
Test-That ($script:Seen -eq 'gray False True') "the box shows the choice at once ($($script:Seen))"
Test-That ((Row $id).Color -eq 'gray' -and (Row $id).Glyph -and -not (Row $id).Letter) 'the row shows the picked color and icon'
Test-That ((Saved).$id.Color -eq 'gray' -and (Saved).$id.Icon -eq 'star' -and (Read-AccountLooks)[$id].Icon -eq 'star') 'the choice is saved'
Test-That ((Row $other.Id).Color -eq $was) 'other accounts keep theirs'
Use-Dialog $id { Pick $ui.DlgColors 'blue'; Pick $ui.DlgIcons '' } $ui.DlgSecondary
Test-That ((Row $id).Color -eq 'gray' -and (Saved).$id.Icon -eq 'star') 'Cancel changes nothing'
Use-Dialog $id { Pick $ui.DlgIcons ''; $ui.DlgInput.Text = 'zed' } $ui.DlgPrimary
Test-That ((Row $id).Letter -ceq 'Z' -and -not (Row $id).Glyph) 'back to a letter, of the new name'

# Every color and icon there is to pick
Test-That (-not @($LookColors | ? { -not $Palette.Contains("${_}Bg") -or -not $Palette.Contains("${_}Ink") }).Count -and -not @($LookIcons | ? { -not $IconShapes[$_] }).Count) 'every color and icon can be drawn'
$script:Wrong = @()
Use-Dialog $id {
    foreach ($c in $LookColors) { Pick $ui.DlgColors $c; if ($ui.DlgAvatar.Background.Color -ne [System.Windows.Media.ColorConverter]::ConvertFromString($Palette["${c}Bg"][0])) { $script:Wrong += $c } }
    foreach ($i in $LookIcons) { Pick $ui.DlgIcons $i; $b = $ui.DlgGlyph.Data.Bounds; if ($b.Left -lt 1 -or $b.Top -lt 1 -or $b.Right -gt 19 -or $b.Bottom -gt 19 -or $b.Width -lt 9) { $script:Wrong += "$i $b" } }
    $script:Win.Height = $script:Win.MinHeight; $script:Win.UpdateLayout(); $script:Spare = $ui.DialogLayer.ActualHeight - $ui.DialogCard.ActualHeight
    $script:PerRow = @($ui.DlgColors, $ui.DlgIcons | % { $p = $_; @($p.Children | % { $_.TranslatePoint((New-Object System.Windows.Point), $p).Y } | Group-Object | % { $_.Count }) -join ' ' }) -join ', '
} $ui.DlgSecondary
Test-That (-not $script:Wrong.Count) "each is shown when picked $($script:Wrong -join '; ')"
Test-That ($script:PerRow -eq '8 8, 8 8 8') "they fill whole rows ($($script:PerRow))"
Test-That ($script:Spare -ge 0) "the box fits the smallest window ($($script:Spare) left)"
Test-That ((Get-FreeColor 'orange', 'blue', 'green', 'purple', 'pink') -notin 'orange', 'blue', 'green', 'purple', 'pink', 'gray') 'a sixth account gets another color'

$gone = @($ui.AccountList.ItemsSource | ? { -not $_.Here })[0].Id
$script:TestAnswer = { [pscustomobject]@{ Ok = $true; Text = ''; Switch = $false } }
Invoke-DeleteAccount (Row $gone); Wait-J
Test-That (-not (Row $gone) -and -not (Saved).$gone -and @((Saved).PSObject.Properties).Count -eq @($rows).Count - 1) 'removing an account and its chats drops only its avatar'

# "Copy chats" clicked while the chats are still being checked
$script:State = $null; Invoke-Refresh -Quiet
$ui.OpenCopyPage.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
$early = $ui.CopyPage.Visibility; Wait-J; Pump 700
Test-That ($early -ne 'Visible' -and $ui.CopyPage.Visibility -eq 'Visible' -and -not $script:CopyNext) 'the copy page opens once the check is done'
$script:Win.Close()
