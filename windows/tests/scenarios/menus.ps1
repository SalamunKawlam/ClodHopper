function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Snap($el, $path) { $b = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]($el.ActualWidth*2)), ([int]($el.ActualHeight*2)), 192, 192, ([System.Windows.Media.PixelFormats]::Pbgra32); $b.Render($el); $e = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($b)); $f=[IO.File]::Create($path); $e.Save($f); $f.Close() }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.Show()
$D = Split-Path $env:USERPROFILE   # pictures go in the test's own folder
$ui.ModeBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
# the open menu, found through its popup
$m1 = New-Object System.Windows.Controls.ContextMenu; $m1.Style = $script:Win.FindResource('Menu')
foreach ($k in $SwitchModes.Keys) { [void]$m1.Items.Add((New-MenuEntry $SwitchModes[$k].Name 'Set-SwitchMode' $k -Icon $(if ($k -eq 'ask') { [string][char]0xE73E } else { ' ' }))) }
Open-Menu $m1 $ui.ModeBtn; Pump 500; Snap $m1 "$D\r-menu1.png"; $m1.IsOpen = $false
$it = @($ui.AccountList.ItemsSource)[0]; $it.Saved = $true; $it.Here = $false
$m2 = New-AccountMenu $it; Open-Menu $m2 $ui.AddBtn; Pump 500; Snap $m2 "$D\r-menu2.png"; $m2.IsOpen = $false
'PASS menus drawn'
$script:Win.Close()
