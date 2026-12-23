# Light, dark and "same as Windows": every named colour changes, also in menus and tips.
function Pump([int]$Ms) { $script:PF = New-Object System.Windows.Threading.DispatcherFrame; $pt = New-Object System.Windows.Threading.DispatcherTimer; $pt.Interval = [TimeSpan]::FromMilliseconds($Ms); $pt.Add_Tick({ $script:PF.Continue = $false }); $pt.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:PF); $pt.Stop() }
function Ok($cond, $what) { if ($cond) { "PASS $what" } else { "FAIL $what" } }
function Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Part($el, $name) { $el.ApplyTemplate() | Out-Null; $el.Template.FindName($name, $el) }
$script:PcDark = $false
function Test-WindowsDark { return $script:PcDark }
$script:Win.WindowStartupLocation='Manual'; $script:Win.Left=-20000; $script:Win.Top=-20000; $script:Win.ShowInTaskbar=$false; $script:Win.Show(); Pump 200
$bg = { $ui.RootGrid.Background.Color.ToString() }
Ok ((& $bg) -eq '#FFF3F3F3') 'starts light, as saved'
$light = $script:BarColor
Ok ($light -eq 0xE2EDFF) 'title bar has the colour of the cover'
Show-Page 'sync'; Ok ($script:BarColor -eq 0xF3F3F3) 'title bar follows the page'
Show-Page 'home'; Ok ($script:BarColor -eq $light) 'and goes back with it'
Set-Busy 'x' 'y'; Ok ($script:BarColor -ne $light) 'title bar dims with the window'; Clear-Busy; Ok ($script:BarColor -eq $light) 'and lights up again'
$ui.HomeScroll.ScrollToEnd(); Pump 100
Ok ($ui.HomeScroll.VerticalOffset -lt 130 -or $script:BarColor -eq 0xF3F3F3) 'title bar matches the page below the cover'
$ui.HomeScroll.ScrollToTop(); Pump 100
Set-Theme 'dark'; Pump 100
Ok ((& $bg) -eq '#FF202020' -and $script:BarColor -eq 0x1D2433) 'dark: window and title bar'
Ok ((Read-AppSettings).Theme -eq 'dark' -and (Read-AppSettings).SwitchSync -eq 'ask') 'theme is saved, other settings kept'
Ok ($ui.ThemeName.Text -eq 'Dark' -and $ui.AddBtn.Foreground.Color.ToString() -eq '#FFF3F3F3') 'card and buttons follow'
$menu = New-Menu; [void]$menu.Items.Add((New-MenuEntry 'Remove' 'Show-Page' 'home' -Danger)); [void]$menu.Items.Add((New-MenuEntry 'Plain' 'Show-Page' 'home'))
Open-Menu $menu $ui.ThemeBtn; Pump 200
Ok ((Part $menu 'box').Background.Color.ToString() -eq '#FF2B2B2B') 'menu is dark'
Ok ($menu.Items[1].Foreground.Color.ToString() -eq '#FFF3F3F3' -and $menu.Items[0].Foreground.Color.ToString() -eq '#FFFF8F85') 'menu text is light'
Ok ($ui.ThemeBtn.Background.Color.ToString() -eq '#FF444444') 'its button is lit'
$menu.IsOpen = $false; Pump 200
$tip = New-Object System.Windows.Controls.ToolTip; $tip.Content = 'x'; $ui.AddBtn.ToolTip = $tip; $tip.PlacementTarget = $ui.AddBtn; $tip.IsOpen = $true; Pump 200
Ok ([System.Windows.Media.VisualTreeHelper]::GetChild($tip, 0).Background.Color.ToString() -eq '#FF2B2B2B') 'tips are dark'
$tip.IsOpen = $false; $ui.AddBtn.ClearValue([System.Windows.FrameworkElement]::ToolTipProperty)
Ok (-not (@('RowBtn','Check','Switch','Field' | Where-Object { $c = New-Object $script:Win.FindResource($_).TargetType.FullName; $c.Style = $script:Win.FindResource($_); $ui.RootGrid.Children.Add($c) | Out-Null; $bad = $c.Foreground.Color.ToString() -ne '#FFF3F3F3'; $ui.RootGrid.Children.Remove($c); $bad }).Count)) 'cards, ticks, switches and fields have light text'
Show-Info 'ok'; Ok ($ui.InfoBar.Background.Color.ToString() -eq '#FF1F3A22') 'message bar is dark'
Set-DialogContent 'T' 'x' 'Delete' 'Cancel' $null -Danger
Ok ($ui.DlgPrimary.Background.Color.ToString() -eq '#FFC42B1C' -and $ui.DlgPrimary.Foreground.Color.ToString() -eq '#FFFFFFFF') 'red button keeps white text'
Set-DialogContent 'T' 'x' 'Go' 'Cancel' $null
Ok ($ui.DlgPrimary.Background.Color.ToString() -eq '#FF60CDFF' -and $ui.DlgPrimary.Foreground.Color.ToString() -eq '#FF000000') 'blue button has dark text'
Hide-Layer $ui.DialogLayer
Set-Theme 'system'; Ok ((& $bg) -eq '#FFF3F3F3') 'same as Windows: light'
$script:PcDark = $true; Update-Theme; Ok ((& $bg) -eq '#FF202020') 'same as Windows: goes dark with it'
Set-Theme 'light'; Ok ((& $bg) -eq '#FFF3F3F3' -and $ui.InfoBar.Background.Color.ToString() -eq '#FFDFF6DD') 'light stays light on a dark PC'
$script:Win.Close(); Stop-Worker