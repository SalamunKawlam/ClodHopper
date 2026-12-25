#requires -Version 5.1
<#
  ClodHopper: switch Claude Desktop between your accounts without
  signing out, and keep their Code-tab chats the same in every account.
  Open "ClodHopper.exe" (Build-Exe.ps1 makes it from these scripts).

  Built with WPF, which ships with Windows; Windows PowerShell 5.1 runs it.
  Unofficial. Not made or supported by Anthropic.
#>
param(
    # For testing: draw the window to a PNG instead of showing it.
    [string]$RenderTo,
    [ValidateSet('home', 'sync', 'copy', 'dialog', 'busy', 'deleted', 'deletedialog', 'loading', 'homeend', 'states')]
    [string]$RenderScene = 'home'
)

$ErrorActionPreference = 'Stop'
$script:Version = '1.6.8'      # Build-Exe.ps1 reads it here

# Started from PowerShell 7, this would use that one's modules, which Windows PowerShell can't load.
if ($env:PSModulePath -notlike "$PSHOME\Modules;*") { $env:PSModulePath = "$PSHOME\Modules;$env:PSModulePath" }

# Windows' compiler can't write to a folder with letters from outside this PC's own
# language (from the user's name, say). Its short name has none.
if ($env:TEMP -match '[^\x00-\x7F]') { try { $env:TEMP = $env:TMP = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($env:TEMP).ShortPath } catch { } }
# On some PCs folders have no short names. Then a folder that only this user can open does.
# Not for the exe, which has everything compiled already. The same is in docs\install.ps1.
if ($env:TEMP -match '[^\x00-\x7F]' -and -not ('ClaudeAccounts.Dpi' -as [type])) {
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $only = New-Object Security.AccessControl.DirectorySecurity
        $only.SetOwner($me); $only.SetAccessRuleProtection($true, $false)
        $only.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $me, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        $plain = Join-Path $env:ProgramData "ClodHopper-$me"
        [void][IO.Directory]::CreateDirectory($plain, $only)
        # One that someone else made first isn't safe to use.
        if ([IO.Directory]::GetAccessControl($plain).GetOwner([Security.Principal.SecurityIdentifier]) -eq $me) { $env:TEMP = $env:TMP = $plain }
    } catch { }
}

# Sharp text and icons at any display scaling: tell Windows this window draws
# itself at the monitor's real scale (otherwise Windows stretches a 100% image,
# which blurs it). Must happen before WPF loads.
try {
    [AppContext]::SetSwitch('Switch.System.Windows.DoNotScaleForDpiChanges', $false)
    if (-not ('ClaudeAccounts.Dpi' -as [type])) {
        Add-Type -TypeDefinition ([IO.File]::ReadAllText("$PSScriptRoot\Native.cs"))
    }
    [void][ClaudeAccounts.Dpi]::SetProcessDpiAwarenessContext([IntPtr](-4))   # per monitor, v2
} catch { }

# The exe shows a first picture of the window while the rest loads (Splash.cs).
$script:Splash = 'ClaudeAccounts.Splash' -as [type]
function Close-Splash { if ($script:Splash) { $script:Splash::Close() } }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
trap {
    Close-Splash
    if ($RenderTo) { [Console]::Error.WriteLine("$_ $($_.InvocationInfo.PositionMessage)"); exit 1 }   # a test mustn't wait for a click
    [void][System.Windows.MessageBox]::Show("Something went wrong:`n`n$($_.Exception.Message)", 'ClodHopper', 'OK', 'Error')
    exit 1
}
$CorePath = Join-Path $PSScriptRoot 'ClaudeAccountsCore.ps1'
. $CorePath

$script:Root = Get-ClaudeDataRoot
if (-not $script:Root) {
    Close-Splash
    [void][System.Windows.MessageBox]::Show("Claude Desktop hasn't been opened on this PC yet. Install it and open it once, then open ClodHopper again.", 'ClodHopper', 'OK', 'Information')
    exit 1
}
Initialize-SyncCore $script:Root

$Dot = [string][char]0x00B7

# ---------------------------------------------------------------------------
# Layout. Follows Windows 11 conventions: settings-style cards, the system
# accent colour for the one main action per screen, in-window dialogs.
# ---------------------------------------------------------------------------
# Hinting stays "Animated": "Fixed" smooths letters only sideways, so curves look jagged.
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ClodHopper" Width="680" Height="900" MinWidth="580" MinHeight="560"
        WindowStartupLocation="CenterScreen" Background="{DynamicResource Bg}"
        FontFamily="{DynamicResource Ui}" FontSize="14" Foreground="{DynamicResource Text}"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Ideal" TextOptions.TextRenderingMode="ClearType" TextOptions.TextHintingMode="Fixed">
  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <!-- Colours are named here and set by Update-Theme, from $Palette. -->

    <Style x:Key="Glyph" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="TextOptions.TextHintingMode" Value="Animated"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="FontSize" Value="16"/>
    </Style>
    <Style x:Key="Caption" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="{DynamicResource Dim}"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style x:Key="SectionTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,28,0,8"/>
    </Style>
    <Style x:Key="PageTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="24"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <!-- What the pictures at the top of the pages are made of -->
    <Geometry x:Key="Sunrise">F1 M-5.1,0.2 L-10.9,-65 A8.6,8.6 0 0 1 6.3,-65.6 L5.1,-0.2Z M-4.3,-2.8 L25.6,-55.2 A8.6,8.6 0 0 1 40,-45.8 L4.3,2.8Z M-2.3,-4.6 L54.3,-37.4 A8.6,8.6 0 0 1 62.2,-22 L2.3,4.6Z M0.4,-5.1 L59.7,-4.5 A8.6,8.6 0 0 1 58.5,12.7 L-0.4,5.1Z M3,-4.2 L58,31.4 A8.6,8.6 0 0 1 47.8,45.4 L-3,4.2Z M4.8,-1.8 L28.7,53.6 A8.6,8.6 0 0 1 12.5,59.5 L-4.8,1.8Z M5,1 L-4,65.8 A8.6,8.6 0 0 1 -20.9,62.5 L-5,-1Z M3.7,3.6 L-36.3,50.1 A8.6,8.6 0 0 1 -48.8,38.1 L-3.7,-3.6Z M1.2,5 L-61.7,23.1 A8.6,8.6 0 0 1 -65.6,6.3 L-1.2,-5Z M-1.7,4.9 L-58.8,-11.1 A8.6,8.6 0 0 1 -53.2,-27.4 L1.7,-4.9Z M-4,3.2 L-45.8,-44.6 A8.6,8.6 0 0 1 -32.2,-55.2 L4,-3.2Z</Geometry>
    <ControlTemplate x:Key="Bubble" TargetType="Control">
      <Canvas>
        <Path Fill="{DynamicResource Paper}" Data="M-13,-11 h26 a6,6 0 0 1 6,6 v9 a6,6 0 0 1 -6,6 h-16 l-8,7 v-7 h-2 a6,6 0 0 1 -6,-6 v-9 a6,6 0 0 1 6,-6 z"/>
        <Border Canvas.Left="-11" Canvas.Top="-5.5" Width="22" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
        <Border Canvas.Left="-11" Canvas.Top="1" Width="14" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
      </Canvas>
    </ControlTemplate>
    <!-- Where a chat is missing -->
    <ControlTemplate x:Key="NoBubble" TargetType="Control">
      <Path Stroke="#E08A63" StrokeThickness="1.5" StrokeDashArray="2.6 2.2" StrokeDashCap="Round" Data="M-13,-11 h26 a6,6 0 0 1 6,6 v9 a6,6 0 0 1 -6,6 h-16 l-8,7 v-7 h-2 a6,6 0 0 1 -6,-6 v-9 a6,6 0 0 1 6,-6 z"/>
    </ControlTemplate>
    <ControlTemplate x:Key="PersonCard" TargetType="Control">
      <Canvas>
        <Border Width="54" Height="110" CornerRadius="9" Background="{DynamicResource Paper}"/>
        <Path Canvas.Left="27" Canvas.Top="20" Fill="#D9623B" Data="M-5.5,-6 a5.5,5.5 0 1 1 11,0 a5.5,5.5 0 1 1 -11,0 z M-10,11 a10,8.5 0 0 1 20,0 q0,2 -2,2 h-16 q-2,0 -2,-2 z"/>
        <Border Canvas.Left="10" Canvas.Top="42" Width="34" Height="5" CornerRadius="2.5" Background="{DynamicResource Ink}"/>
      </Canvas>
    </ControlTemplate>
    <Style x:Key="ScenePart" TargetType="Control">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="IsHitTestVisible" Value="False"/>
    </Style>
    <!-- Where a part moves or grows, each state lists its own animations with
         this easing: WPF's automatic transitions skip moves and jump to the end. -->
    <CubicEase x:Key="Glide" EasingMode="EaseOut"/>
    <!-- Arrows are drawn shapes: text sits on whole pixels, so it can't glide -->
    <Style x:Key="Arrow" TargetType="Path">
      <Setter Property="Stroke" Value="{DynamicResource Text}"/>
      <Setter Property="StrokeThickness" Value="1.3"/>
      <Setter Property="StrokeStartLineCap" Value="Round"/>
      <Setter Property="StrokeEndLineCap" Value="Round"/>
      <Setter Property="StrokeLineJoin" Value="Round"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="RenderTransformOrigin" Value="0.5,0.5"/>
      <Setter Property="SnapsToDevicePixels" Value="False"/>
      <Setter Property="UseLayoutRounding" Value="False"/>
    </Style>
    <!-- Grey placeholder that gently pulses while something loads -->
    <Style x:Key="Skeleton" TargetType="Border">
      <Setter Property="Height" Value="10"/>
      <Setter Property="CornerRadius" Value="5"/>
      <Setter Property="Background" Value="{DynamicResource Groove}"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Style.Triggers>
        <Trigger Property="IsVisible" Value="True">
          <Trigger.EnterActions>
            <BeginStoryboard x:Name="pulse">
              <Storyboard RepeatBehavior="Forever" AutoReverse="True">
                <DoubleAnimation Storyboard.TargetProperty="Opacity" From="1" To="0.45" Duration="0:0:0.8"/>
              </Storyboard>
            </BeginStoryboard>
          </Trigger.EnterActions>
          <Trigger.ExitActions><RemoveStoryboard BeginStoryboardName="pulse"/></Trigger.ExitActions>
        </Trigger>
      </Style.Triggers>
    </Style>
    <!-- A button in a group overrides this to square off its inner corners. -->
    <CornerRadius x:Key="BtnCorner">4</CornerRadius>
    <!-- Spacing is in steps of 4, mostly 8. In a card: 16 at both sides, and the text
         starts 56 in, whether after an avatar (32 + 8) or an icon (20 + 20). -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource CardBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="6"/>
      <Setter Property="Padding" Value="16,12"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="MinHeight" Value="64"/>
    </Style>

    <!-- Keyboard focus ring. WPF only shows it when the keyboard is being used,
         so a mouse click never leaves a ring behind. -->
    <Style x:Key="FocusRing">
      <Setter Property="Control.Template">
        <Setter.Value>
          <ControlTemplate><Border BorderBrush="{DynamicResource Text}" BorderThickness="2" CornerRadius="6" Margin="-3" SnapsToDevicePixels="True"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="FocusRingInside">
      <Setter Property="Control.Template">
        <Setter.Value>
          <ControlTemplate><Border BorderBrush="{DynamicResource Text}" BorderThickness="2" CornerRadius="5" Margin="4,1" SnapsToDevicePixels="True"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Buttons. "ov" is a tint that fades in on hover and deepens on press;
         the label dims slightly while pressed. -->
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Background" Value="{DynamicResource BtnBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource BtnLine}"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Padding" Value="16,0"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="MinWidth" Value="96"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="all">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.04" Duration="0"/></Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.08" Duration="0"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.65" Duration="0"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="all" Storyboard.TargetProperty="Opacity" To="0.45" Duration="0"/></Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="{DynamicResource BtnCorner}"/>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="{DynamicResource BtnCorner}"/>
              <ContentPresenter x:Name="cp" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- The dots at the end of an account's row: joined to its button, or on their own -->
    <Style x:Key="MoreBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Tag" Value="more"/>
      <Setter Property="Content" Value="&#xE712;"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="MinWidth" Value="0"/>
      <Setter Property="Width" Value="32"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="ToolTip" Value="More options"/>
      <Setter Property="AutomationProperties.Name" Value="{Binding Name, StringFormat='More options for {0}'}"/>
    </Style>
    <Style x:Key="AccentBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="Foreground" Value="{DynamicResource OnAccent}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.1" Duration="0"/></Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.2" Duration="0"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.75" Duration="0"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="off" Storyboard.TargetProperty="Opacity" To="1" Duration="0"/></Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{TemplateBinding Background}" CornerRadius="{DynamicResource BtnCorner}"/>
              <Border x:Name="ov" Background="{DynamicResource AccentTint}" Opacity="0" CornerRadius="{DynamicResource BtnCorner}"/>
              <Border x:Name="off" Background="{DynamicResource AccentOff}" Opacity="0" CornerRadius="{DynamicResource BtnCorner}"/>
              <ContentPresenter x:Name="cp" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="LinkBtn" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Accent}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="all">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.05" Duration="0"/></Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.09" Duration="0"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.65" Duration="0"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="all" Storyboard.TargetProperty="Opacity" To="0.45" Duration="0"/></Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{TemplateBinding Background}" CornerRadius="4"/>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="4"/>
              <ContentPresenter x:Name="cp" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" HorizontalAlignment="Center"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="IconBtn" TargetType="Button" BasedOn="{StaticResource LinkBtn}">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Width" Value="32"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <!-- The buttons in the top bar: the menu, and the window's own. Tag: the Maximize button's state, see MaxButton.
         Padding: what Windows' own border covers of them, see Update-Bar.
         Their icons are drawn, with lines as thin as Windows' own: the font's ones get thick and blurry at this size. -->
    <Style x:Key="BarBtn" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Width" Value="46"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid Background="{TemplateBinding Background}">
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0"/>
              <ContentPresenter x:Name="icon" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <DataTrigger Binding="{Binding IsActive, RelativeSource={RelativeSource AncestorType=Window}}" Value="False"><Setter TargetName="icon" Property="Opacity" Value="0.5"/></DataTrigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.07"/><Setter TargetName="icon" Property="Opacity" Value="1"/></Trigger>
              <Trigger Property="Tag" Value="1"><Setter TargetName="ov" Property="Opacity" Value="0.07"/><Setter TargetName="icon" Property="Opacity" Value="1"/></Trigger>
              <Trigger Property="Tag" Value="2"><Setter TargetName="ov" Property="Opacity" Value="0.04"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.04"/></Trigger>
              <MultiTrigger>
                <MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="close"/></MultiTrigger.Conditions>
                <Setter TargetName="ov" Property="Background" Value="#C42B1C"/><Setter TargetName="ov" Property="Opacity" Value="1"/><Setter Property="Foreground" Value="#FFFFFF"/>
              </MultiTrigger>
              <MultiTrigger>
                <MultiTrigger.Conditions><Condition Property="IsPressed" Value="True"/><Condition Property="Tag" Value="close"/></MultiTrigger.Conditions>
                <Setter TargetName="ov" Property="Opacity" Value="0.85"/>
              </MultiTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- A whole card that opens another page; its arrow moves a little on hover -->
    <Style x:Key="RowBtn" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="all">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualState x:Name="Normal">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="go" Storyboard.TargetProperty="X" To="0" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="MouseOver">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.025" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="go" Storyboard.TargetProperty="X" To="4" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.25" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.05" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="go" Storyboard.TargetProperty="X" To="4" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.75" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="go" Storyboard.TargetProperty="X" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.45" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="6" MinHeight="64"/>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="6"/>
              <Grid x:Name="cp" Margin="17,13">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter VerticalAlignment="Center"/>
                <Path Grid.Column="1" Style="{StaticResource Arrow}" Data="M0,0 L4.5,4.5 L0,9" Margin="0,0,8,0">
                  <Path.RenderTransform><TranslateTransform x:Name="go"/></Path.RenderTransform>
                </Path>
              </Grid>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Check box (a whole row can be one) -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRingInside}"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualState x:Name="Normal">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="MouseOver">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.035" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.06" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleX" To="0.9" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleY" To="0.9" Duration="0:0:0.06" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="boxScale" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                </VisualStateGroup>
                <VisualStateGroup x:Name="CheckStates">
                  <VisualState x:Name="Unchecked">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="fill" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleX" To="0.4" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleY" To="0.4" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Indeterminate">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="fill" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="dash" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleX" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleY" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Checked">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="fill" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.18" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.18" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="markScale" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.18" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="4" Margin="4,1"/>
              <Grid Margin="{TemplateBinding Padding}">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Grid Width="20" Height="20" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
                  <Grid.RenderTransform><ScaleTransform x:Name="boxScale"/></Grid.RenderTransform>
                  <Border CornerRadius="4" BorderThickness="1" BorderBrush="{DynamicResource Edge}" Background="{DynamicResource FieldBg}"/>
                  <Border x:Name="fill" CornerRadius="4" Background="{DynamicResource Accent}" Opacity="0">
                    <Grid>
                    <Rectangle x:Name="dash" Width="10" Height="2" RadiusX="1" RadiusY="1" Fill="{DynamicResource OnAccent}" Opacity="0"/>
                    <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE73E;" FontSize="12" Foreground="{DynamicResource OnAccent}" RenderTransformOrigin="0.5,0.5"
                               HorizontalAlignment="Center" VerticalAlignment="Center">
                      <TextBlock.RenderTransform><ScaleTransform x:Name="markScale" ScaleX="0.4" ScaleY="0.4"/></TextBlock.RenderTransform>
                    </TextBlock>
                    </Grid>
                  </Border>
                </Grid>
                <ContentPresenter Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Center"/>
              </Grid>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- On/off switch with its label on the left (the whole row toggles it) -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid>
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualState x:Name="Normal">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="MouseOver">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.025" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleX" To="1.17" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleY" To="1.17" Duration="0:0:0.15" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.05" Duration="0:0:0.08" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleX" To="1.4" Duration="0:0:0.08" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleY" To="1.17" Duration="0:0:0.08" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobSize" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.12" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                </VisualStateGroup>
                <VisualStateGroup x:Name="CheckStates">
                  <VisualState x:Name="Unchecked">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="on" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobOn" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobMove" Storyboard.TargetProperty="X" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Indeterminate">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="on" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobOn" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobMove" Storyboard.TargetProperty="X" To="0" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                  <VisualState x:Name="Checked">
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="on" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobOn" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                      <DoubleAnimation Storyboard.TargetName="knobMove" Storyboard.TargetProperty="X" To="20" Duration="0:0:0.2" EasingFunction="{StaticResource Glide}"/>
                    </Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{DynamicResource Soft}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="6"/>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="6"/>
              <Grid Margin="16,12">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter VerticalAlignment="Center" Margin="0,0,16,0"/>
                <Grid Grid.Column="1" Width="40" Height="20" VerticalAlignment="Center">
                  <Border CornerRadius="10" BorderThickness="1" BorderBrush="{DynamicResource Edge}" Background="{DynamicResource FieldBg}"/>
                  <Border x:Name="on" CornerRadius="10" Background="{DynamicResource Accent}" Opacity="0"/>
                  <Grid Width="12" Height="12" HorizontalAlignment="Left" Margin="4,0,0,0" RenderTransformOrigin="0.5,0.5">
                    <Grid.RenderTransform>
                      <TransformGroup>
                        <ScaleTransform x:Name="knobSize"/>
                        <TranslateTransform x:Name="knobMove"/>
                      </TransformGroup>
                    </Grid.RenderTransform>
                    <Border CornerRadius="6" Background="{DynamicResource Dim}"/>
                    <Border x:Name="knobOn" CornerRadius="6" Background="{DynamicResource OnAccent}" Opacity="0"/>
                  </Grid>
                </Grid>
              </Grid>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Account chips on the copy page -->
    <!-- Half of the card on the copy page: picks the account to copy from, or to -->
    <Style x:Key="SideBtn" TargetType="Button">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Height" Value="70"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRingInside}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="all" Background="Transparent">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.035" Duration="0"/></Storyboard>
                  </VisualState>
                  <VisualState x:Name="Pressed">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.07" Duration="0"/></Storyboard>
                  </VisualState>
                  <VisualState x:Name="Disabled">
                    <Storyboard><DoubleAnimation Storyboard.TargetName="all" Storyboard.TargetProperty="Opacity" To="0.45" Duration="0"/></Storyboard>
                  </VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border Background="{TemplateBinding Background}" CornerRadius="5"/>
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="5"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- A list of chats: only the rows in view are drawn -->
    <Style x:Key="LongList" TargetType="ItemsControl">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="VirtualizingPanel.ScrollUnit" Value="Pixel"/>
      <Setter Property="ItemsPanel">
        <Setter.Value><ItemsPanelTemplate><VirtualizingStackPanel RenderOptions.ClearTypeHint="Enabled"/></ItemsPanelTemplate></Setter.Value>
      </Setter>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ItemsControl">
            <ScrollViewer CanContentScroll="True" VerticalScrollBarVisibility="Auto" Focusable="False" Margin="{TemplateBinding Padding}">
              <ScrollViewer.Template>
                <ControlTemplate TargetType="ScrollViewer">
                  <Grid>
                    <ScrollContentPresenter CanContentScroll="{TemplateBinding CanContentScroll}"/>
                    <ScrollBar x:Name="PART_VerticalScrollBar" HorizontalAlignment="Right" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Value="{Binding VerticalOffset, RelativeSource={RelativeSource TemplatedParent}, Mode=OneWay}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"/>
                  </Grid>
                </ControlTemplate>
              </ScrollViewer.Template>
              <ItemsPresenter/>
            </ScrollViewer>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Avatars: a soft circle with a letter or an icon. Tag is the colour. -->
    <Style x:Key="Avatar" TargetType="Border">
      <Setter Property="Width" Value="32"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="CornerRadius" Value="16"/>
      <Setter Property="Background" Value="{DynamicResource GrayBg}"/>
      <Setter Property="TextElement.Foreground" Value="{DynamicResource GrayInk}"/>
      <Style.Triggers>
        <Trigger Property="Tag" Value="orange"><Setter Property="Background" Value="{DynamicResource OrangeBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource OrangeInk}"/></Trigger>
        <Trigger Property="Tag" Value="blue"><Setter Property="Background" Value="{DynamicResource BlueBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource BlueInk}"/></Trigger>
        <Trigger Property="Tag" Value="green"><Setter Property="Background" Value="{DynamicResource GreenBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource GreenInk}"/></Trigger>
        <Trigger Property="Tag" Value="purple"><Setter Property="Background" Value="{DynamicResource PurpleBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource PurpleInk}"/></Trigger>
        <Trigger Property="Tag" Value="pink"><Setter Property="Background" Value="{DynamicResource PinkBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource PinkInk}"/></Trigger>
        <Trigger Property="Tag" Value="red"><Setter Property="Background" Value="{DynamicResource RedBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource RedInk}"/></Trigger>
        <Trigger Property="Tag" Value="amber"><Setter Property="Background" Value="{DynamicResource AmberBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource AmberInk}"/></Trigger>
        <Trigger Property="Tag" Value="yellow"><Setter Property="Background" Value="{DynamicResource YellowBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource YellowInk}"/></Trigger>
        <Trigger Property="Tag" Value="lime"><Setter Property="Background" Value="{DynamicResource LimeBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource LimeInk}"/></Trigger>
        <Trigger Property="Tag" Value="teal"><Setter Property="Background" Value="{DynamicResource TealBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource TealInk}"/></Trigger>
        <Trigger Property="Tag" Value="cyan"><Setter Property="Background" Value="{DynamicResource CyanBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource CyanInk}"/></Trigger>
        <Trigger Property="Tag" Value="indigo"><Setter Property="Background" Value="{DynamicResource IndigoBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource IndigoInk}"/></Trigger>
        <Trigger Property="Tag" Value="magenta"><Setter Property="Background" Value="{DynamicResource MagentaBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource MagentaInk}"/></Trigger>
        <Trigger Property="Tag" Value="brown"><Setter Property="Background" Value="{DynamicResource BrownBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource BrownInk}"/></Trigger>
        <Trigger Property="Tag" Value="slate"><Setter Property="Background" Value="{DynamicResource SlateBg}"/><Setter Property="TextElement.Foreground" Value="{DynamicResource SlateInk}"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="Letter" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="HorizontalAlignment" Value="Center"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <!-- An avatar's icon: thick lines, drawn on a 20 x 20 grid -->
    <Style x:Key="LookIcon" TargetType="Path">
      <Setter Property="Width" Value="20"/>
      <Setter Property="Height" Value="20"/>
      <Setter Property="Stroke" Value="{Binding (TextElement.Foreground), RelativeSource={RelativeSource Self}}"/>
      <Setter Property="StrokeThickness" Value="2.2"/>
      <Setter Property="StrokeStartLineCap" Value="Round"/>
      <Setter Property="StrokeEndLineCap" Value="Round"/>
      <Setter Property="StrokeLineJoin" Value="Round"/>
      <Setter Property="HorizontalAlignment" Value="Center"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="LayoutTransform"><Setter.Value><ScaleTransform ScaleX="0.9" ScaleY="0.9"/></Setter.Value></Setter>
    </Style>
    <Style x:Key="AvatarFocus">
      <Setter Property="Control.Template">
        <Setter.Value>
          <ControlTemplate><Border BorderBrush="{DynamicResource Text}" BorderThickness="2" CornerRadius="21" Margin="-3"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Which accounts have a chat: filled where it is, hollow where it isn't, with a
         dot where newer messages are missing. Tag "all" or "none" shows how it would be. -->
    <Style x:Key="Presence" TargetType="ItemsControl">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="ItemsPanel">
        <Setter.Value><ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate></Setter.Value>
      </Setter>
      <Setter Property="ItemTemplate">
        <Setter.Value>
          <DataTemplate>
            <Grid Width="24" Height="24" Margin="6,0,0,0" Background="Transparent" ToolTip="{Binding Tip}">
              <Ellipse Margin="1" Stroke="{DynamicResource Edge}" StrokeThickness="1" StrokeDashArray="2.4 2.4" SnapsToDevicePixels="False"/>
              <Grid TextElement.Foreground="{DynamicResource Dim}">
                <TextBlock Style="{StaticResource Letter}" FontSize="11" Text="{Binding Letter}"/>
                <Path Style="{StaticResource LookIcon}" Data="{Binding Glyph}"><Path.LayoutTransform><ScaleTransform ScaleX="0.6" ScaleY="0.6"/></Path.LayoutTransform></Path>
              </Grid>
              <Border x:Name="full" Style="{StaticResource Avatar}" Tag="{Binding Color}" Width="24" Height="24" CornerRadius="12" Opacity="{Binding Full, Mode=OneTime}">
                <Grid>
                  <TextBlock Style="{StaticResource Letter}" FontSize="12" Text="{Binding Letter}"/>
                  <Path Style="{StaticResource LookIcon}" Data="{Binding Glyph}"><Path.LayoutTransform><ScaleTransform ScaleX="0.7" ScaleY="0.7"/></Path.LayoutTransform></Path>
                </Grid>
              </Border>
              <Ellipse x:Name="late" Width="10" Height="10" Margin="0,0,-3,-2" HorizontalAlignment="Right" VerticalAlignment="Bottom" Fill="{DynamicResource Amber}" Stroke="{DynamicResource CardBg}" StrokeThickness="2" Opacity="{Binding Late, Mode=OneTime}" SnapsToDevicePixels="False"/>
            </Grid>
            <DataTemplate.Triggers>
              <MultiDataTrigger>
                <MultiDataTrigger.Conditions>
                  <Condition Binding="{Binding Tag, RelativeSource={RelativeSource AncestorType=ItemsControl}}" Value="all"/>
                  <Condition Binding="{Binding Stay}" Value="False"/>
                </MultiDataTrigger.Conditions>
                <MultiDataTrigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="full" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.18"/>
                  <DoubleAnimation Storyboard.TargetName="late" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></MultiDataTrigger.EnterActions>
                <MultiDataTrigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="full" Storyboard.TargetProperty="Opacity" Duration="0:0:0.18"/>
                  <DoubleAnimation Storyboard.TargetName="late" Storyboard.TargetProperty="Opacity" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></MultiDataTrigger.ExitActions>
              </MultiDataTrigger>
              <DataTrigger Binding="{Binding Tag, RelativeSource={RelativeSource AncestorType=ItemsControl}}" Value="none">
                <DataTrigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="full" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.18"/>
                  <DoubleAnimation Storyboard.TargetName="late" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></DataTrigger.EnterActions>
                <DataTrigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="full" Storyboard.TargetProperty="Opacity" Duration="0:0:0.18"/>
                  <DoubleAnimation Storyboard.TargetName="late" Storyboard.TargetProperty="Opacity" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></DataTrigger.ExitActions>
              </DataTrigger>
            </DataTemplate.Triggers>
          </DataTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- The avatar in an account's row: opens the box to change it -->
    <Style x:Key="AvatarBtn" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource AvatarFocus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid Background="Transparent">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.07" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Pressed"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.14" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Disabled"/>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <ContentPresenter/>
              <Ellipse x:Name="ov" Fill="{DynamicResource Tint}" Opacity="0"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Choices for an avatar: colours (Swatch), and a letter or icon (Mark). -->
    <Style x:Key="Swatch" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,14,4"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource AvatarFocus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Width="36" Height="36" Background="Transparent">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.07" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Pressed"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.14" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Disabled"/>
                </VisualStateGroup>
                <VisualStateGroup x:Name="CheckStates">
                  <VisualStateGroup.Transitions><VisualTransition GeneratedDuration="0:0:0.12"/></VisualStateGroup.Transitions>
                  <VisualState x:Name="Unchecked"/>
                  <VisualState x:Name="Indeterminate"/>
                  <VisualState x:Name="Checked"><Storyboard><DoubleAnimation Storyboard.TargetName="on" Storyboard.TargetProperty="Opacity" To="1" Duration="0"/></Storyboard></VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border x:Name="face" Style="{StaticResource Avatar}" Width="28" Height="28" CornerRadius="14" Tag="{TemplateBinding Tag}"/>
              <Ellipse x:Name="ov" Width="28" Height="28" Fill="{DynamicResource Tint}" Opacity="0"/>
              <Grid x:Name="on" Opacity="0">
                <Ellipse Stroke="{Binding (TextElement.Foreground), ElementName=face}" StrokeThickness="2"/>
                <Path Style="{StaticResource LookIcon}" Data="M4,10.5 L8,14.5 L16,5.5" StrokeThickness="2.8" Stroke="{Binding (TextElement.Foreground), ElementName=face}"><Path.LayoutTransform><ScaleTransform ScaleX="0.7" ScaleY="0.7"/></Path.LayoutTransform></Path>
              </Grid>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Mark" TargetType="RadioButton" BasedOn="{StaticResource Swatch}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Width="36" Height="36" Background="Transparent">
              <VisualStateManager.VisualStateGroups>
                <VisualStateGroup x:Name="CommonStates">
                  <VisualStateGroup.Transitions>
                    <VisualTransition GeneratedDuration="0:0:0.12"/>
                    <VisualTransition To="Pressed" GeneratedDuration="0:0:0.04"/>
                  </VisualStateGroup.Transitions>
                  <VisualState x:Name="Normal"/>
                  <VisualState x:Name="MouseOver"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.06" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Pressed"><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.12" Duration="0"/></Storyboard></VisualState>
                  <VisualState x:Name="Disabled"><Storyboard><DoubleAnimation Storyboard.TargetName="cp" Storyboard.TargetProperty="Opacity" To="0.35" Duration="0"/></Storyboard></VisualState>
                </VisualStateGroup>
                <VisualStateGroup x:Name="CheckStates">
                  <VisualStateGroup.Transitions><VisualTransition GeneratedDuration="0:0:0.12"/></VisualStateGroup.Transitions>
                  <VisualState x:Name="Unchecked"/>
                  <VisualState x:Name="Indeterminate"/>
                  <VisualState x:Name="Checked"><Storyboard><DoubleAnimation Storyboard.TargetName="face" Storyboard.TargetProperty="Opacity" To="1" Duration="0"/></Storyboard></VisualState>
                </VisualStateGroup>
              </VisualStateManager.VisualStateGroups>
              <Border x:Name="face" Style="{StaticResource Avatar}" Width="36" Height="36" CornerRadius="18" Tag="{TemplateBinding Tag}" Opacity="0"/>
              <Ellipse x:Name="ov" Fill="{DynamicResource Tint}" Opacity="0"/>
              <ContentPresenter x:Name="cp" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- A field with something at its sides overrides this to leave room for it. -->
    <Thickness x:Key="FieldPad">10,0</Thickness>
    <Style x:Key="Field" TargetType="TextBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="MaxLength" Value="40"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="SelectionBrush" Value="{DynamicResource Accent}"/>
      <!-- Without this the blinking cursor is black, also on a dark field -->
      <Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Grid>
              <Border x:Name="bg" Background="{DynamicResource FieldBg}" BorderBrush="{DynamicResource Groove}" BorderThickness="1" CornerRadius="4"/>
              <Border Height="1" Background="{DynamicResource Edge}" VerticalAlignment="Bottom" Margin="2,0"/>
              <Border x:Name="line" Height="2" Background="{DynamicResource Accent}" CornerRadius="1" VerticalAlignment="Bottom" Margin="1,0" RenderTransformOrigin="0.5,0.5" Opacity="0">
                <Border.RenderTransform><ScaleTransform x:Name="grow" ScaleX="0.6"/></Border.RenderTransform>
              </Border>
              <ScrollViewer x:Name="PART_ContentHost" Margin="{DynamicResource FieldPad}" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bg" Property="Background" Value="{DynamicResource FieldHover}"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="bg" Property="Background" Value="{DynamicResource FieldBg}"/>
                <Trigger.EnterActions>
                  <BeginStoryboard>
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="line" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.08"/>
                      <DoubleAnimation Storyboard.TargetName="grow" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.16"/>
                    </Storyboard>
                  </BeginStoryboard>
                </Trigger.EnterActions>
                <Trigger.ExitActions>
                  <BeginStoryboard>
                    <Storyboard>
                      <DoubleAnimation Storyboard.TargetName="line" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.1"/>
                      <DoubleAnimation Storyboard.TargetName="grow" Storyboard.TargetProperty="ScaleX" To="0.6" Duration="0:0:0.1"/>
                    </Storyboard>
                  </BeginStoryboard>
                </Trigger.ExitActions>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Menu -->
    <Style x:Key="Menu" TargetType="ContextMenu">
      <Setter Property="FontFamily" Value="{DynamicResource Ui}"/>
      <Setter Property="TextOptions.TextRenderingMode" Value="ClearType"/>
      <Setter Property="TextOptions.TextHintingMode" Value="Fixed"/>
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border x:Name="box" Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Groove}" BorderThickness="1" CornerRadius="8" Padding="4" Margin="0,4,10,12">
              <Border.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="3" Direction="270" Opacity="0.14"/></Border.Effect>
              <Border.RenderTransform><TranslateTransform x:Name="drop"/></Border.RenderTransform>
              <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Cycle" RenderOptions.ClearTypeHint="Enabled"/>
            </Border>
            <ControlTemplate.Triggers>
              <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                <BeginStoryboard>
                  <Storyboard>
                    <DoubleAnimation Storyboard.TargetName="box" Storyboard.TargetProperty="Opacity" From="0" To="1" Duration="0:0:0.1"/>
                    <DoubleAnimation Storyboard.TargetName="drop" Storyboard.TargetProperty="Y" From="-8" To="0" Duration="0:0:0.16">
                      <DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction>
                    </DoubleAnimation>
                  </Storyboard>
                </BeginStoryboard>
              </EventTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="MenuEntry" TargetType="MenuItem">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Grid Background="Transparent" MinWidth="164">
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="4"/>
              <Grid x:Name="cp" Margin="12,8,16,8">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <TextBlock Style="{StaticResource Glyph}" Text="{TemplateBinding Icon}" FontSize="14" Width="28" x:Name="ic"/>
                <ContentPresenter Grid.Column="1" ContentSource="Header" TextElement.FontSize="14"/>
              </Grid>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.05" Duration="0:0:0.08"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="cp" Property="Opacity" Value="0.7"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- An account in a menu: its avatar and name, and a tick at the one picked now -->
    <Style x:Key="PickEntry" TargetType="MenuItem" BasedOn="{StaticResource MenuEntry}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Grid Background="Transparent">
              <Border x:Name="ov" Background="{DynamicResource Tint}" Opacity="0" CornerRadius="4"/>
              <Grid x:Name="cp" Margin="8,6,12,6">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter ContentSource="Header" TextElement.FontSize="14"/>
                <TextBlock x:Name="tick" Grid.Column="1" Style="{StaticResource Glyph}" Text="&#xE73E;" FontSize="14" Margin="16,0,0,0" Visibility="Hidden"/>
              </Grid>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="tick" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsHighlighted" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0.05" Duration="0:0:0.08"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="ov" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="cp" Property="Opacity" Value="0.7"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Slim scroll bar: gets wider and darker under the mouse; clicking beside
         the handle moves a page. -->
    <Style x:Key="ScrollPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template">
        <Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="12"/>
      <Setter Property="MinWidth" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
                <Track.Thumb>
                  <Thumb MinHeight="28">
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Grid Background="Transparent">
                          <VisualStateManager.VisualStateGroups>
                            <VisualStateGroup x:Name="CommonStates">
                              <VisualStateGroup.Transitions><VisualTransition GeneratedDuration="0:0:0.12"/></VisualStateGroup.Transitions>
                              <VisualState x:Name="Normal"/>
                              <VisualState x:Name="MouseOver">
                                <Storyboard>
                                  <DoubleAnimation Storyboard.TargetName="bar" Storyboard.TargetProperty="Width" To="6" Duration="0"/>
                                  <DoubleAnimation Storyboard.TargetName="bar" Storyboard.TargetProperty="Opacity" To="0.45" Duration="0"/>
                                </Storyboard>
                              </VisualState>
                              <VisualState x:Name="Pressed">
                                <Storyboard>
                                  <DoubleAnimation Storyboard.TargetName="bar" Storyboard.TargetProperty="Width" To="6" Duration="0"/>
                                  <DoubleAnimation Storyboard.TargetName="bar" Storyboard.TargetProperty="Opacity" To="0.6" Duration="0"/>
                                </Storyboard>
                              </VisualState>
                              <VisualState x:Name="Disabled"/>
                            </VisualStateGroup>
                          </VisualStateManager.VisualStateGroups>
                          <Border x:Name="bar" Width="3" CornerRadius="3" Background="{DynamicResource Text}" Opacity="0.28" Margin="0,2" HorizontalAlignment="Center"/>
                        </Grid>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="FontFamily" Value="{DynamicResource Ui}"/>
      <Setter Property="TextOptions.TextRenderingMode" Value="ClearType"/>
      <Setter Property="TextOptions.TextHintingMode" Value="Fixed"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="HasDropShadow" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToolTip">
            <Border Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Groove}" BorderThickness="1" CornerRadius="4" Padding="9,5,9,6" MaxWidth="380">
              <ContentPresenter RenderOptions.ClearTypeHint="Enabled">
                <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <!-- ClearTypeHint: with its own top bar the window counts as see-through, and
       Windows then draws text less sharply unless told that what is behind it is solid.
       (Anything that scrolls, or has a shadow, has to be told again.) -->
  <Grid x:Name="RootGrid" Background="{DynamicResource Bg}" RenderOptions.ClearTypeHint="Enabled">
    <Grid.RowDefinitions>
      <RowDefinition x:Name="BarRow" Height="32"/>
      <RowDefinition Height="*"/>
    </Grid.RowDefinitions>

    <!-- ============ Top bar: the menu (or Back), and the window's buttons ============ -->
    <Border x:Name="TopBar">
      <!-- In the corner, and the same size as the window's buttons -->
      <Button x:Name="MenuBtn" Style="{StaticResource BarBtn}" Focusable="True" FocusVisualStyle="{StaticResource FocusRingInside}" HorizontalAlignment="Left" AutomationProperties.Name="Menu">
        <Grid Width="14" Height="11">
          <Grid x:Name="MenuLines">
            <Rectangle Height="1" Fill="{DynamicResource Text}" VerticalAlignment="Top"/>
            <Rectangle Height="1" Fill="{DynamicResource Text}" Margin="0,5,0,0" VerticalAlignment="Top"/>
            <Rectangle Height="1" Fill="{DynamicResource Text}" Margin="0,10,0,0" VerticalAlignment="Top"/>
          </Grid>
          <!-- On every other page the button goes back -->
          <Path x:Name="BackArrow" Data="M13.5,5.5 H0.8 M5.5,0.8 L0.8,5.5 L5.5,10.2" Stroke="{DynamicResource Text}" StrokeThickness="1" Opacity="0" SnapsToDevicePixels="False">
            <Path.RenderTransform><TranslateTransform x:Name="BackMove"/></Path.RenderTransform>
          </Path>
          <!-- An update is out -->
          <Ellipse x:Name="MenuDot" Width="6" Height="6" Margin="0,-3,-8,0" HorizontalAlignment="Right" VerticalAlignment="Top" Fill="#D9623B" Visibility="Collapsed"/>
        </Grid>
      </Button>
    </Border>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Panel.ZIndex="1">
      <Button x:Name="BarMin" Style="{StaticResource BarBtn}" AutomationProperties.Name="Minimize">
        <Rectangle Width="10" Height="1" Fill="{DynamicResource Text}"/>
      </Button>
      <Button x:Name="BarMax" Style="{StaticResource BarBtn}" AutomationProperties.Name="Maximize">
        <Grid Width="10" Height="10">
          <Border x:Name="MaxIcon" BorderBrush="{DynamicResource Text}" BorderThickness="1" CornerRadius="1.5"/>
          <Grid x:Name="RestoreIcon" Visibility="Collapsed">
            <Border Margin="2,0,0,2" BorderBrush="{DynamicResource Text}" BorderThickness="0,1,1,0" CornerRadius="0,2.5,0,0"/>
            <Border Margin="0,2,2,0" BorderBrush="{DynamicResource Text}" BorderThickness="1" CornerRadius="1.5"/>
          </Grid>
        </Grid>
      </Button>
      <Button x:Name="BarClose" Style="{StaticResource BarBtn}" Tag="close" AutomationProperties.Name="Close">
        <Path Width="10" Height="10" Data="M0,0 L10,10 M10,0 L0,10" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1" SnapsToDevicePixels="False"/>
      </Button>
    </StackPanel>

    <!-- ============ Home ============ -->
    <Grid x:Name="HomePage" Grid.Row="1">
      <Grid.RowDefinitions>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <ScrollViewer x:Name="HomeScroll" VerticalScrollBarVisibility="Auto" Focusable="False">
        <!-- The scroll bar lies over the page, so the cover reaches the window's edge. -->
        <ScrollViewer.Template>
          <ControlTemplate TargetType="ScrollViewer">
            <Grid>
              <ScrollContentPresenter x:Name="PART_ScrollContentPresenter"/>
              <ScrollBar x:Name="PART_VerticalScrollBar" HorizontalAlignment="Right" Minimum="0" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}"
                         Value="{Binding VerticalOffset, Mode=OneWay, RelativeSource={RelativeSource TemplatedParent}}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"/>
            </Grid>
          </ControlTemplate>
        </ScrollViewer.Template>
        <StackPanel RenderOptions.ClearTypeHint="Enabled">
          <!-- Cover: a burst rises behind the hills while two accounts pass
               chats over it. It plays once when the window opens and after
               something was done (Start-Cover), then rests. -->
          <Grid x:Name="Cover" Height="176" Background="{DynamicResource Sky}" ClipToBounds="True" SnapsToDevicePixels="False" UseLayoutRounding="False">
            <Grid.Resources>
              <PathGeometry x:Key="FlyRight" Figures="M142,22 C205,22 253,42 253,84"/>
              <PathGeometry x:Key="FlyLeft" Figures="M253,84 C253,42 205,22 142,22 C79,22 31,46 31,92"/>
              <PathGeometry x:Key="FlyHome" Figures="M31,92 C31,46 79,22 142,22"/>
              <Storyboard x:Key="CoverPlay" FillBehavior="Stop">
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleAMove" Storyboard.TargetProperty="X" Source="X" PathGeometry="{StaticResource FlyRight}" BeginTime="0:0:0" Duration="0:0:3.6" AccelerationRatio="0.45" DecelerationRatio="0.15"/>
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleAMove" Storyboard.TargetProperty="Y" Source="Y" PathGeometry="{StaticResource FlyRight}" BeginTime="0:0:0" Duration="0:0:3.6" AccelerationRatio="0.45" DecelerationRatio="0.15"/>
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleAMove" Storyboard.TargetProperty="X" Source="X" PathGeometry="{StaticResource FlyHome}" BeginTime="0:0:8" Duration="0:0:3.8" AccelerationRatio="0.15" DecelerationRatio="0.6"/>
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleAMove" Storyboard.TargetProperty="Y" Source="Y" PathGeometry="{StaticResource FlyHome}" BeginTime="0:0:8" Duration="0:0:3.8" AccelerationRatio="0.15" DecelerationRatio="0.6"/>
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleBMove" Storyboard.TargetProperty="X" Source="X" PathGeometry="{StaticResource FlyLeft}" BeginTime="0:0:3" Duration="0:0:5.6" AccelerationRatio="0.25" DecelerationRatio="0.25"/>
                  <DoubleAnimationUsingPath Storyboard.TargetName="BubbleBMove" Storyboard.TargetProperty="Y" Source="Y" PathGeometry="{StaticResource FlyLeft}" BeginTime="0:0:3" Duration="0:0:5.6" AccelerationRatio="0.25" DecelerationRatio="0.25"/>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleA" Storyboard.TargetProperty="Opacity">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.1" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.6" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.5" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleASize" Storyboard.TargetProperty="ScaleX">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:2.8" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.6" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:9" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleASize" Storyboard.TargetProperty="ScaleY">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:2.8" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.6" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:9" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleB" Storyboard.TargetProperty="Opacity">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="0"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.5" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.1" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.6" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleBSize" Storyboard.TargetProperty="ScaleX">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:4" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:7.8" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.6" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleBSize" Storyboard.TargetProperty="ScaleY">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:4" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:7.8" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.6" Value="0.5"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="RightSize" Storyboard.TargetProperty="ScaleX">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.3" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.65" Value="1.06"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:4.2" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="RightSize" Storyboard.TargetProperty="ScaleY">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.3" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:3.65" Value="1.06"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:4.2" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="LeftSize" Storyboard.TargetProperty="ScaleX">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.3" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.65" Value="1.06"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:9.2" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="LeftSize" Storyboard.TargetProperty="ScaleY">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="1"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.3" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:8.65" Value="1.06"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:9.2" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
              </Storyboard>
              <Storyboard x:Key="CoverRise" FillBehavior="Stop">
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="SunMove" Storyboard.TargetProperty="Y">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="100"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:1.8" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="LeftMove" Storyboard.TargetProperty="Y">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="90"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:0.5" Value="90"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:1.4" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="RightMove" Storyboard.TargetProperty="Y">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="90"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:0.7" Value="90"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:1.6" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="BubbleA" Storyboard.TargetProperty="Opacity">
                    <DiscreteDoubleKeyFrame KeyTime="0:0:0" Value="0"/>
                    <EasingDoubleKeyFrame KeyTime="0:0:1.4" Value="0"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                    <EasingDoubleKeyFrame KeyTime="0:0:2.2" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame>
                  </DoubleAnimationUsingKeyFrames>
              </Storyboard>
            </Grid.Resources>
            <Canvas Width="284" HorizontalAlignment="Right" Margin="0,16,28,0">
              <Path Canvas.Left="142" Canvas.Top="125" Fill="#D9623B" Data="{StaticResource Sunrise}">
                <Path.RenderTransform>
                  <TransformGroup><RotateTransform x:Name="SunTurn"/><TranslateTransform x:Name="SunMove"/></TransformGroup>
                </Path.RenderTransform>
              </Path>
            </Canvas>
            <Path Fill="{DynamicResource Hill}" Stretch="Fill" Height="62" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,138 C110,124 220,118 330,116 C450,113 560,126 664,98 L664,160 Z"/>
            <Canvas Width="284" HorizontalAlignment="Right" Margin="0,16,28,0">
                  <Canvas Canvas.Left="4" Canvas.Top="80">
                    <Canvas.RenderTransform>
                      <TransformGroup><ScaleTransform x:Name="LeftSize" CenterX="27" CenterY="80"/><TranslateTransform x:Name="LeftMove"/></TransformGroup>
                    </Canvas.RenderTransform>
                    <Border Width="54" Height="110" CornerRadius="9" Background="{DynamicResource Paper}"/>
                    <Path Canvas.Left="27" Canvas.Top="20" Fill="#D9623B" Data="M-5.5,-6 a5.5,5.5 0 1 1 11,0 a5.5,5.5 0 1 1 -11,0 z M-10,11 a10,8.5 0 0 1 20,0 q0,2 -2,2 h-16 q-2,0 -2,-2 z"/>
                    <Border Canvas.Left="10" Canvas.Top="42" Width="34" Height="5" CornerRadius="2.5" Background="{DynamicResource Ink}"/>
                    <Border Canvas.Left="10" Canvas.Top="52" Width="24" Height="5" CornerRadius="2.5" Background="{DynamicResource Ink}"/>
                  </Canvas>
                  <Canvas Canvas.Left="226" Canvas.Top="68">
                    <Canvas.RenderTransform>
                      <TransformGroup><ScaleTransform x:Name="RightSize" CenterX="27" CenterY="80"/><TranslateTransform x:Name="RightMove"/></TransformGroup>
                    </Canvas.RenderTransform>
                    <Border Width="54" Height="110" CornerRadius="9" Background="{DynamicResource Paper}"/>
                    <Path Canvas.Left="27" Canvas.Top="20" Fill="#D9623B" Data="M-5.5,-6 a5.5,5.5 0 1 1 11,0 a5.5,5.5 0 1 1 -11,0 z M-10,11 a10,8.5 0 0 1 20,0 q0,2 -2,2 h-16 q-2,0 -2,-2 z"/>
                    <Border Canvas.Left="10" Canvas.Top="42" Width="34" Height="5" CornerRadius="2.5" Background="{DynamicResource Ink}"/>
                    <Border Canvas.Left="10" Canvas.Top="52" Width="24" Height="5" CornerRadius="2.5" Background="{DynamicResource Ink}"/>
                  </Canvas>
            </Canvas>
            <Path Fill="{DynamicResource Bg}" Stretch="Fill" Height="34" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,150 C150,138 260,156 390,146 C500,138 590,124 664,132 L664,160 Z"/>
            <Canvas Width="284" HorizontalAlignment="Right" Margin="0,16,28,0">
                  <Canvas x:Name="BubbleA" Opacity="1">
                    <Canvas.RenderTransform>
                      <TransformGroup><ScaleTransform x:Name="BubbleASize"/><TranslateTransform x:Name="BubbleAMove" X="142" Y="22"/></TransformGroup>
                    </Canvas.RenderTransform>
                    <Path Fill="{DynamicResource Paper}" Data="M-13,-11 h26 a6,6 0 0 1 6,6 v9 a6,6 0 0 1 -6,6 h-16 l-8,7 v-7 h-2 a6,6 0 0 1 -6,-6 v-9 a6,6 0 0 1 6,-6 z"/>
                    <Border Canvas.Left="-11" Canvas.Top="-5.5" Width="22" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
                    <Border Canvas.Left="-11" Canvas.Top="1" Width="14" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
                  </Canvas>
                  <Canvas x:Name="BubbleB" Opacity="0">
                    <Canvas.RenderTransform>
                      <TransformGroup><ScaleTransform x:Name="BubbleBSize"/><TranslateTransform x:Name="BubbleBMove" X="142" Y="22"/></TransformGroup>
                    </Canvas.RenderTransform>
                    <Path Fill="{DynamicResource Paper}" Data="M-13,-11 h26 a6,6 0 0 1 6,6 v9 a6,6 0 0 1 -6,6 h-16 l-8,7 v-7 h-2 a6,6 0 0 1 -6,-6 v-9 a6,6 0 0 1 6,-6 z"/>
                    <Border Canvas.Left="-11" Canvas.Top="-5.5" Width="22" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
                    <Border Canvas.Left="-11" Canvas.Top="1" Width="14" Height="3.6" CornerRadius="1.8" Background="#F2B08F"/>
                  </Canvas>
            </Canvas>
            <StackPanel Orientation="Horizontal" Margin="36,16,0,0" HorizontalAlignment="Left" VerticalAlignment="Top">
              <!-- The burst from the app's icon (assets\Icon.ps1) as a shape, so it's sharp at any scale -->
              <Path x:Name="LogoMark" Width="36" Height="36" Stretch="Uniform" Fill="#D9623B" Data="F1M12.97,14.2L12.76,13.32 12.65,12.34 12.67,11.33 12.84,10.3 13.17,9.29 13.66,8.31 14.31,7.39 15.11,6.54 16.07,5.79 17.16,5.16 18.37,4.66 19.59,4.34A1.54,1.54 0 0 1 20.26,7.35L19.22,7.54 18.35,7.82 17.58,8.19 16.9,8.64 16.32,9.15 15.83,9.72 15.45,10.33 15.17,10.98 14.99,11.64 14.91,12.33 14.92,13.03 15.03,13.8ZM13.13,13.41L13.6,12.64 14.22,11.87 14.95,11.17 15.79,10.57 16.74,10.08 17.78,9.74 18.9,9.54 20.06,9.51 21.27,9.65 22.49,9.98 23.69,10.49 24.78,11.12A1.54,1.54 0 0 1 23.13,13.72L22.26,13.12 21.45,12.7 20.64,12.42 19.84,12.26 19.07,12.21 18.32,12.27 17.62,12.43 16.97,12.69 16.37,13.04 15.82,13.46 15.34,13.96 14.87,14.59ZM13.8,12.97L14.68,12.76 15.66,12.65 16.67,12.67 17.7,12.84 18.71,13.17 19.69,13.66 20.61,14.31 21.46,15.11 22.21,16.07 22.84,17.16 23.34,18.37 23.66,19.59A1.54,1.54 0 0 1 20.65,20.26L20.46,19.22 20.18,18.35 19.81,17.58 19.36,16.9 18.85,16.32 18.28,15.83 17.67,15.45 17.02,15.17 16.36,14.99 15.67,14.91 14.97,14.92 14.2,15.03ZM14.59,13.13L15.36,13.6 16.13,14.22 16.83,14.95 17.43,15.79 17.92,16.74 18.26,17.78 18.46,18.9 18.49,20.06 18.35,21.27 18.02,22.49 17.51,23.69 16.88,24.78A1.54,1.54 0 0 1 14.28,23.13L14.88,22.26 15.3,21.45 15.58,20.64 15.74,19.84 15.79,19.07 15.73,18.32 15.57,17.62 15.31,16.97 14.96,16.37 14.54,15.82 14.04,15.34 13.41,14.87ZM15.03,13.8L15.24,14.68 15.35,15.66 15.33,16.67 15.16,17.7 14.83,18.71 14.34,19.69 13.69,20.61 12.89,21.46 11.93,22.21 10.84,22.84 9.63,23.34 8.41,23.66A1.54,1.54 0 0 1 7.74,20.65L8.78,20.46 9.65,20.18 10.42,19.81 11.1,19.36 11.68,18.85 12.17,18.28 12.55,17.67 12.83,17.02 13.01,16.36 13.09,15.67 13.08,14.97 12.97,14.2ZM14.87,14.59L14.4,15.36 13.78,16.13 13.05,16.83 12.21,17.43 11.26,17.92 10.22,18.26 9.1,18.46 7.94,18.49 6.73,18.35 5.51,18.02 4.31,17.51 3.22,16.88A1.54,1.54 0 0 1 4.87,14.28L5.74,14.88 6.55,15.3 7.36,15.58 8.16,15.74 8.93,15.79 9.68,15.73 10.38,15.57 11.03,15.31 11.63,14.96 12.18,14.54 12.66,14.04 13.13,13.41ZM14.2,15.03L13.32,15.24 12.34,15.35 11.33,15.33 10.3,15.16 9.29,14.83 8.31,14.34 7.39,13.69 6.54,12.89 5.79,11.93 5.16,10.84 4.66,9.63 4.34,8.41A1.54,1.54 0 0 1 7.35,7.74L7.54,8.78 7.82,9.65 8.19,10.42 8.64,11.1 9.15,11.68 9.72,12.17 10.33,12.55 10.98,12.83 11.64,13.01 12.33,13.09 13.03,13.08 13.8,12.97ZM13.41,14.87L12.64,14.4 11.87,13.78 11.17,13.05 10.57,12.21 10.08,11.26 9.74,10.22 9.54,9.1 9.51,7.94 9.65,6.73 9.98,5.51 10.49,4.31 11.12,3.22A1.54,1.54 0 0 1 13.72,4.87L13.12,5.74 12.7,6.55 12.42,7.36 12.26,8.16 12.21,8.93 12.27,9.68 12.43,10.38 12.69,11.03 13.04,11.63 13.46,12.18 13.96,12.66 14.59,13.13Z"/>
              <TextBlock Text="ClodHopper" FontSize="22" FontWeight="SemiBold" Foreground="{DynamicResource Logo}" Margin="8,0,0,1" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBlock Margin="36,68,0,0" HorizontalAlignment="Left" FontSize="18" Foreground="{DynamicResource SkyText}" LineHeight="24" LineStackingStrategy="BlockLineHeight">Hop between Claude accounts.<LineBreak/>Your coding sessions follow.</TextBlock>
          </Grid>
        <StackPanel x:Name="HomeBody" Margin="36,0,36,16">

          <!-- Result of the last action -->
          <Border x:Name="InfoBar" CornerRadius="6" BorderThickness="1" Padding="16,8" Margin="0,16,0,0" Visibility="Collapsed">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock x:Name="InfoIcon" Style="{StaticResource Glyph}" Margin="0,0,12,0"/>
              <TextBlock x:Name="InfoText" Grid.Column="1" TextWrapping="Wrap" VerticalAlignment="Center"/>
              <Button x:Name="InfoClose" Grid.Column="2" Style="{StaticResource IconBtn}" Width="28" Height="28" Margin="8,-4,-8,-4" ToolTip="Dismiss" AutomationProperties.Name="Dismiss">
                <TextBlock Style="{StaticResource Glyph}" Text="&#xE711;" FontSize="12"/>
              </Button>
            </Grid>
          </Border>

          <!-- Accounts -->
          <TextBlock Style="{StaticResource SectionTitle}" Text="Accounts" Margin="0,16,0,8"/>
          <ItemsControl x:Name="AccountList" Focusable="False">
            <ItemsControl.ItemTemplate>
              <DataTemplate>
                <Border Style="{StaticResource Card}">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Button Tag="look" Style="{StaticResource AvatarBtn}" VerticalAlignment="Center" ToolTip="Change name, color or icon" AutomationProperties.Name="{Binding LookName}">
                      <Border Style="{StaticResource Avatar}" Tag="{Binding Color}">
                        <Grid>
                          <TextBlock Style="{StaticResource Letter}" Text="{Binding Letter}"/>
                          <Path Style="{StaticResource LookIcon}" Data="{Binding Glyph}"/>
                        </Grid>
                      </Border>
                    </Button>
                    <StackPanel Grid.Column="1" Margin="8,0,12,0" VerticalAlignment="Center">
                      <TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis"/>
                      <Grid>
                        <TextBlock x:Name="Sub" Text="{Binding Sub}" Style="{StaticResource Caption}" Margin="0,1,0,0" Visibility="{Binding SubVis}"/>
                        <Grid x:Name="Skel" Visibility="{Binding SkelVis}"><Border Style="{StaticResource Skeleton}" Width="72" Margin="0,5,0,2"/></Grid>
                      </Grid>
                    </StackPanel>
                    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Visibility="{Binding HereVis}">
                      <TextBlock Style="{StaticResource Glyph}" Text="&#xE73E;" FontSize="14" Foreground="{DynamicResource Good}" Margin="0,0,8,0"/>
                      <TextBlock Text="Signed in" Foreground="{DynamicResource Dim}" VerticalAlignment="Center" Margin="0,0,16,0"/>
                      <Button Style="{StaticResource MoreBtn}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Visibility="{Binding GoVis}">
                      <Button Tag="go" Style="{StaticResource Btn}" Content="{Binding Action}" ToolTip="{Binding GoTip}">
                        <Button.Resources><CornerRadius x:Key="BtnCorner">4,0,0,4</CornerRadius></Button.Resources>
                      </Button>
                      <Button Style="{StaticResource MoreBtn}" Margin="-1,0,0,0">
                        <Button.Resources><CornerRadius x:Key="BtnCorner">0,4,4,0</CornerRadius></Button.Resources>
                      </Button>
                    </StackPanel>
                  </Grid>
                </Border>
              </DataTemplate>
            </ItemsControl.ItemTemplate>
          </ItemsControl>
          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <!-- As wide as the avatars above it -->
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE8FA;" FontSize="20" Width="32" TextAlignment="Center"/>
              <StackPanel Grid.Column="1" Margin="8,0,12,0" VerticalAlignment="Center">
                <TextBlock Text="Add another account"/>
                <TextBlock Style="{StaticResource Caption}" Text="You sign in to it once in Claude. After that, switching takes one click."/>
              </StackPanel>
              <Button x:Name="AddBtn" Grid.Column="2" Style="{StaticResource Btn}" Content="Add account"/>
            </Grid>
          </Border>
          <TextBlock Style="{StaticResource Caption}" Margin="0,8,0,0"
                     Text="Tip: switch accounts here instead of using Sign out in Claude. Signing out ends the saved sign-in."/>

          <!-- Chats -->
          <TextBlock Style="{StaticResource SectionTitle}" Text="Code-tab chats"/>
          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <!-- What the card said before, while that fades out -->
              <StackPanel x:Name="SyncWas" Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center" IsHitTestVisible="False" Visibility="Collapsed">
                <TextBlock x:Name="WasTitle" TextWrapping="Wrap" AutomationProperties.Name=" "/>
                <TextBlock x:Name="WasText" Style="{StaticResource Caption}" Margin="0,1,0,0" AutomationProperties.Name=" "/>
              </StackPanel>
              <TextBlock x:Name="SyncIcon" Style="{StaticResource Glyph}" Text="&#xE895;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center">
                <TextBlock x:Name="SyncTitle" TextWrapping="Wrap" Text="Checking your chats"/>
                <TextBlock x:Name="SyncText" Style="{StaticResource Caption}" Margin="0,1,0,0" Text="Comparing every account. This takes a few seconds."/>
              </StackPanel>
              <Border x:Name="SyncProgress" Height="3" CornerRadius="1.5" Background="{DynamicResource Groove}" ClipToBounds="True" Grid.Column="1" Grid.ColumnSpan="2" VerticalAlignment="Bottom" Margin="20,0,0,-8">
                <Rectangle Width="90" Height="3" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource Accent}" HorizontalAlignment="Left">
                  <Rectangle.RenderTransform><TranslateTransform/></Rectangle.RenderTransform>
                  <Rectangle.Style>
                    <Style TargetType="Rectangle">
                      <Style.Triggers>
                        <Trigger Property="IsVisible" Value="True">
                          <Trigger.EnterActions>
                            <BeginStoryboard x:Name="run">
                              <Storyboard RepeatBehavior="Forever">
                                <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="-90" To="560" Duration="0:0:1.6"/>
                              </Storyboard>
                            </BeginStoryboard>
                          </Trigger.EnterActions>
                          <Trigger.ExitActions><RemoveStoryboard BeginStoryboardName="run"/></Trigger.ExitActions>
                        </Trigger>
                      </Style.Triggers>
                    </Style>
                  </Rectangle.Style>
                </Rectangle>
              </Border>
              <!-- Split button: sync everything, or open a menu with the other way. -->
              <StackPanel x:Name="SyncSplit" Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
                <Button x:Name="SyncAllBtn" Style="{StaticResource AccentBtn}" Content="Sync all">
                  <Button.Resources><CornerRadius x:Key="BtnCorner">4,0,0,4</CornerRadius></Button.Resources>
                </Button>
                <Border Width="1" Background="{DynamicResource AccentSplit}"/>
                <Button x:Name="SyncMoreBtn" Style="{StaticResource AccentBtn}" MinWidth="0" Width="32" Padding="0"
                        ToolTip="More ways to sync" AutomationProperties.Name="More ways to sync">
                  <Button.Resources><CornerRadius x:Key="BtnCorner">0,4,4,0</CornerRadius></Button.Resources>
                  <Path x:Name="SyncArrow" Style="{StaticResource Arrow}" Stroke="{DynamicResource OnAccent}" Data="M0,0 L4,4 L8,0" Margin="0,1,0,0"/>
                </Button>
              </StackPanel>
              <Button x:Name="CheckBtn" Grid.Column="2" Style="{StaticResource Btn}" Content="Check again" Visibility="Collapsed"/>
            </Grid>
          </Border>
          <Border x:Name="DeletedCard" Style="{StaticResource Card}" Visibility="Collapsed">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE74D;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center">
                <TextBlock x:Name="DeletedTitle" TextWrapping="Wrap"/>
                <TextBlock Style="{StaticResource Caption}" Margin="0,1,0,0" TextWrapping="Wrap" Text="Syncing doesn't put them back where they were deleted. Bring each one back, dismiss it, or delete it everywhere."/>
              </StackPanel>
              <Button x:Name="DeletedBtn" Grid.Column="2" Style="{StaticResource Btn}" Content="Review"/>
            </Grid>
          </Border>
          <Button x:Name="OpenCopyPage" Style="{StaticResource RowBtn}">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE8C8;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0">
                <TextBlock Text="Copy chats to another account"/>
                <TextBlock Style="{StaticResource Caption}" Text="One way: only the account you copy to changes"/>
              </StackPanel>
            </Grid>
          </Button>
          <Border x:Name="UndoCard" Style="{StaticResource Card}" Visibility="Collapsed">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE7A7;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center">
                <TextBlock Text="Undo last sync"/>
                <TextBlock Style="{StaticResource Caption}" Text="Puts the chat lists back the way they were. Messages sent since are kept."/>
              </StackPanel>
              <Button x:Name="UndoBtn" Grid.Column="2" Style="{StaticResource Btn}" Content="Undo"/>
            </Grid>
          </Border>

          <!-- Preferences -->
          <TextBlock Style="{StaticResource SectionTitle}" Text="Preferences"/>
          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE8AB;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center">
                <TextBlock Text="Sync chats when switching"/>
                <TextBlock x:Name="ModeText" Style="{StaticResource Caption}" Margin="0,1,0,0"/>
              </StackPanel>
              <Button x:Name="ModeBtn" Grid.Column="2" Style="{StaticResource Btn}" Padding="12,0">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="ModeName"/>
                  <Path x:Name="ModeArrow" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="12,2,0,0"/>
                </StackPanel>
              </Button>
            </Grid>
          </Border>

          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Style="{StaticResource Glyph}" Text="&#xE790;" FontSize="20"/>
              <StackPanel Grid.Column="1" Margin="20,0,12,0" VerticalAlignment="Center">
                <TextBlock Text="Theme"/>
                <TextBlock x:Name="ThemeText" Style="{StaticResource Caption}" Margin="0,1,0,0"/>
              </StackPanel>
              <Button x:Name="ThemeBtn" Grid.Column="2" Style="{StaticResource Btn}" Padding="12,0">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="ThemeName"/>
                  <Path x:Name="ThemeArrow" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="12,2,0,0"/>
                </StackPanel>
              </Button>
            </Grid>
          </Border>
          <Grid Margin="0,8,0,0">
            <TextBlock Style="{StaticResource Caption}" Text="Unofficial, not made by Anthropic"/>
            <TextBlock x:Name="VersionText" Style="{StaticResource Caption}" HorizontalAlignment="Right"/>
          </Grid>
        </StackPanel>
        </StackPanel>
      </ScrollViewer>

      <!-- Footer -->
      <Border Grid.Row="1" BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Padding="36,8">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Ellipse x:Name="ClaudeDot" Width="8" Height="8" VerticalAlignment="Center"/>
          <TextBlock x:Name="ClaudeState" Grid.Column="1" Style="{StaticResource Caption}" FontSize="13" Margin="8,0,0,0" VerticalAlignment="Center"/>
          <Button x:Name="ClaudeBtn" Grid.Column="2" Style="{StaticResource LinkBtn}" Margin="0,0,-8,0"/>
        </Grid>
      </Border>
    </Grid>

    <!-- The other pages: a smaller cover with a picture of what the page does
         (Start-Scene moves it once), a list, and what happens next at the bottom. -->
    <!-- ============ Sync specific chats ============ -->
    <Grid x:Name="SyncPage" Grid.Row="1" Visibility="Collapsed">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <Grid Height="128" Background="{DynamicResource Sky}" ClipToBounds="True">
        <Grid SnapsToDevicePixels="False" UseLayoutRounding="False" IsHitTestVisible="False">
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Path Canvas.Left="100" Canvas.Top="114" Fill="#D9623B" Data="{StaticResource Sunrise}">
              <Path.RenderTransform><TransformGroup><ScaleTransform ScaleX="0.8" ScaleY="0.8"/><TranslateTransform x:Name="SyncSun"/></TransformGroup></Path.RenderTransform>
            </Path>
          </Canvas>
          <Path Fill="{DynamicResource Hill}" Stretch="Fill" Height="48" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,138 C110,124 220,118 330,116 C450,113 560,126 664,98 L664,160 Z"/>
          <Path Fill="{DynamicResource Bg}" Stretch="Fill" Height="26" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,150 C150,138 260,156 390,146 C500,138 590,124 664,132 L664,160 Z"/>
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Control x:Name="SyncA" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="28" Canvas.Top="54"/>
            <Control x:Name="SyncB" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="100" Canvas.Top="28"/>
            <Control x:Name="SyncC" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="172" Canvas.Top="50"/>
          </Canvas>
        </Grid>
        <StackPanel Margin="36,12,232,0">
          <TextBlock Style="{StaticResource PageTitle}" Foreground="{DynamicResource Logo}" Text="Sync specific chats"/>
          <TextBlock Foreground="{DynamicResource SkyText}" TextWrapping="Wrap" Margin="0,4,0,0" Text="Tick a chat, and every account gets it with every message."/>
        </StackPanel>
      </Grid>
      <Grid x:Name="SyncBody" Grid.Row="1" Margin="36,8,36,16">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Grid x:Name="SyncTools" Margin="0,0,0,8">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBox x:Name="SyncFind" Style="{StaticResource Field}" MaxLength="100" AutomationProperties.Name="Search chats">
            <TextBox.Resources><Thickness x:Key="FieldPad">38,0,34,0</Thickness></TextBox.Resources>
          </TextBox>
          <TextBlock Style="{StaticResource Glyph}" Text="&#xE721;" FontSize="14" Foreground="{DynamicResource Dim}" Margin="13,0,0,0" HorizontalAlignment="Left" IsHitTestVisible="False"/>
          <TextBlock x:Name="SyncFindHint" Text="Search chats" Foreground="{DynamicResource Dim}" Margin="40,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Button x:Name="SyncFindClear" Style="{StaticResource IconBtn}" Width="24" Height="24" Margin="0,0,4,0" HorizontalAlignment="Right" ToolTip="Clear" AutomationProperties.Name="Clear the search" Visibility="Collapsed">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE711;" FontSize="11"/>
          </Button>
          <!-- As wide for every name, so the search box stays where it is -->
          <Button x:Name="SyncOnly" Grid.Column="1" Style="{StaticResource Btn}" Padding="12,0" Margin="8,0,0,0" ToolTip="Show the chats of one account">
            <Grid Width="152">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <TextBlock x:Name="SyncOnlyName" Text="All accounts" TextTrimming="CharacterEllipsis"/>
              <Path x:Name="SyncOnlyArrow" Grid.Column="1" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="12,2,0,0"/>
            </Grid>
          </Button>
          <Button x:Name="SyncSort" Grid.Column="2" Style="{StaticResource Btn}" Width="32" MinWidth="0" Padding="0" Margin="8,0,0,0" ToolTip="Sort">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE8CB;" FontSize="14"/>
          </Button>
        </Grid>
        <Grid x:Name="SyncListCard" Grid.Row="1">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
          </Grid.RowDefinitions>
          <Border Style="{StaticResource Card}" Padding="0" Margin="0,0,0,8" MinHeight="0">
            <Grid>
              <CheckBox x:Name="SyncSelectAll" Style="{StaticResource Check}" Padding="16,10" IsThreeState="True" Content="Select all"/>
              <TextBlock x:Name="SyncCount" Style="{StaticResource Caption}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,16,0" IsHitTestVisible="False"/>
            </Grid>
          </Border>
          <!-- Reaches down to the bar, and to the right so the scroll bar is beside the cards -->
          <ItemsControl x:Name="SyncList" Grid.Row="1" Style="{StaticResource LongList}" Margin="0,0,-16,-16"/>
        </Grid>
        <StackPanel x:Name="SyncNone" Grid.Row="1" VerticalAlignment="Center" Margin="24,0,24,40" Visibility="Collapsed">
          <TextBlock FontSize="16" FontWeight="SemiBold" TextAlignment="Center" Margin="0,0,0,4" Text="No chats found"/>
          <TextBlock x:Name="SyncNoneText" Foreground="{DynamicResource Dim}" TextAlignment="Center" TextWrapping="Wrap"/>
          <Button x:Name="SyncShowAll" Style="{StaticResource Btn}" Content="Show all chats" HorizontalAlignment="Center" Margin="0,16,0,0"/>
        </StackPanel>
        <StackPanel x:Name="SyncEmpty" Grid.Row="1" VerticalAlignment="Center" Margin="24,0,24,40" Visibility="Collapsed">
          <Border Width="56" Height="56" CornerRadius="28" Background="{DynamicResource GoodBg}" HorizontalAlignment="Center">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE73E;" FontSize="22" Foreground="{DynamicResource Good}" HorizontalAlignment="Center"/>
          </Border>
          <TextBlock FontSize="16" FontWeight="SemiBold" TextAlignment="Center" Margin="0,16,0,4" Text="Nothing to sync"/>
          <TextBlock Foreground="{DynamicResource Dim}" TextAlignment="Center" TextWrapping="Wrap" Text="Every account already has the same chats."/>
        </StackPanel>
      </Grid>
      <Border x:Name="SyncBar" Grid.Row="2" BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Padding="36,12">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="SyncNote" Foreground="{DynamicResource Dim}" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0"/>
          <Button x:Name="SyncGo" Grid.Column="1" Style="{StaticResource AccentBtn}" Content="Sync"/>
        </Grid>
      </Border>
    </Grid>

    <!-- ============ Copy chats ============ -->
    <Grid x:Name="CopyPage" Grid.Row="1" Visibility="Collapsed">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <Grid Height="128" Background="{DynamicResource Sky}" ClipToBounds="True">
        <Grid SnapsToDevicePixels="False" UseLayoutRounding="False" IsHitTestVisible="False">
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Path Canvas.Left="100" Canvas.Top="112" Fill="#D9623B" Data="{StaticResource Sunrise}">
              <Path.RenderTransform><TransformGroup><ScaleTransform ScaleX="0.62" ScaleY="0.62"/><TranslateTransform x:Name="CopySun"/></TransformGroup></Path.RenderTransform>
            </Path>
          </Canvas>
          <Path Fill="{DynamicResource Hill}" Stretch="Fill" Height="48" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,138 C110,124 220,118 330,116 C450,113 560,126 664,98 L664,160 Z"/>
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Control Style="{StaticResource ScenePart}" Template="{StaticResource PersonCard}" Canvas.Left="4" Canvas.Top="56"><Control.RenderTransform><ScaleTransform ScaleX="0.8" ScaleY="0.8"/></Control.RenderTransform></Control>
            <Control Style="{StaticResource ScenePart}" Template="{StaticResource PersonCard}" Canvas.Left="153" Canvas.Top="50"><Control.RenderTransform><ScaleTransform ScaleX="0.8" ScaleY="0.8"/></Control.RenderTransform></Control>
            <Path Stroke="#E08A63" StrokeThickness="1.5" StrokeDashArray="0.1 3.4" StrokeDashCap="Round" Data="M30,46 C54,16 146,12 172,40"/>
          </Canvas>
          <Path Fill="{DynamicResource Bg}" Stretch="Fill" Height="26" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,150 C150,138 260,156 390,146 C500,138 590,124 664,132 L664,160 Z"/>
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Control x:Name="CopyBubble" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="100" Canvas.Top="22"/>
          </Canvas>
        </Grid>
        <StackPanel Margin="36,12,232,0">
          <TextBlock Style="{StaticResource PageTitle}" Foreground="{DynamicResource Logo}" Text="Copy chats"/>
          <TextBlock Foreground="{DynamicResource SkyText}" TextWrapping="Wrap" Margin="0,4,0,0" Text="From one account to another. Nothing is deleted."/>
        </StackPanel>
      </Grid>
      <Grid x:Name="CopyBody" Grid.Row="1" Margin="36,8,36,16">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Border Style="{StaticResource Card}" Padding="0" Margin="0,0,0,8">
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="1"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <Button x:Name="FromBtn" Style="{StaticResource SideBtn}" Padding="16,0,32,0">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <ContentControl x:Name="FromFace" Focusable="False"/>
                <Path x:Name="FromArrow" Grid.Column="1" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="8,2,0,0"/>
              </Grid>
            </Button>
            <Border Grid.Column="1" Background="{DynamicResource Line}"/>
            <Button x:Name="ToBtn" Grid.Column="2" Style="{StaticResource SideBtn}" Padding="32,0,16,0">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <ContentControl x:Name="ToFace" Focusable="False"/>
                <Path x:Name="ToArrow" Grid.Column="1" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="8,2,0,0"/>
              </Grid>
            </Button>
            <Button x:Name="SwapBtn" Grid.ColumnSpan="3" Style="{StaticResource Btn}" Width="32" MinWidth="0" Padding="0" HorizontalAlignment="Center" VerticalAlignment="Center" ToolTip="Swap the two" AutomationProperties.Name="Swap the two accounts">
              <Button.Resources><CornerRadius x:Key="BtnCorner">16</CornerRadius></Button.Resources>
              <Path Stroke="{DynamicResource Text}" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Data="M0.7,3.2 H13.3 M10.6,0.5 L13.3,3.2 L10.6,5.9 M13.3,8.8 H0.7 M3.4,6.1 L0.7,8.8 L3.4,11.5" RenderTransformOrigin="0.5,0.5" SnapsToDevicePixels="False">
                <Path.RenderTransform><RotateTransform x:Name="SwapTurn"/></Path.RenderTransform>
              </Path>
            </Button>
          </Grid>
        </Border>
        <Grid x:Name="CopyTools" Grid.Row="1" Margin="0,0,0,8">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBox x:Name="CopyFind" Style="{StaticResource Field}" MaxLength="100" AutomationProperties.Name="Search chats">
            <TextBox.Resources><Thickness x:Key="FieldPad">38,0,34,0</Thickness></TextBox.Resources>
          </TextBox>
          <TextBlock Style="{StaticResource Glyph}" Text="&#xE721;" FontSize="14" Foreground="{DynamicResource Dim}" Margin="13,0,0,0" HorizontalAlignment="Left" IsHitTestVisible="False"/>
          <TextBlock x:Name="CopyFindHint" Text="Search chats" Foreground="{DynamicResource Dim}" Margin="40,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Button x:Name="CopyFindClear" Style="{StaticResource IconBtn}" Width="24" Height="24" Margin="0,0,4,0" HorizontalAlignment="Right" ToolTip="Clear" AutomationProperties.Name="Clear the search" Visibility="Collapsed">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE711;" FontSize="11"/>
          </Button>
          <Button x:Name="CopyOnly" Grid.Column="1" Style="{StaticResource Btn}" Padding="12,0" Margin="8,0,0,0" ToolTip="Show some of the chats">
            <Grid Width="152">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <TextBlock x:Name="CopyOnlyName" Text="All chats" TextTrimming="CharacterEllipsis"/>
              <Path x:Name="CopyOnlyArrow" Grid.Column="1" Style="{StaticResource Arrow}" Data="M0,0 L4,4 L8,0" Margin="12,2,0,0"/>
            </Grid>
          </Button>
          <Button x:Name="CopySort" Grid.Column="2" Style="{StaticResource Btn}" Width="32" MinWidth="0" Padding="0" Margin="8,0,0,0" ToolTip="Sort">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE8CB;" FontSize="14"/>
          </Button>
        </Grid>
        <Grid x:Name="CopyListCard" Grid.Row="2">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
          </Grid.RowDefinitions>
          <Border Style="{StaticResource Card}" Padding="0" Margin="0,0,0,8" MinHeight="0">
            <Grid>
              <CheckBox x:Name="CopySelectAll" Style="{StaticResource Check}" Padding="16,10" IsThreeState="True" Content="Select all"/>
              <TextBlock x:Name="CopyCount" Style="{StaticResource Caption}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,16,0" IsHitTestVisible="False"/>
            </Grid>
          </Border>
          <ItemsControl x:Name="CopyList" Grid.Row="1" Style="{StaticResource LongList}" Margin="0,0,-16,-16"/>
        </Grid>
        <StackPanel x:Name="CopyNone" Grid.Row="2" VerticalAlignment="Center" Margin="24,0,24,40" Visibility="Collapsed">
          <TextBlock FontSize="16" FontWeight="SemiBold" TextAlignment="Center" Margin="0,0,0,4" Text="No chats found"/>
          <TextBlock x:Name="CopyNoneText" Foreground="{DynamicResource Dim}" TextAlignment="Center" TextWrapping="Wrap"/>
          <Button x:Name="CopyShowAll" Style="{StaticResource Btn}" Content="Show all chats" HorizontalAlignment="Center" Margin="0,16,0,0"/>
        </StackPanel>
        <StackPanel x:Name="CopyEmpty" Grid.Row="2" VerticalAlignment="Center" Margin="24,0,24,40" Visibility="Collapsed">
          <Border Width="56" Height="56" CornerRadius="28" Background="{DynamicResource GoodBg}" HorizontalAlignment="Center">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE73E;" FontSize="22" Foreground="{DynamicResource Good}" HorizontalAlignment="Center"/>
          </Border>
          <TextBlock x:Name="CopyEmptyTitle" FontSize="16" FontWeight="SemiBold" TextAlignment="Center" TextWrapping="Wrap" Margin="0,16,0,4"/>
          <TextBlock x:Name="CopyEmptyText" Foreground="{DynamicResource Dim}" TextAlignment="Center" TextWrapping="Wrap"/>
        </StackPanel>
      </Grid>
      <Border x:Name="CopyBar" Grid.Row="2" BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Padding="36,12">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="CopyNote" Foreground="{DynamicResource Dim}" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0"/>
          <Button x:Name="CopyGo" Grid.Column="1" Style="{StaticResource AccentBtn}" Content="Copy"/>
        </Grid>
      </Border>
    </Grid>

    <!-- ============ Chats deleted in some accounts ============ -->
    <Grid x:Name="DeletedPage" Grid.Row="1" Visibility="Collapsed">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>
      <Grid Height="128" Background="{DynamicResource Sky}" ClipToBounds="True">
        <Grid SnapsToDevicePixels="False" UseLayoutRounding="False" IsHitTestVisible="False">
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Path Canvas.Left="100" Canvas.Top="114" Fill="#D9623B" Data="{StaticResource Sunrise}">
              <Path.RenderTransform><TransformGroup><ScaleTransform ScaleX="0.8" ScaleY="0.8"/><TranslateTransform x:Name="DeletedSun"/></TransformGroup></Path.RenderTransform>
            </Path>
          </Canvas>
          <Path Fill="{DynamicResource Hill}" Stretch="Fill" Height="48" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,138 C110,124 220,118 330,116 C450,113 560,126 664,98 L664,160 Z"/>
          <Path Fill="{DynamicResource Bg}" Stretch="Fill" Height="26" VerticalAlignment="Bottom" Margin="0,0,0,-1" Data="M0,160 L0,150 C150,138 260,156 390,146 C500,138 590,124 664,132 L664,160 Z"/>
          <Canvas Width="200" HorizontalAlignment="Right" Margin="0,0,28,0">
            <Control x:Name="DeletedA" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="28" Canvas.Top="54"/>
            <Control x:Name="DeletedB" Style="{StaticResource ScenePart}" Template="{StaticResource NoBubble}" Canvas.Left="100" Canvas.Top="28"/>
            <Control x:Name="DeletedC" Style="{StaticResource ScenePart}" Template="{StaticResource Bubble}" Canvas.Left="172" Canvas.Top="50"/>
          </Canvas>
        </Grid>
        <StackPanel Margin="36,12,232,0">
          <TextBlock Style="{StaticResource PageTitle}" Foreground="{DynamicResource Logo}" Text="Deleted in some accounts" TextWrapping="NoWrap"/>
          <TextBlock Foreground="{DynamicResource SkyText}" TextWrapping="Wrap" Margin="0,4,0,0" Text="Bring a chat back, keep it only where it is, or delete it everywhere."/>
        </StackPanel>
      </Grid>
      <Grid x:Name="DeletedBody" Grid.Row="1" Margin="36,8,36,24">
        <!-- To decide first, then the dismissed ones, each on a card drawn by its rows. It reaches down to
             the window's edge, and to the right so the scroll bar is beside the cards. -->
        <ItemsControl x:Name="DeletedList" Style="{StaticResource LongList}" Margin="0,0,-16,-24">
          <ItemsControl.ItemTemplate>
            <DataTemplate>
              <StackPanel x:Name="All" Margin="0,0,16,0">
                <StackPanel x:Name="Head" Margin="0,20,0,12" Visibility="Collapsed">
                  <TextBlock Style="{StaticResource SectionTitle}" Margin="0" Text="Dismissed"/>
                  <TextBlock Style="{StaticResource Caption}" Margin="0,2,0,0" Text="Syncing doesn't add these to other accounts. You can still copy one with Copy chats."/>
                </StackPanel>
                <Border x:Name="Part" Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Line}" BorderThickness="1,1,1,0" Padding="16,12">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Title}"/>
                      <TextBlock Text="{Binding Detail}" Style="{StaticResource Caption}" Margin="0,1,0,0" ToolTip="{Binding Detail}"/>
                    </StackPanel>
                    <ItemsControl x:Name="Who" Grid.Column="1" Style="{StaticResource Presence}" ItemsSource="{Binding Who}" Margin="8,0,0,0"/>
                    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Margin="16,0,0,0">
                      <Button x:Name="Dismiss" Tag="dismiss" Style="{StaticResource Btn}" Content="Dismiss" MinWidth="0" Padding="12,0" Margin="0,0,8,0" ToolTip="Keep it only where it is now"/>
                      <Button x:Name="Restore" Tag="restore" Style="{StaticResource Btn}" Content="Bring back" MinWidth="0" Padding="12,0" ToolTip="Put it in every account">
                        <Button.Resources><CornerRadius x:Key="BtnCorner">4,0,0,4</CornerRadius></Button.Resources>
                      </Button>
                      <Button x:Name="Delete" Tag="delete" Style="{StaticResource MoreBtn}" Content="&#xE74D;" FontSize="13" Margin="-1,0,0,0" ToolTip="Delete everywhere" AutomationProperties.Name="Delete everywhere">
                        <Button.Resources><CornerRadius x:Key="BtnCorner">0,4,4,0</CornerRadius></Button.Resources>
                      </Button>
                    </StackPanel>
                  </Grid>
                </Border>
              </StackPanel>
              <DataTemplate.Triggers>
                <DataTrigger Binding="{Binding First}" Value="True"><Setter TargetName="Part" Property="CornerRadius" Value="6,6,0,0"/></DataTrigger>
                <DataTrigger Binding="{Binding End}" Value="True">
                  <Setter TargetName="Part" Property="BorderThickness" Value="1"/>
                  <Setter TargetName="Part" Property="CornerRadius" Value="0,0,6,6"/>
                </DataTrigger>
                <MultiDataTrigger>
                  <MultiDataTrigger.Conditions><Condition Binding="{Binding First}" Value="True"/><Condition Binding="{Binding End}" Value="True"/></MultiDataTrigger.Conditions>
                  <Setter TargetName="Part" Property="CornerRadius" Value="6"/>
                </MultiDataTrigger>
                <DataTrigger Binding="{Binding Last}" Value="True"><Setter TargetName="All" Property="Margin" Value="0,0,16,24"/></DataTrigger>
                <DataTrigger Binding="{Binding Start}" Value="True"><Setter TargetName="Head" Property="Visibility" Value="Visible"/></DataTrigger>
                <DataTrigger Binding="{Binding Dismissed}" Value="True"><Setter TargetName="Dismiss" Property="Visibility" Value="Collapsed"/></DataTrigger>
                <!-- Pointing at a button shows where the chat would be then -->
                <Trigger SourceName="Restore" Property="IsMouseOver" Value="True"><Setter TargetName="Who" Property="Tag" Value="all"/></Trigger>
                <Trigger SourceName="Restore" Property="IsKeyboardFocused" Value="True"><Setter TargetName="Who" Property="Tag" Value="all"/></Trigger>
                <Trigger SourceName="Delete" Property="IsKeyboardFocused" Value="True"><Setter TargetName="Who" Property="Tag" Value="none"/></Trigger>
                <Trigger SourceName="Delete" Property="IsMouseOver" Value="True">
                  <Setter TargetName="Who" Property="Tag" Value="none"/>
                  <Setter TargetName="Delete" Property="Foreground" Value="{DynamicResource Danger}"/>
                </Trigger>
              </DataTemplate.Triggers>
            </DataTemplate>
          </ItemsControl.ItemTemplate>
        </ItemsControl>
        <StackPanel x:Name="DeletedEmpty" VerticalAlignment="Center" Margin="24,0,24,40" Visibility="Collapsed">
          <Border Width="56" Height="56" CornerRadius="28" Background="{DynamicResource GoodBg}" HorizontalAlignment="Center">
            <TextBlock Style="{StaticResource Glyph}" Text="&#xE73E;" FontSize="22" Foreground="{DynamicResource Good}" HorizontalAlignment="Center"/>
          </Border>
          <TextBlock FontSize="16" FontWeight="SemiBold" TextAlignment="Center" Margin="0,16,0,4" Text="All decided"/>
          <TextBlock Foreground="{DynamicResource Dim}" TextAlignment="Center" TextWrapping="Wrap" Text="No chat is deleted in one account and kept in another."/>
        </StackPanel>
      </Grid>
    </Grid>

    <!-- ============ Working ============ -->
    <Grid x:Name="Busy" Grid.RowSpan="2" Background="#66000000" Visibility="Collapsed">
      <Border x:Name="BusyCard" Width="400" Background="{DynamicResource CardBg}" CornerRadius="8" Padding="24" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Border.Effect><DropShadowEffect BlurRadius="32" ShadowDepth="8" Opacity="0.2"/></Border.Effect>
        <StackPanel RenderOptions.ClearTypeHint="Enabled">
          <TextBlock x:Name="BusyTitle" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock x:Name="BusyText" Foreground="{DynamicResource Dim}" Margin="0,8,0,20" TextWrapping="Wrap"/>
          <Border Height="3" CornerRadius="1.5" Background="{DynamicResource Groove}" ClipToBounds="True">
            <Rectangle Width="100" Height="3" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource Accent}" HorizontalAlignment="Left">
              <Rectangle.RenderTransform><TranslateTransform/></Rectangle.RenderTransform>
              <Rectangle.Style>
                <Style TargetType="Rectangle">
                  <Style.Triggers>
                    <Trigger Property="IsVisible" Value="True">
                      <Trigger.EnterActions>
                        <BeginStoryboard x:Name="run">
                          <Storyboard RepeatBehavior="Forever">
                            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="-100" To="352" Duration="0:0:1.5"/>
                          </Storyboard>
                        </BeginStoryboard>
                      </Trigger.EnterActions>
                      <Trigger.ExitActions><RemoveStoryboard BeginStoryboardName="run"/></Trigger.ExitActions>
                    </Trigger>
                  </Style.Triggers>
                </Style>
              </Rectangle.Style>
            </Rectangle>
          </Border>
        </StackPanel>
      </Border>
    </Grid>

    <!-- ============ Dialog ============ -->
    <Grid x:Name="DialogLayer" Grid.RowSpan="2" Background="#66000000" Visibility="Collapsed"
          KeyboardNavigation.TabNavigation="Cycle" KeyboardNavigation.ControlTabNavigation="Cycle" KeyboardNavigation.DirectionalNavigation="Cycle">
      <Border x:Name="DialogCard" Width="440" Background="{DynamicResource CardBg}" CornerRadius="8" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Border.Effect><DropShadowEffect BlurRadius="32" ShadowDepth="8" Opacity="0.2"/></Border.Effect>
        <StackPanel RenderOptions.ClearTypeHint="Enabled">
          <StackPanel Margin="24">
            <TextBlock x:Name="DlgTitle" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
            <TextBlock x:Name="DlgText" Margin="0,12,0,0" TextWrapping="Wrap" LineHeight="20"/>
            <CheckBox x:Name="DlgSwitch" Style="{StaticResource Switch}" Margin="0,16,0,0" Visibility="Collapsed" AutomationProperties.Name="Sync chats first">
              <StackPanel>
                <TextBlock Text="Sync chats first"/>
                <TextBlock x:Name="DlgSwitchText" Style="{StaticResource Caption}" Margin="0,1,0,0"/>
              </StackPanel>
            </CheckBox>
            <TextBlock x:Name="DlgNote" Style="{StaticResource Caption}" FontSize="13" Margin="0,16,0,0" Visibility="Collapsed"/>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="DlgAvatar" Style="{StaticResource Avatar}" Width="48" Height="48" CornerRadius="24" Margin="0,16,16,0" Visibility="Collapsed">
                <Grid>
                  <TextBlock x:Name="DlgLetter" Style="{StaticResource Letter}" FontSize="22"/>
                  <Path x:Name="DlgGlyph" Style="{StaticResource LookIcon}"><Path.LayoutTransform><ScaleTransform ScaleX="1.3" ScaleY="1.3"/></Path.LayoutTransform></Path>
                </Grid>
              </Border>
              <TextBox x:Name="DlgInput" Grid.Column="1" Style="{StaticResource Field}" Margin="0,16,0,0" VerticalAlignment="Center" AutomationProperties.Name="Name" Visibility="Collapsed"/>
            </Grid>
            <StackPanel x:Name="DlgLook" Visibility="Collapsed">
              <TextBlock Style="{StaticResource Caption}" Text="Color" Margin="0,20,0,4"/>
              <WrapPanel x:Name="DlgColors" Width="400" HorizontalAlignment="Left" Margin="-4,0,-4,0"/>
              <TextBlock Style="{StaticResource Caption}" Text="Letter or icon" Margin="0,12,0,4"/>
              <WrapPanel x:Name="DlgIcons" Width="400" HorizontalAlignment="Left" Margin="-4,0,-4,-4"/>
            </StackPanel>
          </StackPanel>
          <Border Background="{DynamicResource Bg}" BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" CornerRadius="0,0,8,8" Padding="24">
            <UniformGrid x:Name="DlgButtons" Rows="1">
              <Button x:Name="DlgPrimary" Style="{StaticResource AccentBtn}" Margin="0,0,4,0"/>
              <Button x:Name="DlgSecondary" Style="{StaticResource Btn}" Margin="4,0,0,0"/>
            </UniformGrid>
          </Border>
        </StackPanel>
      </Border>
    </Grid>
  </Grid>
</Window>
'@

$script:Win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$iconPath = Join-Path $PSScriptRoot 'ClaudeAccounts.ico'
if (Test-Path -LiteralPath $iconPath) {
    try { $script:Win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$iconPath) } catch { }
}
$ui = @{}
foreach ($n in 'RootGrid','BarRow','TopBar','VersionText','MenuBtn','MenuLines','BackArrow','BackMove','MenuDot','BarMin','BarMax','MaxIcon','RestoreIcon','BarClose','HomePage','HomeScroll','Cover','SunTurn','SunMove','LeftMove','RightMove','BubbleA','ModeArrow','SyncArrow','ModeText','ModeBtn','ModeName','ThemeArrow','ThemeText','ThemeBtn','ThemeName','BusyCard','DialogCard','DlgSwitch','DlgSwitchText','DlgNote','InfoBar','InfoIcon','InfoText','InfoClose','AccountList','AddBtn',
               'SyncIcon','SyncTitle','SyncText','SyncWas','WasTitle','WasText','SyncProgress','SyncAllBtn','CheckBtn','SyncSplit', 'SyncMoreBtn','OpenCopyPage','UndoCard','UndoBtn',
               'DeletedCard','DeletedTitle','DeletedBtn','DeletedPage','DeletedBody','DeletedList','DeletedEmpty','DeletedSun','DeletedA','DeletedB','DeletedC','HomeBody',
               'ClaudeDot','ClaudeState','ClaudeBtn',
               'SyncPage','SyncBody','SyncList','SyncListCard','SyncEmpty','SyncSelectAll','SyncCount','SyncNote','SyncBar','SyncGo','SyncTools','SyncFind','SyncFindHint','SyncFindClear','SyncOnly','SyncOnlyName','SyncOnlyArrow','SyncSort','SyncNone','SyncNoneText','SyncShowAll','SyncSun','SyncA','SyncB','SyncC',
               'CopyPage','CopyBody','FromBtn','ToBtn','FromFace','ToFace','FromArrow','ToArrow','SwapBtn','SwapTurn','CopyNote','CopyTools','CopyFind','CopyFindHint','CopyFindClear','CopyOnly','CopyOnlyName','CopyOnlyArrow','CopySort','CopyNone','CopyNoneText','CopyShowAll','CopyList','CopyListCard','CopyEmpty','CopyEmptyTitle','CopyEmptyText','CopySelectAll','CopyCount','CopyBar','CopyGo','CopySun','CopyBubble',
               'Busy','BusyTitle','BusyText','DialogLayer','DlgTitle','DlgText','DlgInput','DlgAvatar','DlgLetter','DlgGlyph','DlgLook','DlgColors','DlgIcons','DlgButtons','DlgPrimary','DlgSecondary') {
    $ui[$n] = $script:Win.FindName($n)
}
$script:Win.Height = [Math]::Min($script:Win.Height, [Math]::Max($script:Win.MinHeight, [System.Windows.SystemParameters]::WorkArea.Height - 24))   # fits small screens
# The app's own font, from the fonts folder. Letters it doesn't have come from Segoe UI.
$script:UiFont = (New-Object System.Windows.Media.FontFamily ([Uri]"$PSScriptRoot\fonts\"), './#Hanken Grotesk, Segoe UI Variable Text, Segoe UI').PSObject.BaseObject
# Colours by name: light, dark.
$Palette = [ordered]@{
    Bg      = '#F3F3F3', '#202020';   CardBg  = '#FFFFFF', '#2B2B2B';   Soft        = '#F7F7F7', '#323232'
    Text    = '#1B1B1B', '#F3F3F3';   Dim     = '#5F5F5F', '#B8B8B8';   Tint        = '#000000', '#FFFFFF'
    Line    = '#E5E5E5', '#3A3A3A';   Groove  = '#E0E0E0', '#454545';   Edge        = '#8A8A8A', '#9A9A9A'
    BtnBg   = '#FDFDFD', '#373737';   BtnLine = '#D6D6D6', '#4A4A4A';   BtnLit      = '#F3F3F3', '#444444'
    FieldBg = '#FFFFFF', '#1F1F1F';   FieldHover = '#F9F9F9', '#262626'
    Accent  = '#005FB8', '#60CDFF';   OnAccent = '#FFFFFF', '#000000';  AccentTint  = '#FFFFFF', '#000000'
    AccentLit = '#004C94', '#48A9D6'; AccentSplit = '#004F9A', '#3D91B8'; AccentOff = '#C5C5C5', '#707070'
    Good    = '#0F7B0F', '#6CCB5F';   GoodBg  = '#DFF6DD', '#1F3A22';   GoodLine    = '#C6E7C2', '#2F5533'
    Warn    = '#9D5D00', '#FCC860';   WarnBg  = '#FFF4CE', '#40331A';   WarnLine    = '#F2E2A8', '#5E4B22'
    Danger  = '#C42B1C', '#FF8F85';   DangerFill = '#C42B1C', '#C42B1C'; Amber      = '#C27C0E', '#E8A33D'
    Sky     = '#FFEDE2', '#33241D';   Hill    = '#FFD5BF', '#4D3428';   SkyText     = '#5C463C', '#D9C0B3'
    Paper   = '#FFFFFF', '#F6E6DC';   Ink     = '#FFD5BF', '#E9B79C';   Logo        = '#23110B', '#FFEFE6'
    BarLit  = '#14000000', '#1FFFFFFF'
    # Avatars
    OrangeBg = '#FFE1D2', '#573222';  OrangeInk = '#A8401C', '#FFB797'; BlueBg   = '#DAE8FB', '#223B5A'; BlueInk   = '#1F5A9E', '#A3CBF7'
    GreenBg  = '#D9EFDD', '#24442E';  GreenInk  = '#22683A', '#98D9A9'; PurpleBg = '#E8E1FA', '#3D3260'; PurpleInk = '#6244AE', '#CBBCFA'
    PinkBg   = '#FBDFE9', '#562C3F';  PinkInk   = '#A1305C', '#F6AECA'; GrayBg   = '#E6E6E6', '#464646'; GrayInk   = '#4F4F4F', '#DCDCDC'
    RedBg = '#FBCDC9', '#642422'; RedInk = '#9E2320', '#FFB0AA'; AmberBg = '#FFE9BF', '#503A17'; AmberInk = '#875300', '#F7CB7C'
    YellowBg = '#F8F0B4', '#474012'; YellowInk = '#6B5900', '#EADB78'; LimeBg = '#E6F2C4', '#37431A'; LimeInk = '#4B6410', '#C5DD87'
    TealBg = '#CDEEE8', '#1B4641'; TealInk = '#0F6459', '#86DACD'; CyanBg = '#D0EEF8', '#1B4253'; CyanInk = '#0E6080', '#8FD7F2'
    IndigoBg = '#CDD3FB', '#2B3378'; IndigoInk = '#37419F', '#B4BEFF'; MagentaBg = '#F3CFF5', '#54285A'; MagentaInk = '#842A8D', '#EAB1EF'
    BrownBg = '#E6D2BF', '#463629'; BrownInk = '#664326', '#DEC0A4'; SlateBg = '#C8D4DF', '#30414F'; SlateInk = '#3A4E61', '#BBCBDA'
}
# Gives part of an element (Background, Fill...) a colour from $Palette. It
# follows the theme from then on.
function Set-Paint($El, [string]$Part, [string]$Name) {
    $type = $El.GetType()
    $El.SetResourceReference([System.ComponentModel.DependencyPropertyDescriptor]::FromName($Part, $type, $type).DependencyProperty, $Name)
}

# Row template for the chat lists: a whole row is one check box. Ticking a chat to sync fills in
# the accounts that don't have it yet. Chats from the same folder are on a card. It's drawn by its
# rows, each with its own part of the outline, so a long list only has to draw the rows that can be seen.
$ChatRowXaml = @'
<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <DataTemplate.Resources>
    <DataTemplate x:Key="FolderHead">
      <Border Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="6,6,0,0">
        <CheckBox Tag="folder" IsThreeState="True" IsChecked="{Binding Folder.All, Mode=OneWay}" AutomationProperties.Name="{Binding Folder.Name}" ToolTip="{Binding Folder.Full}" Padding="16,10">
          <DockPanel>
            <TextBlock Style="{DynamicResource Glyph}" Text="&#xE8B7;" FontSize="14" Foreground="{DynamicResource Dim}" Margin="0,0,8,0"/>
            <TextBlock Text="{Binding Folder.Path}" FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource Text}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
        </CheckBox>
      </Border>
    </DataTemplate>
  </DataTemplate.Resources>
  <StackPanel Margin="0,0,16,0">
    <ContentControl x:Name="Head" Focusable="False"/>
    <Border x:Name="Part" Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Line}" BorderThickness="1,0">
      <CheckBox x:Name="Box" AutomationProperties.Name="{Binding Title}" AutomationProperties.HelpText="{Binding Tip}" IsChecked="{Binding Ticked, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Padding="16,8">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <StackPanel>
            <TextBlock Text="{Binding Title}" FontSize="14" Foreground="{DynamicResource Text}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Title}"/>
            <TextBlock Text="{Binding Detail}" FontSize="12" Foreground="{DynamicResource Dim}" Margin="0,1,0,0" TextTrimming="CharacterEllipsis" ToolTip="{Binding Tip}"/>
          </StackPanel>
          <TextBlock Grid.Column="1" Text="{Binding When}" FontSize="12" Foreground="{DynamicResource Dim}" Margin="12,0,0,0" VerticalAlignment="Center"/>
          <ItemsControl x:Name="Who" Grid.Column="2" Style="{DynamicResource Presence}" ItemsSource="{Binding Who}"/>
        </Grid>
      </CheckBox>
    </Border>
  </StackPanel>
  <DataTemplate.Triggers>
    <DataTrigger Binding="{Binding Start}" Value="True">
      <Setter TargetName="Head" Property="Content" Value="{Binding}"/>
      <Setter TargetName="Head" Property="ContentTemplate" Value="{StaticResource FolderHead}"/>
      <Setter TargetName="Box" Property="Margin" Value="0,4,0,0"/>
    </DataTrigger>
    <DataTrigger Binding="{Binding End}" Value="True">
      <Setter TargetName="Part" Property="BorderThickness" Value="1,0,1,1"/>
      <Setter TargetName="Part" Property="CornerRadius" Value="0,0,6,6"/>
      <Setter TargetName="Part" Property="Padding" Value="0,0,0,4"/>
      <Setter TargetName="Part" Property="Margin" Value="0,0,0,8"/>
    </DataTrigger>
    <DataTrigger Binding="{Binding Last}" Value="True"><Setter TargetName="Part" Property="Margin" Value="0,0,0,16"/></DataTrigger>
    <Trigger SourceName="Box" Property="IsChecked" Value="True"><Setter TargetName="Who" Property="Tag" Value="all"/></Trigger>
  </DataTemplate.Triggers>
</DataTemplate>
'@
$ChatRow = 'ClaudeAccounts.ChatRow' -as [type]      # hears of ticks set by "Select all"
# The rows of a list, as the window needs them: a plain list of plain rows.
function ConvertTo-ChatRows($Rows) {
    $all = @($Rows)
    if ($all.Count) { $all[0].First = $true }
    if (-not $ChatRow) { return ,$all }
    $out = [Array]::CreateInstance($ChatRow, $all.Count)
    for ($i = 0; $i -lt $all.Count; $i++) {
        $o = $ChatRow::new(); $from = $all[$i]
        $o.Key = $from.Key; $o.Ticked = $from.Ticked; $o.Title = $from.Title; $o.Detail = $from.Detail; $o.Tip = $from.Tip
        $o.When = $from.When; $o.Who = $from.Who; $o.Row = $from.Row; $o.First = $from.First; $o.Start = $from.Start; $o.End = $from.End; $o.Last = $from.Last; $o.Dismissed = $from.Dismissed
        $out[$i] = $o
    }
    return ,$out
}
# Shows ticks that were set here and not by a click.
function Update-Ticks($List) { if (-not $ChatRow) { $List.Items.Refresh() } }
$checkStyle = $script:Win.FindResource('Check')
foreach ($list in $ui.SyncList, $ui.CopyList) {
    $list.ItemTemplate = [Windows.Markup.XamlReader]::Parse($ChatRowXaml)
    $list.Resources.Add([System.Windows.Controls.CheckBox], $checkStyle)
}

$script:State = $null
$script:Names = Read-AccountNames
$script:Looks = Read-AccountLooks
$script:Job = $null
$script:LastSignedIn = '?'
$script:AddingFrom = $null      # after Add account, until someone signs in: the account from before
$script:LastRunning = $null
$script:ConfigChanged = $null
# The two pages with chats to tick. Shown: those of the Rows that the search and the filter leave.
# Folders: the cards they are in. Only: the filter, which is an account on the sync page and one of
# $CopyKinds on the copy page; '' for all.
$script:Lists = @{}
foreach ($page in 'Sync', 'Copy') { $script:Lists[$page] = @{ Rows = @(); Shown = @(); Folders = @(); Only = '' } }
$script:ChatSort = 'new'        # one of $ChatSorts; stays until the window closes
$script:CopyFrom = $null
$script:CopyTo = $null
$script:TestAnswer = $null      # tests only: answers dialogs instead of showing them
$script:Settings = Read-AppSettings
$script:BusyOn = $false         # the "working" overlay is up
$script:Closed = $false
$script:LastCheck = Get-Date
$script:OpeningUntil = $null    # Claude was just started: say so until it shows up

# ---------------------------------------------------------------------------
# Light and dark
# ---------------------------------------------------------------------------
$script:Dark = $null
$script:BarColor = $null
function Test-WindowsDark {
    try { return ([Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'AppsUseLightTheme', 1) -eq 0) } catch { return $false }
}
# Colours the whole window as the theme setting says (cheap when nothing changed).
function Update-Theme {
    $dark = $(if ($script:Settings.Theme -eq 'system') { Test-WindowsDark } else { $script:Settings.Theme -eq 'dark' })
    if ($dark -eq $script:Dark) { return }
    $script:Dark = $dark
    $script:Colors = New-Object System.Windows.ResourceDictionary
    $script:Colors['Ui'] = $script:UiFont
    foreach ($k in $Palette.Keys) {
        $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Palette[$k][[int]$dark]))
        $b.Freeze(); $script:Colors[$k] = $b.PSObject.BaseObject   # WPF refuses PowerShell's wrapper
    }
    $all = $script:Win.Resources.MergedDictionaries
    if ($all.Count) { $all[0] = $script:Colors } else { $all.Add($script:Colors) }
    Update-Frame
}
# Gives the top bar the colour of what is under it: the cover, or the page.
function Update-TitleBar {
    $top = $(if ($ui.HomePage.Visibility -eq 'Visible' -and $ui.HomeScroll.VerticalOffset -ge 146) { 'Bg' } else { 'Sky' })
    if ($top -eq $script:BarColor) { return }
    $script:BarColor = $top
    Set-Paint $ui.TopBar 'Background' $top
}
# The window's thin border and its right-click menu: light or dark.
function Update-Frame {
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle
    $dark = [int]$script:Dark
    if ($h -ne [IntPtr]::Zero) { try { [void][ClaudeAccounts.Dpi]::DwmSetWindowAttribute($h, 20, [ref]$dark, 4) } catch { } }
}
Update-Theme
# The top bar is part of the page: Windows' own one is switched off, but dragging,
# double-clicking, snapping and the right-click menu work the same.
$script:Notice = 'ClaudeAccounts.Notice' -as [type]
$script:MaxButton = 'ClaudeAccounts.MaxButton' -as [type]   # missing where Windows forbids compiling; all else still works
# From the handle: opened behind the first picture, the window has that before it has its content.
function Get-Scale([IntPtr]$Handle) { return [System.Windows.Interop.HwndSource]::FromHwnd($Handle).CompositionTarget.TransformToDevice.M11 }
$script:Win.Add_SourceInitialized({
    Update-Frame
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle
    $m = $script:MaxButton
    if ($m) {
        $m::Width = 46; $m::Scale = Get-Scale $h
        $m::Attach($h, [Action[int]]{ param($state) $ui.BarMax.Tag = [string]$state })
    }
    if ($script:Notice) {
        $script:Notice::Attach($h, $script:ShowSignal, [Action[int]]{ param($what) try { if ($what -eq 2) { Show-Again } else { Update-Theme } } catch { } })
    }
    $chrome = New-Object System.Windows.Shell.WindowChrome
    $chrome.ResizeBorderThickness = 6; $chrome.CornerRadius = 0; $chrome.UseAeroCaptionButtons = $false
    $chrome.GlassFrameThickness = '0,0,0,1'      # keeps the shadow and round corners
    [System.Windows.Shell.WindowChrome]::SetWindowChrome($script:Win, $chrome)
    $script:Chrome = $chrome
    Update-Bar
})
# Windows 11 draws its thin border over the window's edges. The bar and the two buttons in its
# corners are that much bigger, so what can be seen of each button is the same, with its icon in the middle.
function Update-Bar {
    if (-not $script:Chrome) { return }
    $px = 0; $h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).Handle
    if ($script:Win.WindowState -ne 'Maximized') {
        $px = $(if ('ClaudeAccounts.Dpi' -as [type]) { [ClaudeAccounts.Dpi]::Edge($h) } elseif ([Environment]::OSVersion.Version.Build -ge 22000) { 1 } else { 0 })
    }
    $edge = $px / (Get-Scale $h)
    $ui.BarRow.Height = 32 + $edge
    foreach ($b in $ui.MenuBtn, $ui.BarClose) { $b.Width = 46 + $edge }
    foreach ($b in $ui.BarMin, $ui.BarMax) { $b.Padding = New-Object System.Windows.Thickness 0, $edge, 0, 0 }
    $ui.MenuBtn.Padding = New-Object System.Windows.Thickness $edge, $edge, 0, 0
    $ui.BarClose.Padding = New-Object System.Windows.Thickness 0, $edge, $edge, 0
    $script:Chrome.CaptionHeight = 26 + $edge
    if ($script:MaxButton) { $script:MaxButton::FromRight = 46 + $edge; $script:MaxButton::Height = 32 + $edge }
}
function Update-Maximized {
    $big = $script:Win.WindowState -eq 'Maximized'
    $edge = $(if (-not $big) { 0 } elseif ($script:MaxButton) { $script:MaxButton::Overhang() } else { 8 })
    $ui.RootGrid.Margin = $edge
    if ($script:MaxButton) { $script:MaxButton::Inset = $edge }
    $ui.MaxIcon.Visibility = $(if ($big) { 'Collapsed' } else { 'Visible' })
    $ui.RestoreIcon.Visibility = $(if ($big) { 'Visible' } else { 'Collapsed' })
    [System.Windows.Automation.AutomationProperties]::SetName($ui.BarMax, $(if ($big) { 'Restore' } else { 'Maximize' }))
    Update-Bar
}
$script:Win.Add_StateChanged({ Update-Maximized })
$script:Win.Add_DpiChanged({ param($s, $e) if ($script:MaxButton) { $script:MaxButton::Scale = $e.NewDpi.DpiScaleX }; Update-Maximized })
$ui.BarMin.Add_Click({ $script:Win.WindowState = 'Minimized' })
$ui.BarMax.Add_Click({ $script:Win.WindowState = $(if ($script:Win.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) })
$ui.BarClose.Add_Click({ $script:Win.Close() })
Update-TitleBar
$ui.HomeScroll.Add_ScrollChanged({ Update-TitleBar })

# ---------------------------------------------------------------------------
# Motion: short fades and slides. Off when Windows' animation effects are off,
# and for the test renders.
# ---------------------------------------------------------------------------
$script:Motion = [bool]([System.Windows.SystemParameters]::ClientAreaAnimation) -and -not $RenderTo

function New-Anim([double]$To, [int]$Ms, $From = $null) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $From) { $a.From = [double]$From }
    $a.To = $To
    $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($Ms))
    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = 'EaseOut'
    $a.EasingFunction = $ease
    return $a
}
$OpacityProp = [System.Windows.UIElement]::OpacityProperty
$VisibilityProp = [System.Windows.UIElement]::VisibilityProperty

# Shows $El, fading it in; $Card (optional) grows into place.
function Show-Layer($El, $Card) {
    $fresh = ($El.Visibility -ne 'Visible')
    $El.BeginAnimation($VisibilityProp, $null)
    $El.Visibility = 'Visible'
    $El.IsHitTestVisible = $true
    Update-TitleBar
    if (-not $script:Motion) { return }
    if ($fresh) { $El.BeginAnimation($OpacityProp, (New-Anim 1 150 0)) } else { $El.BeginAnimation($OpacityProp, (New-Anim 1 120)) }
    if ($Card -and $fresh) {
        $scale = New-Object System.Windows.Media.ScaleTransform
        $Card.RenderTransformOrigin = '0.5,0.5'
        $Card.RenderTransform = $scale
        foreach ($p in [System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty) {
            $scale.BeginAnimation($p, (New-Anim 1 200 1.05))
        }
    }
}

# Hides $El, fading it out. It counts as hidden (and can't be clicked) at once.
function Hide-Layer($El) {
    if ($El.Visibility -ne 'Visible') { return }
    $El.IsHitTestVisible = $false
    $El.Visibility = 'Collapsed'
    Update-TitleBar
    if (-not $script:Motion) { return }
    # Keep it on screen just long enough to fade.
    $keep = New-Object System.Windows.Media.Animation.ObjectAnimationUsingKeyFrames
    $keep.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(110))
    $keep.FillBehavior = 'Stop'
    [void]$keep.KeyFrames.Add((New-Object System.Windows.Media.Animation.DiscreteObjectKeyFrame ([System.Windows.Visibility]::Visible, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::Zero))))
    $El.BeginAnimation($VisibilityProp, $keep)
    $El.BeginAnimation($OpacityProp, (New-Anim 0 100))
}

# Fades $El in while it slides into place from $X, $Y.
function Start-SlideIn($El, [double]$X, [double]$Y) {
    if (-not $script:Motion) { return }
    $move = New-Object System.Windows.Media.TranslateTransform
    $El.RenderTransform = $move
    if ($X) { $move.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, (New-Anim 0 200 $X)) }
    if ($Y) { $move.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-Anim 0 200 $Y)) }
    $El.BeginAnimation($OpacityProp, (New-Anim 1 160 0))
}

# The cover: chats fly from one account to the other and back while the burst
# turns a little. Then everything rests, so nothing moves while you read.
# It eases to a stop when you go to another window, and carries on when you return.
function Test-InFront { return $script:Win.IsActive }
$script:CoverOn = $false       # playing, or stopped halfway
$script:CoverWaits = $false    # asked for while another window was in front
$script:CoverSpeed = 1.0
$script:CoverTurn = $null
function Start-Cover {
    if (-not $script:Motion -or $script:Closed -or $script:CoverOn) { return }
    if (-not (Test-InFront)) { $script:CoverWaits = $true; return }
    $script:CoverOn = $true; $script:CoverWaits = $false; $script:CoverSpeed = 1.0
    $turn = New-Object System.Windows.Media.Animation.DoubleAnimation
    $turn.By = 80
    $turn.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(12))
    $turn.EasingFunction = New-Object System.Windows.Media.Animation.SineEase -Property @{ EasingMode = 'EaseInOut' }
    $script:CoverTurn = $turn.CreateClock()
    $ui.SunTurn.ApplyAnimationClock([System.Windows.Media.RotateTransform]::AngleProperty, $script:CoverTurn)
    $ui.Cover.Resources['CoverPlay'].Begin($ui.Cover, $true)
}
# The picture on another page, once: the burst comes up, and the chats arrive one after another.
function Start-Arrive($El, [double]$X, [double]$Y, [int]$Wait, [int]$Ms = 420) {
    if (-not $script:Motion) { return }
    $move = New-Object System.Windows.Media.TranslateTransform $X, $Y
    $El.RenderTransform = $move
    foreach ($p in [System.Windows.Media.TranslateTransform]::XProperty, [System.Windows.Media.TranslateTransform]::YProperty) {
        $a = New-Anim 0 $Ms; $a.BeginTime = [TimeSpan]::FromMilliseconds($Wait); $move.BeginAnimation($p, $a)
    }
    $show = New-Anim 1 ([int]($Ms / 2)) 0; $show.BeginTime = [TimeSpan]::FromMilliseconds($Wait)
    $El.Opacity = 0; $show.FillBehavior = 'HoldEnd'
    $El.BeginAnimation($OpacityProp, $null); $El.BeginAnimation($OpacityProp, $show)
}
function Start-Scene([string]$Name) {
    if (-not $script:Motion) { return }
    $sun = @{ sync = $ui.SyncSun; copy = $ui.CopySun; deleted = $ui.DeletedSun }[$Name]
    $sun.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-Anim 0 700 56))
    if ($Name -eq 'copy') { Start-Arrive $ui.CopyBubble -66 22 250 700; return }
    $i = 0
    foreach ($part in 'A', 'B', 'C') { Start-Arrive $ui["$(if ($Name -eq 'sync') { 'Sync' } else { 'Deleted' })$part"] 0 14 (220 + 110 * $i); $i++ }
}
# Speeds the cover up or slows it down a step, 30 times a second, for half a second.
$script:CoverPace = New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::Render)
$script:CoverPace.Interval = [TimeSpan]::FromMilliseconds(33)
$script:CoverPace.Add_Tick({
    $go = Test-InFront
    if ($script:CoverOn) {
        $play = $ui.Cover.Resources['CoverPlay']; $turn = $script:CoverTurn.Controller
        if ($go -and $script:CoverSpeed -le 0) { $play.Resume($ui.Cover); $turn.Resume() }
        $script:CoverSpeed = [Math]::Max(0.0, [Math]::Min(1.0, $script:CoverSpeed + $(if ($go) { 0.07 } else { -0.07 })))   # "0.0": with 0, PowerShell rounds
        if ($script:CoverSpeed -gt 0) { $play.SetSpeedRatio($ui.Cover, $script:CoverSpeed); $turn.SpeedRatio = $script:CoverSpeed }
        else { $play.Pause($ui.Cover); $turn.Pause() }
    }
    if (-not $script:CoverOn -or $script:CoverSpeed -eq [int]$go) { $script:CoverPace.Stop() }
})
function Update-CoverPace {
    if ($script:CoverWaits -and (Test-InFront)) { Start-Cover }
    if ($script:CoverTurn -and $script:CoverOn -and $script:CoverSpeed -ne [int](Test-InFront)) { $script:CoverPace.Start() }
}
# When the window opens the burst rises first. Until then it waits below.
if ($script:Motion) {
    $ui.SunMove.Y = 100; $ui.LeftMove.Y = 90; $ui.RightMove.Y = 90; $ui.BubbleA.Opacity = 0
    $script:CoverOn = $true
    $ui.Cover.Resources['CoverPlay'].Add_Completed({ $script:CoverOn = $false })
    $ui.Cover.Resources['CoverRise'].Add_Completed({ $script:CoverOn = $false; Start-Cover })
    $script:Win.Add_ContentRendered({
        # The first picture may already show part of it: carry on from there.
        $rise = $ui.Cover.Resources['CoverRise']; $done = $(if ($script:Splash) { $script:Splash::Risen } else { 0 })
        if ($done -ge 2.2) { $script:CoverOn = $false; Start-Cover }
        else {
            $rise.Begin($ui.Cover, $true)
            if ($done) { $rise.SeekAlignedToLastTick($ui.Cover, [TimeSpan]::FromSeconds($done), 'BeginTime') }
        }
        $ui.SunMove.Y = 0; $ui.LeftMove.Y = 0; $ui.RightMove.Y = 0; $ui.BubbleA.Opacity = 1
    })
    $ui.Cover.Add_MouseEnter({ if (Test-InFront) { Start-Cover } })
}
# ---------------------------------------------------------------------------
# Dialogs (in the window, like Windows 11's own)
# ---------------------------------------------------------------------------
function Set-DialogContent([string]$Title, [string]$Text, [string]$Primary, [string]$Secondary, $InputText, [switch]$Danger, $Switch = $null, [string]$Note, $Look = $null) {
    $ui.DlgTitle.Text = $Title
    $ui.DlgText.Text = $Text
    $ui.DlgText.Visibility = $(if ($Text) { 'Visible' } else { 'Collapsed' })
    $ui.DlgPrimary.Content = $Primary
    if ($Danger) { Set-Paint $ui.DlgPrimary 'Background' 'DangerFill'; $ui.DlgPrimary.Foreground = 'White' }
    else { foreach ($p in 'Background', 'Foreground') { $ui.DlgPrimary.ClearValue([System.Windows.Controls.Control]::"${p}Property") } }
    if ($Secondary) { $ui.DlgSecondary.Content = $Secondary; $ui.DlgSecondary.Visibility = 'Visible'; $ui.DlgButtons.Columns = 2 }
    else { $ui.DlgSecondary.Visibility = 'Collapsed'; $ui.DlgButtons.Columns = 1 }
    if ($null -ne $InputText) { $ui.DlgInput.Text = $InputText; $ui.DlgInput.Visibility = 'Visible' }
    else { $ui.DlgInput.Visibility = 'Collapsed' }
    $script:DlgPick = $null
    if ($Look) { $script:DlgPick = [pscustomobject]@{ Color = $Look.Color; Icon = $Look.Icon }; Update-DialogLook }
    foreach ($n in 'DlgAvatar', 'DlgLook') { $ui[$n].Visibility = $(if ($Look) { 'Visible' } else { 'Collapsed' }) }
    if ($null -ne $Switch) { $ui.DlgSwitch.IsChecked = [bool]$Switch; $ui.DlgSwitch.Visibility = 'Visible'; Update-DialogSwitch }
    else { $ui.DlgSwitch.Visibility = 'Collapsed' }
    $ui.DlgNote.Text = $Note
    $ui.DlgNote.Visibility = $(if ($Note) { 'Visible' } else { 'Collapsed' })
    Show-Layer $ui.DialogLayer $ui.DialogCard
}

# What the sync switch in the dialog means, as it's set now.
function Update-DialogSwitch {
    $ui.DlgSwitchText.Text = $(if ($ui.DlgSwitch.IsChecked) { 'Every account gets every chat, with every message' }
                               else { "Your newest messages here won't show in the other account until you sync" })
}
$ui.DlgSwitch.Add_Click({ Update-DialogSwitch })

# ---- Avatars ----
# The same drawings as on the Mac.
$IconShapes = @{
    person = 'M10,3 A3.5,3.5 0 1 1 9.99,3 Z M3.5,17.5 C3.5,13.9 6.4,12 10,12 C13.6,12 16.5,13.9 16.5,17.5'
    work   = 'M4.5,6.5 H15.5 A2,2 0 0 1 17.5,8.5 V15 A2,2 0 0 1 15.5,17 H4.5 A2,2 0 0 1 2.5,15 V8.5 A2,2 0 0 1 4.5,6.5 Z M7,6.5 V5 A1.5,1.5 0 0 1 8.5,3.5 H11.5 A1.5,1.5 0 0 1 13,5 V6.5 M2.5,11.2 H17.5'
    home   = 'M3,9.5 L10,3 L17,9.5 V16 A1,1 0 0 1 16,17 H12.5 V12 H7.5 V17 H4 A1,1 0 0 1 3,16 Z'
    school = 'M10,4 L1.5,8 L10,12 L18.5,8 Z M5,10 V14 C6.3,15.2 8,15.8 10,15.8 C12,15.8 13.7,15.2 15,14 V10'
    code   = 'M7,5.5 L2.5,10 L7,14.5 M13,5.5 L17.5,10 L13,14.5'
    star   = 'M10,2.8 L12.2,7.3 L17.2,8 L13.6,11.5 L14.45,16.5 L10,14.2 L5.55,16.5 L6.4,11.5 L2.8,8 L7.8,7.3 Z'
    people = 'M7.5,4 A3,3 0 1 1 7.49,4 Z M1.8,16.5 C1.8,13.4 4.4,11.8 7.5,11.8 C10.6,11.8 13.2,13.4 13.2,16.5 M12.8,4.2 A3,3 0 0 1 12.8,9.8 M15.2,12.4 C17,13.1 18.2,14.5 18.2,16.5'
    heart  = 'M10,16.5 C10,16.5 3,12.5 3,7.8 A3.8,3.8 0 0 1 10,5.7 A3.8,3.8 0 0 1 17,7.8 C17,12.5 10,16.5 10,16.5 Z'
    shop   = 'M4.5,7 H15.5 L16.3,17 H3.7 Z M7,9.5 V6 A3,3 0 0 1 13,6 V9.5'
    chart  = 'M3,17 H17 M5.5,13 V10.5 M10,13 V4 M14.5,13 V7.5'
    book   = 'M10,5.5 C8.3,4.3 5.8,3.8 2.5,4 V15.5 C5.8,15.3 8.3,15.8 10,17 C11.7,15.8 14.2,15.3 17.5,15.5 V4 C14.2,3.8 11.7,4.3 10,5.5 Z M10,5.5 V17'
    flask  = 'M7,3 H13 M8.2,3 V8 L3.8,15.2 A1.3,1.3 0 0 0 4.9,17.2 H15.1 A1.3,1.3 0 0 0 16.2,15.2 L11.8,8 V3 M6.5,12.5 H13.5'
    bulb   = 'M7.5,14 C7.5,12.3 4.8,11.1 4.8,8 A5.2,5.2 0 0 1 15.2,8 C15.2,11.1 12.5,12.3 12.5,14 Z M8.5,17.5 H11.5'
    bolt   = 'M11.5,2.5 L4,11.5 H9.5 L8.5,17.5 L16,8.5 H10.5 Z'
    coffee = 'M3,7.5 H14 V12.5 A4,4 0 0 1 10,16.5 H7 A4,4 0 0 1 3,12.5 Z M14,9 H15 A2.25,2.25 0 0 1 15,13.5 H14 M6.5,3 V4.3 M10.5,3 V4.3'
    music  = 'M7.5,15 V5 L16,3 V13 M7.5,15 A2.3,2.3 0 1 1 2.9,15 A2.3,2.3 0 0 1 7.5,15 Z M16,13 A2.3,2.3 0 1 1 11.4,13 A2.3,2.3 0 0 1 16,13 Z'
    game   = 'M6.5,5 H13.5 A4.5,4.5 0 0 1 17.9,8.6 L18.7,12.6 A2.3,2.3 0 0 1 14.6,14.4 L13,12.8 H7 L5.4,14.4 A2.3,2.3 0 0 1 1.3,12.6 L2.1,8.6 A4.5,4.5 0 0 1 6.5,5 Z M5.8,8.9 H8.2 M13.2,8.9 H13.3'
    camera = 'M4,6 H6.5 L8,3.8 H12 L13.5,6 H16 A1.5,1.5 0 0 1 17.5,7.5 V14.5 A1.5,1.5 0 0 1 16,16 H4 A1.5,1.5 0 0 1 2.5,14.5 V7.5 A1.5,1.5 0 0 1 4,6 Z M12.6,10.8 A2.6,2.6 0 1 1 7.4,10.8 A2.6,2.6 0 0 1 12.6,10.8 Z'
    globe  = 'M17.5,10 A7.5,7.5 0 1 1 2.5,10 A7.5,7.5 0 0 1 17.5,10 Z M2.5,10 H17.5 M10,2.5 C14,7 14,13 10,17.5 C6,13 6,7 10,2.5 Z'
    plane  = 'M17.5,2.5 L2.5,8 L8.7,11.3 L12,17.5 Z M8.7,11.3 L17.5,2.5'
    leaf   = 'M5.5,14.5 C2.5,8.5 8,3.5 16.5,3.5 C16.5,12 11.5,17.5 5.5,14.5 Z M3,17 L11,9'
    sun    = 'M13.3,10 A3.3,3.3 0 1 1 6.7,10 A3.3,3.3 0 0 1 13.3,10 Z M10,2 V3 M10,17 V18 M2,10 H3 M17,10 H18 M4.3,4.3 L5,5 M15,15 L15.7,15.7 M4.3,15.7 L5,15 M15,5 L15.7,4.3'
    moon   = 'M16.8,11.8 A7,7 0 1 1 8.2,3.2 A5.6,5.6 0 0 0 16.8,11.8 Z'
    crown  = 'M3.5,16 L2.5,6 L6.7,9.5 L10,4 L13.3,9.5 L17.5,6 L16.5,16 Z'
}
# What an avatar shows: a letter, or an icon. Without a name there's no letter: a person then.
function Get-Mark([string]$Name, [string]$Icon) {
    $letter = Get-Initial $Name
    if (-not $Icon -and -not $letter) { $Icon = 'person' }
    if ($Icon) { return [pscustomobject]@{ Icon = $Icon; Letter = ''; Glyph = $IconShapes[$Icon] } }
    return [pscustomobject]@{ Icon = ''; Letter = $letter; Glyph = '' }
}

# An account's look. One it has never had is picked now, and kept.
function Get-Look([string]$Id) {
    if (-not $script:Looks.ContainsKey($Id)) {
        $script:Looks[$Id] = [pscustomobject]@{ Color = Get-FreeColor @($script:Looks.Values | ForEach-Object { $_.Color }); Icon = '' }
        try { Save-AccountLooks $script:Looks } catch { }
    }
    return $script:Looks[$Id]
}

# The choices in the dialog, and its avatar, as they're picked now.
function Update-DialogLook {
    $script:DlgFilling = $true
    $pick = $script:DlgPick; $mark = Get-Mark $ui.DlgInput.Text $pick.Icon
    $ui.DlgAvatar.Tag = [string]$pick.Color; $ui.DlgLetter.Text = $mark.Letter; $ui.DlgGlyph.Data = [System.Windows.Media.Geometry]::Parse($mark.Glyph)
    foreach ($b in $ui.DlgColors.Children) { $b.IsChecked = ($b.Uid -eq $pick.Color) }
    foreach ($b in $ui.DlgIcons.Children) {
        $b.Tag = [string]$pick.Color; $b.IsChecked = ($b.Uid -eq $mark.Icon)
        Set-Paint $b 'Foreground' $(if ($b.IsChecked) { $pick.Color.Substring(0, 1).ToUpperInvariant() + $pick.Color.Substring(1) + 'Ink' } else { 'Dim' })
        if (-not $b.Uid) { $letter = Get-Initial $ui.DlgInput.Text; $b.IsEnabled = [bool]$letter; $b.Content.Text = $(if ($letter) { $letter } else { 'A' }) }
    }
    $script:DlgFilling = $false
}
$ui.DlgInput.Add_TextChanged({ if ($script:DlgPick) { Update-DialogLook } })
foreach ($c in $LookColors) {
    $b = New-Object System.Windows.Controls.RadioButton
    $b.Style = $script:Win.FindResource('Swatch'); $b.GroupName = 'LookColor'; $b.Uid = $c; $b.Tag = [string]$c
    $b.ToolTip = $c.Substring(0, 1).ToUpper() + $c.Substring(1); [System.Windows.Automation.AutomationProperties]::SetName($b, $b.ToolTip)
    $b.Add_Checked({ param($s) if ($script:DlgPick -and -not $script:DlgFilling) { $script:DlgPick.Color = $s.Uid; Update-DialogLook } })
    [void]$ui.DlgColors.Children.Add($b)
}
foreach ($i in @('') + $LookIcons) {
    $b = New-Object System.Windows.Controls.RadioButton
    $b.Style = $script:Win.FindResource('Mark'); $b.GroupName = 'LookIcon'; $b.Uid = $i
    if ($i) { $b.Content = New-Object System.Windows.Shapes.Path; $b.Content.Data = [System.Windows.Media.Geometry]::Parse($IconShapes[$i]) }
    else { $b.Content = New-Object System.Windows.Controls.TextBlock }
    $b.Content.Style = $script:Win.FindResource($(if ($i) { 'LookIcon' } else { 'Letter' }))
    $b.ToolTip = $(if ($i) { $i.Substring(0, 1).ToUpper() + $i.Substring(1) } else { 'First letter of the name' }); [System.Windows.Automation.AutomationProperties]::SetName($b, $b.ToolTip)
    $b.Add_Checked({ param($s) if ($script:DlgPick -and -not $script:DlgFilling) { $script:DlgPick.Icon = $s.Uid; Update-DialogLook } })
    [void]$ui.DlgIcons.Children.Add($b)
}

# Returns @{ Ok; Text; Switch; Look }. $Switch: $null for no sync switch, else how it starts.
# $Look: @{ Color; Icon } to also pick an avatar.
function Show-Dialog {
    param([string]$Title, [string]$Text, [string]$Primary = 'OK', [string]$Secondary, $InputText = $null, [switch]$Danger, $Switch = $null, [string]$Note, $Look = $null)
    if ($script:TestAnswer) { return (& $script:TestAnswer $Title $Text $InputText $Switch) }
    if ($script:Closed -or $script:DlgFrame) { return [pscustomobject]@{ Ok = $false; Text = ''; Switch = [bool]$Switch } }
    $focusBefore = [System.Windows.Input.Keyboard]::FocusedElement
    Set-DialogContent $Title $Text $Primary $Secondary $InputText -Danger:$Danger -Switch $Switch -Note $Note -Look $Look
    $script:DlgResult = $null
    $script:DlgFrame = New-Object System.Windows.Threading.DispatcherFrame
    $null = $script:Win.Dispatcher.BeginInvoke('Input', [Action]{
        if ($ui.DlgInput.Visibility -eq 'Visible') { [void]$ui.DlgInput.Focus(); $ui.DlgInput.SelectAll() }
        else { [void]$ui.DlgPrimary.Focus() }
    })
    [System.Windows.Threading.Dispatcher]::PushFrame($script:DlgFrame)
    $script:DlgFrame = $null
    Hide-Layer $ui.DialogLayer
    if (-not $script:Closed -and $focusBefore -is [System.Windows.UIElement]) { [void]$focusBefore.Focus() }
    return [pscustomobject]@{ Ok = ($script:DlgResult -eq 'primary'); Text = $ui.DlgInput.Text; Switch = [bool]$ui.DlgSwitch.IsChecked; Look = $script:DlgPick }
}

function Close-Dialog([string]$Result) {
    if (-not $script:DlgFrame) { return }
    $script:DlgResult = $Result
    $script:DlgFrame.Continue = $false
}
$ui.DlgPrimary.Add_Click({ Close-Dialog 'primary' })
$ui.DlgSecondary.Add_Click({ Close-Dialog 'secondary' })
$script:Win.Add_PreviewKeyDown({
    param($s, $e)
    $find = $(if ($ui.CopyPage.IsVisible) { $ui.CopyFind } else { $ui.SyncFind })
    if ($script:DlgFrame) {
        if ($e.Key -eq 'Escape') { Close-Dialog 'secondary'; $e.Handled = $true }
        elseif ($e.Key -eq 'Return') {
            # Enter confirms, unless Cancel is what's focused. A key still held
            # down from opening the dialog doesn't count.
            if (-not $e.IsRepeat) { Close-Dialog $(if ($ui.DlgSecondary.IsKeyboardFocused) { 'secondary' } else { 'primary' }) }
            $e.Handled = $true
        }
    } elseif ($script:BusyOn) {
        if ($e.Key -ne 'System') { $e.Handled = $true }   # nothing behind the overlay reacts to keys (Alt+F4 still works)
    } elseif ($e.Key -eq 'Escape' -and $find.IsKeyboardFocused -and $find.Text) {
        $find.Text = ''; $e.Handled = $true      # the first Esc ends the search, the next one goes back
    } elseif ($e.Key -eq 'F' -and [System.Windows.Input.Keyboard]::Modifiers -eq 'Control' -and $find.IsVisible) {
        [void]$find.Focus(); $find.SelectAll(); $e.Handled = $true
    } elseif ($e.Key -eq 'Escape' -and $ui.HomePage.Visibility -ne 'Visible') {
        Show-Page 'home'; $e.Handled = $true
    }
})

function Show-Error([string]$Title, [string]$Text) { [void](Show-Dialog -Title $Title -Text $Text -Primary 'OK') }

# Result line at the top of the home page.
function Show-Info([string]$Text, [string]$Kind = 'success') {
    if (-not $Text) { $ui.InfoBar.Visibility = 'Collapsed'; return }
    if ($Kind -eq 'success') {
        Set-Paint $ui.InfoBar 'Background' 'GoodBg'; Set-Paint $ui.InfoBar 'BorderBrush' 'GoodLine'
        $ui.InfoIcon.Text = [string][char]0xE930; Set-Paint $ui.InfoIcon 'Foreground' 'Good'
    } else {
        Set-Paint $ui.InfoBar 'Background' 'WarnBg'; Set-Paint $ui.InfoBar 'BorderBrush' 'WarnLine'
        $ui.InfoIcon.Text = [string][char]0xE7BA; Set-Paint $ui.InfoIcon 'Foreground' 'Warn'
    }
    $ui.InfoText.Text = $Text
    $ui.InfoBar.Visibility = 'Visible'
    if ($Kind -eq 'success') { $script:CoverDue = $true }   # the cover plays once the overlay is gone
    $ui.HomeScroll.ScrollToTop()     # it's at the top: make sure it's seen
    Start-SlideIn $ui.InfoBar 0 -8
}
$ui.InfoClose.Add_Click({ Show-Info $null })

function Show-Page([string]$Name) {
    $page = @{ home = $ui.HomePage; sync = $ui.SyncPage; copy = $ui.CopyPage; deleted = $ui.DeletedPage }[$Name]
    $fresh = $page.Visibility -ne 'Visible'
    # The cover stays where it is; what's under it slides in.
    if ($fresh) { Start-SlideIn @{ home = $ui.HomeBody; sync = $ui.SyncBody; copy = $ui.CopyBody; deleted = $ui.DeletedBody }[$Name] $(if ($Name -eq 'home') { -24 } else { 24 }) 0 }    $ui.HomePage.Visibility = $(if ($Name -eq 'home') { 'Visible' } else { 'Collapsed' })
    $ui.SyncPage.Visibility = $(if ($Name -eq 'sync') { 'Visible' } else { 'Collapsed' })
    $ui.CopyPage.Visibility = $(if ($Name -eq 'copy') { 'Visible' } else { 'Collapsed' })
    $ui.DeletedPage.Visibility = $(if ($Name -eq 'deleted') { 'Visible' } else { 'Collapsed' })
    Update-TitleBar
    Update-MenuButton
    if ($fresh -and $Name -ne 'home') { Start-Scene $Name }
}

# ---------------------------------------------------------------------------
# Background work runs in a separate hidden process. (In this one, .NET's
# memory clean-up pauses every thread, the window's included, so a sync made
# the progress bar stutter.)
# ---------------------------------------------------------------------------
$script:WorkerPath = Join-Path $PSScriptRoot 'ClaudeAccountsWorker.ps1'
$script:Inbox = $null
$script:WorkerProc = $null
$script:WorkSignal = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::AutoReset, "Local\ClaudeAccounts-work-$PID")   # wakes the worker

function Set-Busy([string]$Title, [string]$Text) {
    $ui.BusyTitle.Text = $Title
    $ui.BusyText.Text = $Text
    $script:BusyOn = $true
    Show-Layer $ui.Busy $ui.BusyCard
}
function Clear-Busy {
    $script:BusyOn = $false; Hide-Layer $ui.Busy
    if ($script:CoverDue) { $script:CoverDue = $false; Start-Cover }
}

# $true while something is being changed. (A quiet background check doesn't
# count: work started meanwhile waits for it, see Start-Work.)
function Test-Working { return ($script:BusyOn -or ($script:Job -and -not $script:Job.Quiet)) }

# Lets a quiet background check finish, showing that something is happening.
function Wait-QuietJob([string]$Title) {
    Set-Busy $Title 'Finishing the chat check...'
    $script:CheckFrame = New-Object System.Windows.Threading.DispatcherFrame
    $tm = New-Object System.Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(60)
    $tm.Add_Tick({ Update-Job; if (-not $script:Job) { $script:CheckFrame.Continue = $false } })
    $tm.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($script:CheckFrame)
    $tm.Stop()
    $script:CheckFrame = $null
    Clear-Busy
}

# $Quiet: no overlay (for the background check when the window opens).
function Start-Work([string]$Title, [scriptblock]$Work, $Arg, [scriptblock]$Done, [switch]$Quiet) {
    if ($script:Closed) { return }
    if ($script:Job) {
        if ($Quiet -or -not $script:Job.Quiet) { return }
        Wait-QuietJob $Title
    }
    if (-not $Quiet) { Set-Busy $Title 'Starting...' }
    $job = @{ Work = $Work; Arg = $Arg; Seen = 0; Done = $Done; Quiet = [bool]$Quiet }
    try { Send-Job $job } catch {
        # Couldn't even start (say, the disk is full): don't leave the overlay up.
        Clear-Busy
        Show-Error "Couldn't start" $_.Exception.Message
        return
    }
    $script:Job = $job
    Update-Pace
}

# Puts the work in the worker's folder and wakes it.
function Send-Job($Job) {
    $Job.Proc = Start-Worker
    $Job.Dir = Join-Path $script:Inbox ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $Job.Dir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Job.Dir 'job.ps1'), $Job.Work.ToString(), (New-Object System.Text.UTF8Encoding $false))
    if ($null -ne $Job.Arg) { $Job.Arg | Export-Clixml -LiteralPath (Join-Path $Job.Dir 'arg.xml') -Depth 12 }
    [System.IO.File]::WriteAllText((Join-Path $Job.Dir 'ready'), '')
    $Job.Since = [System.Diagnostics.Stopwatch]::StartNew()
    [void]$script:WorkSignal.Set()
}

# A worker takes its work within seconds. One that hasn't after a minute is stuck: another
# one gets the work, once. Whoever renames "ready" has the work, so it's never done twice.
$script:TakeLimit = 60
function Test-JobStuck($Job) {
    if (-not $Job.Proc.HasExited -and $Job.Since.Elapsed.TotalSeconds -lt $script:TakeLimit) { return $false }
    try { [System.IO.File]::Move((Join-Path $Job.Dir 'ready'), (Join-Path $Job.Dir 'late')) } catch { return $false }
    return $true
}

# A folder for a new worker to find its work in. Never an old one: that could still hold
# work from before. Folders of windows that have gone are cleared away.
function New-Inbox {
    $all = Join-Path $env:TEMP 'ClaudeAccounts'
    foreach ($d in @(Get-ChildItem -LiteralPath $all -Directory -ErrorAction SilentlyContinue)) {
        $id = ($d.Name -split '-')[0] -as [int]
        if ($id -and ($id -eq $PID -or -not (Get-Process -Id $id -ErrorAction SilentlyContinue))) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $script:Inbox = Join-Path $all ("$PID-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:Inbox -Force | Out-Null
}

function Get-PowerShellPath {
    if ($PSHOME -and (Test-Path -LiteralPath (Join-Path $PSHOME 'powershell.exe'))) { return (Join-Path $PSHOME 'powershell.exe') }
    return (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe')
}

# The worker process: started once and kept running (it ends with the window).
function Start-Worker {
    $p = $script:WorkerProc
    if ($p -and -not $p.HasExited) { return $p }
    New-Inbox
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = Get-PowerShellPath
    $si.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Inbox "{1}" -Root "{2}" -Parent {3}' -f $script:WorkerPath, $script:Inbox, $script:Root, $PID
    $si.UseShellExecute = $false
    $si.CreateNoWindow = $true
    $si.WindowStyle = 'Hidden'
    $script:WorkerProc = [System.Diagnostics.Process]::Start($si)
    return $script:WorkerProc
}

function Stop-Worker {
    $p = $script:WorkerProc
    $script:WorkerProc = $null
    if ($p) { try { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(3000) } } catch { } }
    if ($script:Inbox) { Remove-Item -LiteralPath $script:Inbox -Recurse -Force -ErrorAction SilentlyContinue }
}

function Update-Job {
    $job = $script:Job
    if (-not $job) { return }
    # New progress lines.
    $progress = Join-Path $job.Dir 'progress.txt'
    if (Test-Path -LiteralPath $progress) {
        $lines = @()
        try {
            $fs = New-Object System.IO.FileStream ($progress, 'Open', 'Read', 'ReadWrite')
            $sr = New-Object System.IO.StreamReader ($fs, [System.Text.Encoding]::UTF8)
            $lines = @($sr.ReadToEnd() -split "`n" | Where-Object { $_ })
            $sr.Close()
        } catch { }
        if ($lines.Count -gt $job.Seen) {
            $msg = $lines[$lines.Count - 1]
            $job.Seen = $lines.Count
            if (-not $script:Asking) { $ui.BusyText.Text = $msg }
            if (-not $script:State) { $ui.SyncText.Text = $msg }   # first check: progress on the chats card
        }
    }
    $resultPath = Join-Path $job.Dir 'result.xml'
    $finished = Test-Path -LiteralPath $resultPath
    if (-not $finished -and (Test-JobStuck $job)) {
        Stop-Worker
        if (-not $job.Again) {
            $job.Again = $true
            try { Send-Job $job; return } catch { }
        }
    }
    if (-not $finished -and -not $job.Proc.HasExited -and (Test-Path -LiteralPath $job.Dir)) { return }
    $result = $null; $err = $null
    if ($finished) {
        try {
            $outcome = Import-Clixml -LiteralPath $resultPath
            $result = $outcome.Result; $err = $outcome.Error
        } catch {
            # Something else (a virus scanner, say) can hold a new file for a
            # moment: look again on the next ticks before giving up.
            $job.Tries = [int]$job.Tries + 1
            if ($job.Tries -lt 20) { return }
            $err = "Couldn't read the result: $($_.Exception.Message)"
        }
    } else {
        $err = 'The background work stopped unexpectedly. Try again.'
    }
    $script:Job = $null
    Remove-Item -LiteralPath $job.Dir -Recurse -Force -ErrorAction SilentlyContinue
    if (-not $job.Quiet) { Clear-Busy }
    try { & $job.Done $result $err } catch { Show-Error 'Something went wrong' $_.Exception.Message }
}


# Jobs run in the worker. $q takes progress lines; $a is the argument.
$JobLoad = {
    param($q, $a)
    $q.Enqueue('Reading each account''s chat list...')
    Update-TranscriptIndex
    $accounts = Read-ClaudeAccounts
    $q.Enqueue('Comparing chats across accounts...')
    $rows = Get-ChatOverview $accounts
    [pscustomobject]@{
        Accounts = @($accounts | ForEach-Object { [pscustomobject]@{ Id = $_.Name; Chats = $_.Chats } })
        Rows     = $rows
        CanUndo  = (Test-CanUndoSync)
    }
}

# $a: From / To (an account id, or $null for all), Keys (chat keys, or $null for all), Reopen
$JobSync = {
    param($q, $a)
  try {
    Update-TranscriptIndex
    $q.Enqueue('Comparing chats...')
    $accounts = Read-ClaudeAccounts
    $from = $accounts; $to = $accounts
    if ($a.From) { $from = @($accounts | Where-Object { $_.Name -eq $a.From }) }
    if ($a.To) { $to = @($accounts | Where-Object { $_.Name -eq $a.To }) }
    $script:skippedMissing = 0
    $plan = Build-Plan $from $to $a.Decide
    if ($a.Keys) {
        $want = @{}
        foreach ($k in $a.Keys) { $want[$k] = 1 }
        $plan = @($plan | Where-Object { $want.ContainsKey($_.Key) })
    }
    $q.Enqueue('Updating your accounts...')
    $say = { param($m, $c) $q.Enqueue($m) }.GetNewClosure()
    $held = $(if ($a.Keys) { 0 } else { [int]$script:skippedDeleted })
    $r = Invoke-SyncPlan $plan $say
    $r | Add-Member -NotePropertyName HeldDeleted -NotePropertyValue $held -Force
    $r
  } finally {
    # Also after a failure: Claude was open, so it comes back.
    if ($a.Reopen) { $q.Enqueue('Opening Claude again...'); try { Start-ClaudeDesktop } catch { } }
  }
}

$JobUndo = {
    param($q, $a)
    $q.Enqueue('Putting things back...')
    $say = { param($m, $c) $q.Enqueue($m) }.GetNewClosure()
    try { Invoke-SyncUndo $say }
    finally { if ($a.Reopen) { $q.Enqueue('Opening Claude again...'); try { Start-ClaudeDesktop } catch { } } }
}

# $a: Mode ('switch' or 'add'), Target, Sync ($true to sync chats first), Reopen
$JobSwitch = {
    param($q, $a)
    $r = [pscustomobject]@{ Sync = $null; HeldDeleted = 0; OpenError = $null }
    try {
        if ($a.Sync) {
            $q.Enqueue('Syncing chats first, so nothing is left behind...')
            Update-TranscriptIndex
            $accounts = Read-ClaudeAccounts
            $script:skippedMissing = 0
            $plan = Build-Plan $accounts $accounts
            $say = { param($m, $c) $q.Enqueue($m) }.GetNewClosure()
            $r.HeldDeleted = [int]$script:skippedDeleted
            $r.Sync = Invoke-SyncPlan $plan $say
        }
        if ($a.Mode -eq 'add') {
            $q.Enqueue('Saving the current sign-in...')
            Clear-ClaudeLogin
        } else {
            $q.Enqueue('Switching sign-in...')
            Switch-ClaudeLogin $a.Target
        }
    } catch {
        # The switch didn't happen; if Claude was open, open it again.
        if ($a.Reopen) { try { Start-ClaudeDesktop } catch { } }
        throw
    }
    $q.Enqueue('Opening Claude...')
    try { Start-ClaudeDesktop } catch { $r.OpenError = $_.Exception.Message }
    $r
}

# Finding and starting Claude takes a second or so: not on the window's thread.
$JobOpen = { param($q, $a) Start-ClaudeDesktop }

# ---------------------------------------------------------------------------
# Accounts
# ---------------------------------------------------------------------------
function Get-Name([string]$Id) {
    if ($script:Names.ContainsKey($Id) -and $script:Names[$Id]) { return $script:Names[$Id] }
    return $null
}

function Get-ShortName([string]$Id) {
    $n = Get-Name $Id
    if ($n) { return $n }
    if (-not $Id) { return 'this account' }
    return ('Account ' + $Id.Substring(0, [Math]::Min(8, $Id.Length)))
}

function Format-Count([int]$N, [string]$One, [string]$Many) {
    if ($N -eq 1) { return "1 $One" }
    return "$N $Many"
}

function Get-KnownAccountIds {
    $ids = New-Object System.Collections.Generic.List[string]
    if ($script:State) { foreach ($a in $script:State.Accounts) { $ids.Add($a.Id) } }
    else { $gone = Get-RemovedAccounts; foreach ($k in $script:Settings.Known) { if ($gone -notcontains $k) { $ids.Add($k) } } }
    foreach ($k in (Get-SavedLogins).Keys) { if (-not $ids.Contains($k)) { $ids.Add($k) } }
    if ($script:LastSignedIn -and $script:LastSignedIn -ne '?' -and -not $ids.Contains($script:LastSignedIn)) { $ids.Add($script:LastSignedIn) }
    return ,$ids
}

$AccountRow = 'ClaudeAccounts.AccountRow' -as [type]
function New-AccountRow([hashtable]$Values) { if ($AccountRow) { New-Object $AccountRow -Property $Values } else { [pscustomobject]$Values } }
function Update-Accounts {
    # If Claude is writing its settings right now they can't be read: keep what was known.
    $signedIn = $(if ($script:LastSignedIn -ne '?') { $script:LastSignedIn })
    try { $signedIn = Get-SignedInAccountId } catch { }
    $script:LastSignedIn = $signedIn
    $saved = Get-SavedLogins
    $chats = @{}
    if ($script:State) { foreach ($a in $script:State.Accounts) { $chats[$a.Id] = $a.Chats } }

    $items = @()
    foreach ($id in (Get-KnownAccountIds)) {
        $here = ($id -eq $signedIn)
        $isSaved = $saved.ContainsKey($id)
        $count = 0; if ($chats.ContainsKey($id)) { $count = $chats[$id] }
        $sub = Format-Count $count 'chat' 'chats'
        if ($script:State -and -not $chats.ContainsKey($id)) { $sub = 'Open its Code tab in Claude once, so chats can sync' }
        if (-not $here -and -not $isSaved) { $sub = "Not set up yet $Dot $sub" }
        $name = Get-ShortName $id
        $look = Get-Look $id; $mark = Get-Mark (Get-Name $id) $look.Icon
        $items += New-AccountRow @{
            Id      = $id
            Name    = $name
            Color   = [string]$look.Color
            Letter  = $mark.Letter
            Glyph   = $mark.Glyph
            LookName = "Change $name's name, color or icon"
            Sub     = $sub
            Here    = $here
            Saved   = $isSaved
            Action  = $(if ($isSaved) { 'Switch' } else { 'Set up' })
            GoTip   = $(if ($isSaved) { "Open Claude signed in to $name" } else { "Sign in to $name once in Claude" })
            # Until the first check finishes the chat counts aren't known: show a placeholder.
            SubVis  = $(if ($script:State) { 'Visible' } else { 'Collapsed' })
            SkelVis = $(if ($script:State -and -not $script:Crossing) { 'Collapsed' } else { 'Visible' })
            HereVis = $(if ($here) { 'Visible' } else { 'Collapsed' })
            GoVis   = $(if ($here) { 'Collapsed' } else { 'Visible' })
            Sort    = ('{0}{1}{2}{3}' -f [int](-not $here), [int](-not $isSaved), [int](-not (Get-Name $id)), $name)
        }
    }
    $items = @($items | Sort-Object Sort); $now = @($ui.AccountList.ItemsSource)
    # The same accounts in the same order: only fill in what is new. A new list would flicker.
    if ($AccountRow -and $items.Count -and ($items.Id -join ' ') -eq ($now.Id -join ' ')) {
        for ($i = 0; $i -lt $items.Count; $i++) { foreach ($p in $AccountRow.GetProperties()) { $p.SetValue($now[$i], $p.GetValue($items[$i])) } }
    } else {
        # A list of plain rows: in PowerShell's own list each row is wrapped, and the
        # window then never hears that something in it changed.
        if ($AccountRow) { $items = $items -as $AccountRow.MakeArrayType() }
        $ui.AccountList.ItemsSource = $items
    }
    # After Add account: a browser that was still signed in brings back the same account.
    if ($script:AddingFrom -and $signedIn) {
        $same = ($signedIn -eq $script:AddingFrom)
        $script:AddingFrom = $null
        if ($same) { Show-Info "Claude signed in to $(Get-ShortName $signedIn) again, not a different account. If your browser did that, sign out of claude.ai there first, then use Add account again." 'warning' }
    }
}

# ---------------------------------------------------------------------------
# Chats
# ---------------------------------------------------------------------------
function Format-When([double]$Ms) {
    if ($Ms -le 0) { return '' }
    $t = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$Ms).LocalDateTime
    $span = (Get-Date) - $t
    if ($span.TotalMinutes -lt 1) { return 'Just now' }
    if ($span.TotalHours -lt 1) { return ('{0} min ago' -f [int][Math]::Floor($span.TotalMinutes)) }
    if ($t.Date -eq (Get-Date).Date) { return $t.ToString('HH:mm') }
    if ($t.Date -eq (Get-Date).Date.AddDays(-1)) { return 'Yesterday' }
    if ($span.TotalDays -lt 7) { return $t.ToString('dddd') }
    return $t.ToString('d MMM')
}

function Join-Names([string[]]$Names) {
    if ($Names.Count -le 1) { return ($Names -join '') }
    return (($Names[0..($Names.Count - 2)] -join ', ') + ' and ' + $Names[-1])
}

# Whether syncing would change something. A dismissed chat isn't added where it's missing.
function Test-Differs($Row) {
    foreach ($v in $Row.Status.Values) { if ($v -in 'behind', 'split' -or ($v -eq 'missing' -and -not $Row.Dismissed)) { return $true } }
    return $false
}

# Deleted in one account, still in another, and nothing was decided about it.
function Test-DeletedSomewhere($Row) { return (-not $Row.Dismissed -and $Row.Status.Values -contains 'deleted') }
# Dismissed, and there is an account without it.
function Test-KeptOut($Row) { return ($Row.Dismissed -and @($Row.Status.Values | Where-Object { $_ -in 'missing', 'deleted' }).Count) }

# When there are more accounts than fit in a row, words say it instead of avatars.
$script:MostAvatars = 5
function Get-DeletedDetail($Row) {
    if ($Row.Dismissed) { return "Stays in $(Join-Names @($Row.Status.Keys | Where-Object { $Row.Status[$_] -in 'ok', 'behind', 'split', 'stuck' } | ForEach-Object { Get-ShortName $_ } | Sort-Object))" }
    $in = @($Row.DeletedAt.Keys | ForEach-Object { Get-ShortName $_ } | Sort-Object)
    $last = [long](($Row.DeletedAt.Values | Measure-Object -Maximum).Maximum)
    $text = "Deleted in $(Join-Names $in)"
    if ($last) { $text += "  $Dot  $([DateTimeOffset]::FromUnixTimeMilliseconds($last).LocalDateTime.ToString('d MMM'))" }
    if ($Row.Status.Count -gt $script:MostAvatars) {
        $still = @($Row.Status.Keys | Where-Object { $Row.Status[$_] -in 'ok', 'behind', 'split', 'stuck' } | ForEach-Object { Get-ShortName $_ } | Sort-Object)
        if ($still.Count) { $text += "  $Dot  Still in $(Join-Names $still)" }
    }
    return $text
}

# The accounts in the order they're shown everywhere.
function Get-AccountOrder {
    return @($script:State.Accounts | ForEach-Object { $_.Id } | Sort-Object @{ Expression = { $_ -ne $script:LastSignedIn } }, @{ Expression = { -not (Get-Name $_) } }, @{ Expression = { Get-ShortName $_ } })
}
function Get-Face([string]$Id) {
    $look = Get-Look $Id; $mark = Get-Mark (Get-Name $Id) $look.Icon
    return [pscustomobject]@{ Name = Get-ShortName $Id; Color = [string]$look.Color; Letter = $mark.Letter; Glyph = $mark.Glyph }
}
# For each account, whether it has the chat. An account in the same state looks the
# same in every row, so each is made once ($Made).
function Get-Presence($Row, $Order, $Made) {
    if ($Order.Count -gt $script:MostAvatars) { return $null }
    return ,@(foreach ($id in $Order) {
        $is = [string]$Row.Status[$id]; $k = "$id $is"
        if (-not $Made.ContainsKey($k)) {
            $f = Get-Face $id
            $tip = $(switch ($is) {
                'ok'      { "In $($f.Name)" }
                'behind'  { "In $($f.Name), without the newest messages" }
                'split'   { "Continued separately in $($f.Name)" }
                'stuck'   { "Continued separately in $($f.Name)" }
                'deleted' { "Deleted in $($f.Name)" }
                default   { "Not in $($f.Name)" }
            })
            $Made[$k] = [pscustomobject]@{ Color = $f.Color; Letter = $f.Letter; Glyph = $f.Glyph; Tip = $tip
                Full = $(if ($is -in 'ok', 'behind', 'split', 'stuck') { 1.0 } else { 0.0 }); Late = $(if ($is -in 'behind', 'split', 'stuck') { 1.0 } else { 0.0 }); Stay = ($is -in 'gone', 'stuck') }
        }
        $Made[$k]
    })
}

# A folder that's long loses its middle, so the project's own name can always be read.
function Format-Folder([string]$Path) {
    if ($Path.Length -le 64) { return $Path }
    $sep = $(if ($Path.Contains('\')) { '\' } else { '/' })
    $parts = $Path.TrimEnd('\', '/') -split '[\\/]'
    if ($parts.Count -lt 3) { return $Path }      # nothing in the middle
    $start = $parts[0] + $sep + [char]0x2026; $end = $sep + $parts[-1]
    for ($i = $parts.Count - 2; $i -gt 0; $i--) {
        $more = $sep + $parts[$i] + $end
        if ($start.Length + $more.Length -gt 64) { break }
        $end = $more
    }
    return $start + $end
}

# One line saying how a chat differs between accounts.
function Get-ChatDetail($Row) {
    $behind = @(); $missing = @(); $split = @(); $out = @($Row.DeletedAt.Keys | ForEach-Object { Get-ShortName $_ })
    foreach ($id in $Row.Status.Keys) {
        switch ($Row.Status[$id]) {
            'behind'  { $behind += (Get-ShortName $id) }
            'missing' { $missing += (Get-ShortName $id) }
            'split'   { $split += (Get-ShortName $id) }
        }
    }
    $parts = @()
    if ($split.Count) { $parts += "Continued separately in $(Join-Names ($split | Sort-Object))" }
    if ($behind.Count) { $parts += "Out of date in $(Join-Names ($behind | Sort-Object))" }
    if ($Row.Dismissed) { $out += $missing; $missing = @() }
    if ($missing.Count -gt 2) { $parts += "Not in $($missing.Count) accounts" }
    elseif ($missing.Count) { $parts += "Not in $(Join-Names ($missing | Sort-Object))" }
    if ($out.Count) { $parts += "Stays out of $(Join-Names @($out | Sort-Object)), $(if ($Row.Dismissed) { 'dismissed' } else { 'deleted there' })" }
    return ($parts -join "  $Dot  ")
}

function Update-Home {
    $s = $script:State
    $ui.UndoCard.Visibility = $(if ($(if ($s) { $s.CanUndo } else { Test-CanUndoSync })) { 'Visible' } else { 'Collapsed' })
    $ui.SyncProgress.Visibility = $(if ($s -and -not $script:Crossing) { 'Collapsed' } else { 'Visible' })
    if (-not $s) { return }
    $nd = @($s.Rows | Where-Object { Test-DeletedSomewhere $_ }).Count
    $ui.DeletedCard.Visibility = $(if ($nd) { 'Visible' } else { 'Collapsed' })
    $ui.DeletedTitle.Text = $(if ($nd -eq 1) { '1 chat was deleted in one account but is still in another' } else { "$nd chats were deleted in one account but are still in another" })
    $n = @($s.Rows | Where-Object { Test-Differs $_ }).Count
    $total = @($s.Rows).Count
    if ($n -gt 0) {
        $ui.SyncIcon.Text = [string][char]0xE895
        Set-Paint $ui.SyncIcon 'Foreground' 'Text'
        $ui.SyncTitle.Text = $(if ($n -eq 1) { '1 chat is different between accounts' } else { "$n chats are different between accounts" })
        $ui.SyncText.Text = 'Every account gets every chat and message. Nothing is deleted.'
        $ui.SyncSplit.Visibility = 'Visible'; $ui.CheckBtn.Visibility = 'Collapsed'
    } else {
        $ui.SyncIcon.Text = [string][char]0xE930
        Set-Paint $ui.SyncIcon 'Foreground' 'Good'
        $ui.SyncTitle.Text = 'Every account has the same chats'
        $ui.SyncText.Text = "$(Format-Count $total 'chat' 'chats'), all up to date. Checked at $((Get-Date).ToString('HH:mm'))."
        $ui.SyncSplit.Visibility = 'Collapsed'; $ui.CheckBtn.Visibility = 'Visible'
    }
    # Split chats that can't be joined: don't claim they're the same everywhere.
    $stuck = @($s.Rows | Where-Object { $_.Status.Values -contains 'stuck' }).Count
    if (($stuck -or $nd -or @($s.Rows | Where-Object { Test-KeptOut $_ }).Count) -and $n -eq 0) { $ui.SyncTitle.Text = 'Everything that can be synced is synced' }
    if ($stuck) {
        $ui.SyncText.Text += " $(Format-Count $stuck 'chat' 'chats') went on separately in two accounts and can't be joined; each account keeps its own messages."
    }
}

# --- Sync specific chats page ---
function Update-SyncPage {
    $order = Get-AccountOrder; $made = @{}; $same = @{}
    $rows = @(foreach ($r in $script:State.Rows) {
        if (-not (Test-Differs $r)) { continue }
        # Many chats differ in the same way, so that is put into words and avatars once.
        $k = @([bool]$r.Dismissed; foreach ($id in $order) { $r.Status[$id]; $r.DeletedAt.Contains($id) }) -join ' '
        $how = $same[$k]
        if (-not $how) {
            $who = Get-Presence $r $order $made
            # Syncing leaves a chat out of the account it was deleted in, and a dismissed one out of all that don't have it.
            if ($who) { for ($i = 0; $i -lt $who.Count; $i++) { if ($r.Status[$order[$i]] -eq 'deleted' -or ($r.Dismissed -and $r.Status[$order[$i]] -eq 'missing')) { $who[$i] = $who[$i].PSObject.Copy(); $who[$i].Stay = $true } } }
            $tip = Get-ChatDetail $r
            $how = $same[$k] = @{ Who = $who; Tip = $tip; Text = $(if (-not $who) { $tip } elseif ($r.Status.Values -contains 'split') { 'Continued separately' }) }      # the avatars show the rest
        }
        $detail = @((Format-When $r.Progress), $how.Text | Where-Object { $_ }) -join "  $Dot  "
        [pscustomobject]@{ Key = $r.Key; Ticked = $false; Title = $r.Title; Detail = $detail; Tip = (@([string]$r.Folder, $how.Tip | Where-Object { $_ }) -join "`n"); Folder = $null; Start = $false; End = $false; Last = $false; When = ''; Who = $how.Who; First = $false; Row = $r }
    })
    $script:Lists.Sync.Rows = ConvertTo-ChatRows $rows
    $ui.SyncEmpty.Visibility = $(if ($rows.Count -eq 0) { 'Visible' } else { 'Collapsed' })
    foreach ($el in $ui.SyncTools, $ui.SyncBar) { $el.Visibility = $(if ($rows.Count) { 'Visible' } else { 'Collapsed' }) }
    Clear-Filter 'Sync'
}

# --- Chats to tick, on the sync page and the copy page ---
$ChatSorts = [ordered]@{ new = 'Newest first'; old = 'Oldest first'; name = 'Name' }
# How a chat is in the account it can be copied to.
$CopyKinds = [ordered]@{ '' = 'All chats'; missing = 'Not there yet'; behind = 'Newer messages'; split = 'Split chats' }
function Get-ListPage($El) { return $El.Name.Substring(0, 4) }      # Sync or Copy: what the names of the page's parts start with

# Puts chats from the same folder together on a card, and sorts both the folders and their
# chats. $Rows come newest first.
function Group-Chats([string]$Page, $Rows) {
    $list = @($Rows)
    if ($script:ChatSort -eq 'old') { [Array]::Reverse($list) }
    elseif ($script:ChatSort -eq 'name') { $list = @($list | Sort-Object { $_.Title }) }
    $groups = [ordered]@{}
    foreach ($r in $list) {
        $k = ([string]$r.Row.Folder).TrimEnd('\', '/').ToLowerInvariant()
        if (-not $groups.Contains($k)) { $groups[$k] = New-Object System.Collections.Generic.List[object] }
        $groups[$k].Add($r)
    }
    $keys = @($groups.Keys)
    if ($script:ChatSort -eq 'name') { $keys = @($keys | Sort-Object { ($_ -split '[\\/]')[-1] }, { $_ }) }
    $folders = @(foreach ($k in @($keys | Where-Object { $_ }) + @($keys | Where-Object { -not $_ })) {      # those without a folder come last
        $f = New-Object System.Dynamic.ExpandoObject      # its box hears when All changes
        $f.Full = $(if ($k) { [string]$groups[$k][0].Row.Folder } else { 'No folder' })
        $f.Path = Format-Folder $f.Full; $f.Name = "All chats in $($f.Full)"; $f.All = $false; $f.Rows = $groups[$k].ToArray()
        , $f      # or it would come apart
    })
    $script:Lists[$Page].Folders = $folders
    foreach ($f in $folders) {
        foreach ($r in $f.Rows) { $r.Folder = $f; $r.Start = $r.End = $r.Last = $false }
        $f.Rows[0].Start = $true; $f.Rows[-1].End = $true
        $f.Rows
    }
    if ($folders.Count) { $folders[-1].Rows[-1].Last = $true }
}

# Shows the chats that have every word of the search in their title or folder, and that the filter
# leaves. A tick stays while its chat isn't shown, so several can be looked up in turn.
function Update-Filter([string]$Page) {
    $l = $script:Lists[$Page]; $only = $l.Only; $sync = $Page -eq 'Sync'
    $words = @($ui["${Page}Find"].Text -split '\s+' | Where-Object { $_ })
    $shown = @(foreach ($r in $l.Rows) {
        if ($only -and $sync -and $r.Row.Status[$only] -notin 'ok', 'behind', 'split', 'stuck') { continue }
        if ($only -and -not $sync -and ($r.Row.Status[$script:CopyTo] -replace 'deleted', 'missing') -ne $only) { continue }
        $has = $true; $in = "$($r.Title)`n$($r.Row.Folder)"
        foreach ($w in $words) { if ($in.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $has = $false; break } }
        if ($has) { $r }
    })
    $shown = @(Group-Chats $Page $shown)
    if ($ChatRow) { $shown = $shown -as $ChatRow.MakeArrayType() }
    $l.Shown = $shown
    $list = $ui["${Page}List"]
    $list.ItemsSource = $shown
    if ([System.Windows.Media.VisualTreeHelper]::GetChildrenCount($list)) { [System.Windows.Media.VisualTreeHelper]::GetChild($list, 0).ScrollToTop() }
    $name = $(if (-not $sync) { $CopyKinds[$only] } elseif ($only) { Get-ShortName $only } else { 'All accounts' })
    $ui["${Page}OnlyName"].Text = $name
    [System.Windows.Automation.AutomationProperties]::SetName($ui["${Page}Only"], $(if ($sync) { "Show chats of: $name" } else { "Show: $name" }))
    [System.Windows.Automation.AutomationProperties]::SetName($ui["${Page}Sort"], "Sort: $($ChatSorts[$script:ChatSort])")
    $typed = [bool]$ui["${Page}Find"].Text
    $ui["${Page}FindHint"].Visibility = $(if ($typed) { 'Collapsed' } else { 'Visible' })
    $ui["${Page}FindClear"].Visibility = $(if ($typed) { 'Visible' } else { 'Collapsed' })
    $ui["${Page}ListCard"].Visibility = $(if ($shown.Count) { 'Visible' } else { 'Collapsed' })
    $ui["${Page}None"].Visibility = $(if ($l.Rows.Count -and -not $shown.Count) { 'Visible' } else { 'Collapsed' })
    $ui["${Page}NoneText"].Text = $(
        if (-not $only) { 'No chat has that in its title or folder.' }
        elseif (-not $sync) { $(if ($words) { 'None of these has that in its title or folder.' } else { 'There are none of these to copy.' }) }
        elseif ($words) { "$name has no chat with that in its title or folder." }
        else { "$name has none of the chats that can be synced." })
    Update-Ticked $Page
}
function Clear-Filter([string]$Page) { $script:Lists[$Page].Only = ''; $ui["${Page}Find"].Text = ''; Update-Filter $Page }
function Set-SyncOnly([string]$Id) { $script:Lists.Sync.Only = $Id; Update-Filter 'Sync' }
function Set-CopyOnly([string]$Kind) { $script:Lists.Copy.Only = $Kind; Update-Filter 'Copy' }
function Set-ChatSort([string]$By) { $script:ChatSort = $By; Update-Filter $(if ($ui.CopyPage.Visibility -eq 'Visible') { 'Copy' } else { 'Sync' }) }
# A menu of $Choices, with $Now ticked.
function New-ChoiceMenu($Choices, [string]$Action, [string]$Now) {
    $menu = New-Menu
    foreach ($k in $Choices.Keys) { [void]$menu.Items.Add((New-MenuEntry $Choices[$k] $Action $k -Icon $(if ($k -eq $Now) { [string][char]0xE73E } else { ' ' }))) }
    return $menu
}
function New-SortMenu {
    $menu = New-ChoiceMenu $ChatSorts 'Set-ChatSort' $script:ChatSort
    $menu.Width = 180
    $menu.HorizontalOffset += $ui.SyncSort.Width + 10 - $menu.Width      # ends where the button does
    return $menu
}

# The box above a list: ticked for all, a dash for some.
function Get-BoxState([int]$Ticked, [int]$Of) { if ($Ticked -eq 0) { $false } elseif ($Ticked -eq $Of) { $true } else { $null } }

# After ticks changed: the boxes for many chats, the numbers and the button.
function Update-Ticked([string]$Page) {
    $l = $script:Lists[$Page]
    foreach ($f in $l.Folders) {
        $on = 0; foreach ($r in $f.Rows) { if ($r.Ticked) { $on++ } }
        $all = Get-BoxState $on $f.Rows.Count
        if ($f.All -ne $all) { $f.All = $all }
    }
    $here = @($l.Shown | Where-Object { $_.Ticked }).Count
    $n = @($l.Rows | Where-Object { $_.Ticked }).Count
    $all = $l.Rows.Count
    $ui["${Page}SelectAll"].IsChecked = Get-BoxState $here $l.Shown.Count
    $ui["${Page}Count"].Text = $(if ($n) { "$n of $all selected" } elseif ($l.Shown.Count -ne $all) { "$($l.Shown.Count) of $all chats" } else { Format-Count $all 'chat' 'chats' })
    $ui["${Page}Go"].Content = $(if ($n) { "$Page $(Format-Count $n 'chat' 'chats')" } else { $Page })
    $ui["${Page}Go"].IsEnabled = ($n -gt 0)
    $ui["${Page}Note"].Text = $(
        if ($n -gt $here) { "Includes $(Format-Count ($n - $here) 'chat' 'chats') not shown right now. You can undo it." }
        elseif (-not $n) { "Tick the chats to $($Page.ToLowerInvariant())." }
        elseif ($Page -eq 'Copy') { "Only $(Get-ShortName $script:CopyTo) changes, and you can undo it." }
        else { 'Nothing is deleted, and you can undo it.' })
}
# --- Deleted-in-some-accounts page ---
function Update-DeletedPage {
    $order = Get-AccountOrder; $made = @{}
    $open = @($script:State.Rows | Where-Object { Test-DeletedSomewhere $_ }); $kept = @($script:State.Rows | Where-Object { Test-KeptOut $_ })
    $rows = @(foreach ($part in $open, $kept) {
        for ($i = 0; $i -lt $part.Count; $i++) {
            $r = $part[$i]
            [pscustomobject]@{ Key = $r.Key; Ticked = $false; Title = $r.Title; Detail = (Get-DeletedDetail $r); Tip = ''; When = ''; Who = (Get-Presence $r $order $made); First = ($i -eq 0); End = ($i -eq $part.Count - 1); Last = $false
                Start = ($i -eq 0 -and [bool]$r.Dismissed); Dismissed = [bool]$r.Dismissed; Row = $r }
        }
    })
    if ($rows.Count) { $rows[-1].Last = $true }
    $ui.DeletedList.ItemsSource = ConvertTo-ChatRows $rows
    $ui.DeletedEmpty.Visibility = $(if ($rows.Count -eq 0) { 'Visible' } else { 'Collapsed' })
    $ui.DeletedList.Visibility = $(if ($rows.Count) { 'Visible' } else { 'Collapsed' })
    $ui.DeletedB.Template = $script:Win.FindResource($(if ($open.Count) { 'NoBubble' } else { 'Bubble' }))
}
function Open-DeletedPage { if ($script:State) { Update-DeletedPage; Show-Page 'deleted' } }

# Keeps a chat only where it is. Nothing of Claude's changes, so it can stay open. -Keys: chosen with the keyboard.
function Invoke-Dismiss($Item, [switch]$Keys) {
    $list = $ui.DeletedList; $at = @($list.ItemsSource).IndexOf($Item)
    try { Set-ChatDismissed $Item.Key $true } catch { Show-Error "Couldn't save that" $_.Exception.Message; return }
    $Item.Row | Add-Member -NotePropertyName Dismissed -NotePropertyValue $true -Force
    Update-DeletedPage
    Update-Home
    if ($Keys) {      # on to the chat that took its place
        $list.UpdateLayout(); $next = $list.ItemContainerGenerator.ContainerFromIndex([Math]::Min($at, $list.Items.Count - 1))
        if ($next) { [void]$next.MoveFocus((New-Object System.Windows.Input.TraversalRequest 'First')) }
    }
}

function Invoke-DeletedChoice($Item, [string]$Choice) {
    $r = $Item.Row
    $title = $Item.Title
    if ($title.Length -gt 48) { $title = $title.Substring(0, 46) + '...' }
    $deletedIn = Join-Names @($r.DeletedAt.Keys | ForEach-Object { Get-ShortName $_ } | Sort-Object)
    $stillIn = Join-Names @($r.Status.Keys | Where-Object { $r.Status[$_] -in 'ok', 'behind', 'split', 'stuck' } | ForEach-Object { Get-ShortName $_ } | Sort-Object)
    $decide = @{ $Item.Key = $Choice }
    if ($Choice -eq 'restore') {
        $text = $(if ($deletedIn) { "It goes back into $deletedIn, with every message, and into any other account that doesn't have it." } else { "It goes into every account that doesn't have it, with every message." })
        Start-Sync $null $null @($Item.Key) "Bring back `"$title`"?" $text 'Bring back' -Decide $decide -Back 'deleted'
    } else {
        Start-Sync $null $null @($Item.Key) "Delete `"$title`" everywhere?" `
            "It comes off the chat list in $stillIn too, the same as deleting it in Claude. Its conversation file stays on this PC, and Undo last sync can bring it back." `
            'Delete everywhere' -Decide $decide -Danger -Back 'deleted' -KeepOpen:(-not (Test-ChatInOpenAccount $Item.Key))
    }
}

# --- Copy page ---
# An account as the copy page's card shows it, and smaller in its menus.
$SideFace = @"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <Border Style="{DynamicResource Avatar}" Tag="{Binding Color}" Width="36" Height="36" CornerRadius="18">
    <Grid>
      <TextBlock Style="{DynamicResource Letter}" FontSize="16" Text="{Binding Letter}"/>
      <Path Style="{DynamicResource LookIcon}" Data="{Binding Glyph}"/>
    </Grid>
  </Border>
  <StackPanel Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Center">
    <TextBlock Text="{Binding Side}" FontSize="12" Foreground="{DynamicResource Dim}"/>
    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
  </StackPanel>
</Grid>
"@
$PickFace = @"
<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Orientation="Horizontal">
  <Border Style="{DynamicResource Avatar}" Tag="{Binding Color}" Width="24" Height="24" CornerRadius="12">
    <Grid>
      <TextBlock Style="{DynamicResource Letter}" FontSize="12" Text="{Binding Letter}"/>
      <Path Style="{DynamicResource LookIcon}" Data="{Binding Glyph}"><Path.LayoutTransform><ScaleTransform ScaleX="0.7" ScaleY="0.7"/></Path.LayoutTransform></Path>
    </Grid>
  </Border>
  <TextBlock Text="{Binding Name}" Margin="12,0,0,0" VerticalAlignment="Center" MaxWidth="260" TextTrimming="CharacterEllipsis"/>
</StackPanel>
"@
$ui.FromFace.Content = [Windows.Markup.XamlReader]::Parse($SideFace)
$ui.ToFace.Content = [Windows.Markup.XamlReader]::Parse($SideFace)

function Select-CopyFrom([string]$Id) { Set-CopyPick 'from' $Id }
function Select-CopyTo([string]$Id) { Set-CopyPick 'to' $Id }
# The accounts to choose from, with $Now ticked. -All: "All accounts" comes first, as ''.
function New-PickMenu([string]$Action, [string]$Now, [switch]$All) {
    $menu = New-Menu
    foreach ($n in 'Avatar', 'Letter', 'LookIcon') { $menu.Resources[$n] = $script:Win.FindResource($n) }
    foreach ($id in @($(if ($All) { '' })) + (Get-AccountOrder)) {
        $face = $(if ($id) { Get-Face $id } else { [pscustomobject]@{ Name = 'All accounts'; Color = 'gray'; Letter = ''; Glyph = $IconShapes.people } })
        $mi = New-MenuEntry $face.Name $Action $id
        $mi.Style = $script:Win.FindResource('PickEntry')
        $mi.Header = [Windows.Markup.XamlReader]::Parse($PickFace); $mi.Header.DataContext = $face
        [System.Windows.Automation.AutomationProperties]::SetName($mi, $face.Name)
        $mi.IsChecked = ($id -eq $Now)
        [void]$menu.Items.Add($mi)
    }
    return $menu
}
# For one half of the copy page's card, and for the filters above the chats.
function New-SideMenu([string]$Side) {
    if ($Side -eq 'filter') { return (New-PickMenu 'Set-SyncOnly' $script:Lists.Sync.Only -All) }
    if ($Side -eq 'kind') { return (New-ChoiceMenu $CopyKinds 'Set-CopyOnly' $script:Lists.Copy.Only) }
    if ($Side -eq 'from') { return (New-PickMenu 'Select-CopyFrom' $script:CopyFrom) }
    return (New-PickMenu 'Select-CopyTo' $script:CopyTo)
}
function Show-SideMenu($Btn, [string]$Side) {
    if (Test-MenuJustClosed $Btn) { return }
    $menu = New-SideMenu $Side
    $menu.MinWidth = $Btn.ActualWidth + 10      # as wide as what it belongs to, and its shadow
    Open-Menu $menu $Btn
}

function Set-CopyPick([string]$Side, [string]$Id) {
    $was = "$script:CopyFrom $script:CopyTo"
    # Picking the account that's on the other side swaps the two.
    if ($Side -eq 'from') {
        if ($Id -eq $script:CopyTo) { $script:CopyTo = $script:CopyFrom }
        $script:CopyFrom = $Id
    } else {
        if ($Id -eq $script:CopyFrom) { $script:CopyFrom = $script:CopyTo }
        $script:CopyTo = $Id
    }
    if ($was -eq "$script:CopyFrom $script:CopyTo") { return }
    $swapped = ($was -eq "$script:CopyTo $script:CopyFrom"); $from = $was.Split(' ')[0] -ne $script:CopyFrom
    Update-CopyPage
    # What changed glides in: both sides when they trade places, each from the other.
    if ($from) { Start-SlideIn $ui.FromFace $(if ($swapped) { 40 } else { 0 }) $(if ($swapped) { 0 } else { 8 }) }
    if ($swapped -or -not $from) { Start-SlideIn $ui.ToFace $(if ($swapped) { -40 } else { 0 }) $(if ($swapped) { 0 } else { 8 }) }
    if ($swapped -and $script:Motion) {
        $turn = New-Anim 180 260 0; $turn.FillBehavior = 'Stop'      # it looks the same turned over
        $ui.SwapTurn.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $turn)
    }
    foreach ($el in $ui.CopyListCard, $ui.CopyNone, $ui.CopyEmpty) { if ($el.Visibility -eq 'Visible') { Start-SlideIn $el 0 8 } }
    Start-Arrive $ui.CopyBubble -66 22 0 600
}

function Open-CopyPage {
    $ids = @($script:State.Accounts | ForEach-Object { $_.Id })
    if ($ids.Count -lt 2) { Show-Error 'Only one account so far' 'Copying needs two accounts with Code-tab chats. Add another account first.'; return }
    if (-not $script:CopyFrom -or $script:CopyFrom -notin $ids) { $script:CopyFrom = $(if ($script:LastSignedIn -in $ids) { $script:LastSignedIn } else { $ids[0] }) }
    if (-not $script:CopyTo -or $script:CopyTo -notin $ids -or $script:CopyTo -eq $script:CopyFrom) {
        $script:CopyTo = @($ids | Where-Object { $_ -ne $script:CopyFrom } | Sort-Object @{ Expression = { -not (Get-Name $_) } })[0]
    }
    $script:Lists.Copy.Only = ''; $ui.CopyFind.Text = ''
    Update-CopyPage
    Show-Page 'copy'
}

function Update-CopyPage {
    foreach ($side in 'From', 'To') {
        $face = Get-Face (Get-Variable "Copy$side" -Scope Script -ValueOnly)
        $ui["${side}Face"].Content.DataContext = $face | Add-Member -NotePropertyName Side -NotePropertyValue $side -PassThru
        [System.Windows.Automation.AutomationProperties]::SetName($ui["${side}Btn"], "$side $($face.Name)")
    }
    Update-CopyList
}

function Update-CopyList {
    $from = $script:CopyFrom; $to = $script:CopyTo; $toName = Get-ShortName $to
    $rows = @(if ($from -and $to -and $from -ne $to) {
        foreach ($r in $script:State.Rows) {
            $sf = $r.Status[$from]; $st = $r.Status[$to]
            if (-not $sf -or $sf -in 'missing', 'gone', 'deleted') { continue }
            if ($st -notin 'missing', 'behind', 'split' -and -not ($st -eq 'deleted' -and $r.Dismissed)) { continue }
            # Both behind a third account: copying only helps if From got further.
            if ($st -eq 'behind' -and $sf -eq 'behind' -and $r.Reach) {
                $rf = $r.Reach[$from]; $rt = $r.Reach[$to]
                if ($rf -and $rt -and ($rf.Leaf -eq $rt.Leaf -or $rf.Progress -le $rt.Progress)) { continue }
            }
            $detail = switch ($st) {
                'missing' { "Not in $toName$(if ($r.Dismissed) { ', dismissed' } else { ' yet' })" }
                'deleted' { "Not in $toName, dismissed" }
                'behind'  { "Has newer messages than in $toName" }
                'split'   { 'Continued separately in both; copying joins them' }
            }
            [pscustomobject]@{ Key = $r.Key; Ticked = $false; Title = $r.Title; Detail = $detail; Tip = (@([string]$r.Folder, $detail | Where-Object { $_ }) -join "`n"); Folder = $null; Start = $false; End = $false; Last = $false; When = (Format-When $r.Progress); Who = $null; First = $false; Row = $r }
        }
    })
    $script:Lists.Copy.Rows = ConvertTo-ChatRows $rows
    $ui.CopyEmptyTitle.Text = "$toName is up to date"
    $ui.CopyEmptyText.Text = "It already has every chat from $(Get-ShortName $from)."
    $ui.CopyEmpty.Visibility = $(if ($rows.Count) { 'Collapsed' } else { 'Visible' })
    foreach ($el in $ui.CopyTools, $ui.CopyBar) { $el.Visibility = $(if ($rows.Count) { 'Visible' } else { 'Collapsed' }) }
    Update-Filter 'Copy'
}
function Set-AllTicked($Rows, $List) {
    $all = (@($Rows | Where-Object { $_.Ticked }).Count -eq @($Rows).Count)
    foreach ($r in $Rows) { $r.Ticked = -not $all }
    Update-Ticks $List
}

# ---------------------------------------------------------------------------
# Claude Desktop state
# ---------------------------------------------------------------------------
function Update-ClaudeState([switch]$Force) {
    $running = Test-ClaudeDesktopRunning
    $signedIn = $script:LastSignedIn
    try {
        $changed = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $script:AppDir 'config.json'))
        if ($Force -or $changed -ne $script:ConfigChanged) { $signedIn = Get-SignedInAccountId; $script:ConfigChanged = $changed }
    } catch { }
    if ($running -or ($script:OpeningUntil -and (Get-Date) -gt $script:OpeningUntil)) {
        if ($script:OpeningUntil) { $Force = $true }
        $script:OpeningUntil = $null
    }
    if (-not $Force -and $running -eq $script:LastRunning -and $signedIn -eq $script:LastSignedIn) { return }
    $script:LastRunning = $running
    $ui.ClaudeBtn.IsEnabled = -not $script:OpeningUntil
    if ($running) {
        Set-Paint $ui.ClaudeDot 'Fill' 'Good'
        $ui.ClaudeState.Text = 'Claude is open'
        $ui.ClaudeBtn.Content = 'Quit Claude'
    } elseif ($script:OpeningUntil) {
        Set-Paint $ui.ClaudeDot 'Fill' 'Amber'
        $ui.ClaudeState.Text = 'Opening Claude...'
        $ui.ClaudeBtn.Content = 'Open Claude'
    } else {
        Set-Paint $ui.ClaudeDot 'Fill' 'Edge'
        $ui.ClaudeState.Text = 'Claude is closed'
        $ui.ClaudeBtn.Content = 'Open Claude'
    }
    if ($signedIn -ne $script:LastSignedIn) { Update-Accounts }
}

# Claude was just started: the footer says so until it shows up (at most 20 s).
function Set-Opening {
    $script:OpeningUntil = (Get-Date).AddSeconds(20)
    Update-ClaudeState -Force
    Update-Pace
}

# Waits up to $Seconds for Claude to close. The window keeps running (and
# animating) meanwhile: a timer checks every 300 ms; nothing sleeps.
function Wait-ClaudeExit([int]$Seconds) {
    if (-not (Test-ClaudeDesktopRunning)) { return $true }
    $script:WaitUntil = (Get-Date).AddSeconds($Seconds)
    $script:WaitClosed = $false
    $script:WaitFrame = New-Object System.Windows.Threading.DispatcherFrame
    $tm = New-Object System.Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(300)
    $tm.Add_Tick({
        if (-not (Test-ClaudeDesktopRunning)) { $script:WaitClosed = $true; $script:WaitFrame.Continue = $false }
        elseif ((Get-Date) -ge $script:WaitUntil) { $script:WaitFrame.Continue = $false }
    })
    $tm.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($script:WaitFrame)
    $tm.Stop()
    return $script:WaitClosed
}

# Closes Claude Desktop if it's open (the caller has already asked). $true once closed.
function Close-Claude {
    if (-not (Test-ClaudeDesktopRunning)) { return $true }
    Set-Busy 'Closing Claude' 'Waiting for Claude to close...'
    Request-ClaudeClose
    $closed = Wait-ClaudeExit 4
    if (-not $closed) {
        # Claude often stays running in the system tray after its window
        # closes. You've already said to go ahead, so end it now. Chats are
        # saved as they're written, so nothing is lost.
        $ui.BusyText.Text = 'Ending Claude...'
        Stop-ClaudeDesktop
        $closed = Wait-ClaudeExit 6
    }
    Clear-Busy
    Update-ClaudeState -Force
    if (-not $closed) { Show-Error "Claude didn't close" 'Quit it from its icon in the system tray (right-click, Quit), then try again. If that doesn''t help, it may be running as administrator: end it in Task Manager.' }
    return $closed
}

# Confirms an action (adding a note when Claude has to close), then closes
# Claude if it's open. $true when it's fine to go ahead. $KeepOpen: this doesn't
# touch anything Claude is using, so it can stay open.
function Confirm-Action([string]$Title, [string]$Text, [string]$Primary, [switch]$Danger, [switch]$KeepOpen) {
    $running = (Test-ClaudeDesktopRunning) -and -not $KeepOpen
    if ($running) { $Text = ($Text + "`n`nClaude will close while this happens, so it can't overwrite the change, and open again afterwards. If a chat is still working, let it finish first.").Trim() }
    if ($running -or $Text) {
        $ans = Show-Dialog -Title $Title -Text $Text -Primary $Primary -Secondary 'Cancel' -Danger:$Danger
        if (-not $ans.Ok) { return $false }
    }
    return ($KeepOpen -or (Close-Claude))
}

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------
function Format-SyncResult($r) {
    if (-not $r) { return 'Nothing needed changing.' }
    $parts = @()
    if ($r.Joined) { $parts += "joined $(Format-Count $r.Joined 'split chat' 'split chats')" }
    if ($r.Updated) { $parts += "brought $(Format-Count $r.Updated 'chat' 'chats') up to date" }
    if ($r.ChatsBack) { $parts = @("brought back $(Format-Count $r.ChatsBack 'deleted chat' 'deleted chats')") }
    if ($r.ChatsDeleted) { $parts += "deleted $(Format-Count $r.ChatsDeleted 'chat' 'chats') everywhere" }
    if ($r.Added -and -not $r.ChatsBack) { $parts += "added $(Format-Count $r.Added 'chat' 'chats')" }
    $failed = ''
    if ($r.Failed) { $failed = " $(Format-Count $r.Failed 'chat' 'chats') couldn't be synced and $(if ($r.Failed -eq 1) { 'was' } else { 'were' }) left as $(if ($r.Failed -eq 1) { 'it was' } else { 'they were' }); no messages are missing." }
    if ($parts.Count -eq 0) { return $(if ($failed) { $failed.Trim() } else { 'Nothing needed changing.' }) }
    $s = Join-Names $parts
    return ($s.Substring(0, 1).ToUpper() + $s.Substring(1) + '.' + $failed)
}

# About chats a sync didn't put back in the account that deleted them.
function Format-Held([int]$N) {
    if ($N -eq 1) { return " 1 chat wasn't put back in the account where it was deleted. To change that, use Review." }
    return " $N chats weren't put back in the accounts where they were deleted. To change that, use Review."
}

# After the first check, what was found out fades in while the placeholders fade out.
# Both at once: with a moment of nothing in between, the window would seem to blink.
function Start-Crossing($Was) {
    $ui.AccountList.UpdateLayout()
    $old = @($ui.SyncProgress, $ui.SyncWas); $new = @($ui.SyncTitle, $ui.SyncText, $ui.SyncSplit, $ui.CheckBtn)
    $ui.WasTitle.Text = $Was[0]; $ui.WasText.Text = $Was[1]; $ui.SyncWas.Visibility = 'Visible'
    if ($ui.SyncIcon.Text -ne $Was[2]) { $new += $ui.SyncIcon }
    foreach ($i in $ui.AccountList.ItemsSource) {
        $row = $ui.AccountList.ItemContainerGenerator.ContainerFromItem($i)
        if ($row) { $new += $row.ContentTemplate.FindName('Sub', $row); $old += $row.ContentTemplate.FindName('Skel', $row) }
    }
    if ($ui.DeletedCard.Visibility -eq 'Visible') {      # makes room for itself
        $ui.DeletedCard.UpdateLayout(); $new += $ui.DeletedCard
        $grow = New-Anim $ui.DeletedCard.ActualHeight 280 0; $grow.FillBehavior = 'Stop'
        $ui.DeletedCard.BeginAnimation([System.Windows.FrameworkElement]::MaxHeightProperty, $grow)
    }
    foreach ($el in $new) { if ($el) { $in = New-Anim 1 280 0; $in.EasingFunction.EasingMode = 'EaseInOut'; $el.BeginAnimation($OpacityProp, $in) } }
    $script:CrossingOld = @($old | Where-Object { $_ })
    $end = New-Anim 0 220 1; $end.EasingFunction.EasingMode = 'EaseInOut'
    $end.Add_Completed({
        $script:Crossing = $false
        $ui.SyncWas.Visibility = 'Collapsed'; $ui.SyncProgress.Visibility = $(if ($script:State) { 'Collapsed' } else { 'Visible' })
        foreach ($i in $ui.AccountList.ItemsSource) { if ($script:State) { $i.SkelVis = 'Collapsed' } }
        foreach ($el in $script:CrossingOld) { $el.BeginAnimation($OpacityProp, $null) }
    })
    foreach ($el in $script:CrossingOld) { if ($el -ne $script:CrossingOld[-1]) { $o = New-Anim 0 220 1; $o.EasingFunction.EasingMode = 'EaseInOut'; $el.BeginAnimation($OpacityProp, $o) } }
    $script:CrossingOld[-1].BeginAnimation($OpacityProp, $end)
}

function Invoke-Refresh([switch]$Quiet) {
    if (-not $script:Job) { $script:RefreshQuiet = [bool]$Quiet }
    elseif (-not $Quiet) { $script:RefreshQuiet = $false }
    if (-not $script:State) {
        $ui.SyncTitle.Text = 'Checking your chats'
        $ui.SyncProgress.Visibility = 'Visible'
        $ui.CheckBtn.Visibility = 'Collapsed'
    }
    Start-Work 'Checking chats' $JobLoad $null {
        param($result, $err)
        if ($err) {
            if (-not $script:State) {
                $ui.SyncTitle.Text = "Couldn't check your chats"
                $ui.SyncText.Text = $err
                $ui.SyncProgress.Visibility = 'Collapsed'
                $ui.CheckBtn.Visibility = 'Visible'
            }
            $script:CopyNext = $false
            if (-not $script:RefreshQuiet) { Show-Error "Couldn't read your chats" $err }
            return
        }
        $script:LastCheck = Get-Date
        $script:Crossing = (-not $script:State) -and $script:Motion
        $was = $ui.SyncTitle.Text, $ui.SyncText.Text, $ui.SyncIcon.Text
        $script:State = $result
        $dismissed = Read-DismissedChats
        foreach ($r in $result.Rows) { $r | Add-Member -NotePropertyName Dismissed -NotePropertyValue $dismissed.Contains($r.Key) -Force }
        $script:Names = Read-AccountNames
        Update-Accounts
        Update-Home
        if ($script:Crossing) { Start-Crossing $was }
        $known = (Get-KnownAccountIds).ToArray()
        if (($known -join ',') -ne ($script:Settings.Known -join ',')) { $script:Settings.Known = $known; try { Save-AppSettings $script:Settings } catch { } }
        # Back to the review page while there's still something to decide there.
        $back = $script:ReturnTo; $script:ReturnTo = $null
        if ($back -eq 'deleted' -and @($result.Rows | Where-Object { Test-DeletedSomewhere $_ }).Count) {
            Update-DeletedPage; Show-Page 'deleted'
        } elseif ($script:CopyNext -and $ui.HomePage.Visibility -eq 'Visible' -and $ui.DialogLayer.Visibility -ne 'Visible') { Open-CopyPage }
        $script:CopyNext = $false
    } -Quiet:$Quiet
}

# Sync or copy. $From/$To: an account id, or $null for all. $Keys: chat keys, or $null for all.
# $Decide: chat key -> 'restore' or 'delete', for chats deleted in some accounts, or 'copy' for dismissed ones.
function Start-Sync($From, $To, $Keys, [string]$Title, [string]$Text, [string]$Primary, [hashtable]$Decide, [switch]$Danger, [string]$Back, [switch]$KeepOpen) {
    if (Test-Working) { return }
    $wasRunning = (Test-ClaudeDesktopRunning) -and -not $KeepOpen      # opened again afterwards
    if (-not (Confirm-Action $Title $Text $Primary -Danger:$Danger -KeepOpen:$KeepOpen)) { return }
    $arg = [pscustomobject]@{ From = $From; To = $To; Keys = $Keys; Reopen = $wasRunning; Decide = $Decide }
    $script:ReturnTo = $Back
    $script:WasRunning = $wasRunning
    $script:Restoring = @(if ($Decide) { $Decide.Keys | Where-Object { $Decide[$_] -eq 'restore' } })
    Start-Work $Title.TrimEnd('?') $JobSync $arg {
        param($result, $err)
        if (-not $err -and -not $result.Failed) { foreach ($k in $script:Restoring) { try { Set-ChatDismissed $k $false } catch { } } }      # it's everywhere again
        Show-Page 'home'
        if ($script:WasRunning) { Set-Opening }
        if ($err) { Show-Info "Stopped: $err" 'warning'; Invoke-Refresh; return }
        $msg = Format-SyncResult $result
        if ($result -and $result.HeldDeleted) { $msg += Format-Held $result.HeldDeleted }
        Show-Info $msg $(if ($result -and $result.Failed) { 'warning' } else { 'success' })
        Invoke-Refresh
    }
}

$ui.DeletedBtn.Add_Click({ Open-DeletedPage })
$ui.DeletedList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $btn = $e.OriginalSource
    if (-not ($btn -is [System.Windows.Controls.Button]) -or -not $btn.DataContext) { return }
    if ($btn.Tag -in 'restore', 'delete') { Invoke-DeletedChoice $btn.DataContext $btn.Tag }
    elseif ($btn.Tag -eq 'dismiss') { Invoke-Dismiss $btn.DataContext -Keys:$btn.IsKeyboardFocused }
})

$ui.SyncAllBtn.Add_Click({
    Start-Sync $null $null $null 'Sync all accounts?' 'Every account gets every chat, with every message. Nothing is deleted, and you can undo it.' 'Sync'
})
$ui.CheckBtn.Add_Click({ Invoke-Refresh })

function Open-SyncPage { if ($script:State) { Update-SyncPage; Show-Page 'sync' } }
$ui.SyncMoreBtn.Add_Click({
    if (Test-MenuJustClosed $ui.SyncMoreBtn) { return }
    $menu = New-Menu
    [void]$menu.Items.Add((New-MenuEntry 'Sync specific chats' 'Open-SyncPage' $null -Icon ([string][char]0xE762)))
    Open-Menu $menu $ui.SyncMoreBtn $ui.SyncSplit
})
foreach ($page in 'Sync', 'Copy') {
    $ui["${page}SelectAll"].Add_Click({ param($s, $e) $p = Get-ListPage $s; Set-AllTicked $script:Lists[$p].Shown $ui["${p}List"]; Update-Ticked $p })
    $ui["${page}Find"].Add_TextChanged({ param($s, $e) Update-Filter (Get-ListPage $s) })
    $ui["${page}FindClear"].Add_Click({ param($s, $e) $find = $ui["$(Get-ListPage $s)Find"]; $find.Text = ''; [void]$find.Focus() })
    $ui["${page}Sort"].Add_Click({ param($s, $e) if (-not (Test-MenuJustClosed $s)) { Open-Menu (New-SortMenu) $s } })
    $ui["${page}ShowAll"].Add_Click({ param($s, $e) $p = Get-ListPage $s; Clear-Filter $p; [void]$ui["${p}Find"].Focus() })
    $ui["${page}List"].AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
        param($s, $e)
        $box = $e.OriginalSource
        if ($box.Tag -eq 'folder') {
            $r = $box.DataContext; $keys = $box.IsKeyboardFocused
            Set-AllTicked $r.Folder.Rows $s
            if ($keys -and -not $ChatRow) {      # the list was drawn anew: back to the same box
                $s.UpdateLayout(); $at = $s.ItemContainerGenerator.ContainerFromItem($r)
                if ($at) { [void]$at.MoveFocus((New-Object System.Windows.Input.TraversalRequest 'First')) }
            }
        }
        Update-Ticked (Get-ListPage $s)
    })
}
$ui.SyncOnly.Add_Click({ Show-SideMenu $ui.SyncOnly 'filter' })
$ui.CopyOnly.Add_Click({ Show-SideMenu $ui.CopyOnly 'kind' })
$ui.SyncGo.Add_Click({
    $keys = @($script:Lists.Sync.Rows | Where-Object { $_.Ticked } | ForEach-Object { $_.Key })
    if ($keys.Count -eq 0) { return }
    Start-Sync $null $null $keys "Sync $(Format-Count $keys.Count 'chat' 'chats')" '' 'Sync'
})

# Clicked before the chats are known: it opens once they are.
$ui.OpenCopyPage.Add_Click({ if ($script:State) { Open-CopyPage } else { $script:CopyNext = $true; if (-not $script:Job) { Invoke-Refresh } } })
$ui.FromBtn.Add_Click({ Show-SideMenu $ui.FromBtn 'from' })
$ui.ToBtn.Add_Click({ Show-SideMenu $ui.ToBtn 'to' })
$ui.SwapBtn.Add_Click({ Set-CopyPick 'from' $script:CopyTo })
$ui.CopyGo.Add_Click({
    $ticked = @($script:Lists.Copy.Rows | Where-Object { $_.Ticked }); $keys = @($ticked | ForEach-Object { $_.Key })
    if ($keys.Count -eq 0) { return }
    $decide = @{}; foreach ($r in $ticked) { if ($r.Row.Dismissed) { $decide[$r.Key] = 'copy' } }      # picked by hand, so it goes there after all
    $title = "Copy $(Format-Count $keys.Count 'chat' 'chats') to $(Get-ShortName $script:CopyTo)"
    Start-Sync $script:CopyFrom $script:CopyTo $keys $title '' 'Copy' -Decide $decide
})

$ui.UndoBtn.Add_Click({
    if (Test-Working) { return }
    $wasRunning = Test-ClaudeDesktopRunning
    if (-not (Confirm-Action 'Undo the last sync?' "Chats it added are removed again and chats it changed go back to how they were. Messages you've sent since are kept." 'Undo')) { return }
    $script:WasRunning = $wasRunning
    Start-Work 'Undoing last sync' $JobUndo ([pscustomobject]@{ Reopen = $wasRunning }) {
        param($result, $err)
        if ($script:WasRunning) { Set-Opening }
        if ($err) { Show-Info "Undo stopped: $err" 'warning'; Invoke-Refresh; return }
        $msg = 'The last sync was undone.'
        if ($result -and $result.KeptInUse) {
            $msg = "The last sync was undone, except for $(Format-Count $result.KeptInUse 'change' 'changes') to chats you've used since. Those were left as they are, so nothing you said since goes missing."
        }
        if ($result -and $result.Failed) {
            Show-Info "$(Format-Count $result.Failed 'change' 'changes') couldn't be undone; no messages are missing. Use Undo again to try once more." 'warning'
        } elseif ($result -and $result.Problems) {
            Show-Info "$msg $(Format-Count $result.Problems 'joined chat' 'joined chats') couldn't be split back and stay joined; no messages are missing." 'warning'
        } else {
            Show-Info $msg
        }
        Invoke-Refresh
    }
})

function Start-Switch([string]$Mode, $Target, [bool]$Sync, [bool]$Reopen) {
    $title = $(if ($Mode -eq 'add') { 'Getting the sign-in screen ready' } else { "Switching to $(Get-ShortName $Target)" })
    $script:Switching = @{ Mode = $Mode; Target = $Target; Sync = $Sync; Reopen = $Reopen; From = $script:LastSignedIn }
    $script:AddingFrom = $null
    Start-Work $title $JobSwitch ([pscustomobject]@{ Mode = $Mode; Target = $Target; Sync = $Sync; Reopen = $Reopen }) {
        param($result, $err)
        $sw = $script:Switching
        if ($err) {
            if ($sw.Reopen) { Set-Opening } else { Update-ClaudeState -Force }
            Show-Error "Couldn't switch" $err
            Invoke-Refresh
            return
        }
        $warn = $false
        if ($result.OpenError) {
            Update-ClaudeState -Force
            $warn = $true
            $msg = $(if ($sw.Mode -eq 'add') { 'Claude is ready for you to sign in.' } else { "Switched to $(Get-ShortName $sw.Target)." }) + ' ' + $result.OpenError
        } else {
            Set-Opening
            $msg = $(if ($sw.Mode -eq 'add') { 'Claude is opening on its sign-in screen. Sign in there, and the account will show up here.' }
                     else { "Claude is opening, signed in to $(Get-ShortName $sw.Target)." })
        }
        if (-not $sw.Sync) { $msg += " Chats weren't synced." }
        elseif ($result.Sync -and ($result.Sync.Joined + $result.Sync.Added + $result.Sync.Updated + $result.Sync.Failed) -gt 0) {
            $done = Format-SyncResult $result.Sync
            $msg += ' Chats were synced first: ' + $done.Substring(0, 1).ToLower() + $done.Substring(1)
            if ($result.Sync.Failed) { $warn = $true }
        }
        if ($result.HeldDeleted) { $msg += Format-Held $result.HeldDeleted }
        Show-Info $msg $(if ($warn) { 'warning' } else { 'success' })
        if ($sw.Mode -eq 'add' -and $sw.From -ne '?') { $script:AddingFrom = $sw.From }
        Invoke-Refresh
    }
}

# --- Sync chats when switching: ask / always / never ---
$SwitchModes = [ordered]@{
    ask    = @{ Name = 'Ask each time'; Text = 'You choose in the box that opens when you switch' }
    always = @{ Name = 'Always';        Text = 'Every account gets every chat before Claude switches' }
    never  = @{ Name = 'Never';         Text = 'Chats stay as they are until you sync them yourself' }
}
function Update-ModeCard {
    $m = $SwitchModes[$script:Settings.SwitchSync]
    $ui.ModeName.Text = $m.Name
    $ui.ModeText.Text = $m.Text
    [System.Windows.Automation.AutomationProperties]::SetName($ui.ModeBtn, "Sync chats when switching: $($m.Name)")
}
function Set-SwitchMode([string]$Mode) {
    $script:Settings.SwitchSync = $Mode
    Update-ModeCard
    Save-AppSettings $script:Settings
}
$ui.ModeBtn.Add_Click({
    if (Test-MenuJustClosed $ui.ModeBtn) { return }
    $menu = New-Menu
    foreach ($k in $SwitchModes.Keys) {
        [void]$menu.Items.Add((New-MenuEntry $SwitchModes[$k].Name 'Set-SwitchMode' $k -Icon $(if ($k -eq $script:Settings.SwitchSync) { [string][char]0xE73E } else { ' ' })))
    }
    Open-Menu $menu $ui.ModeBtn
})

# --- The menu in the top bar ---
$Site = 'https://clodhopper.pages.dev/'
$Releases = 'https://github.com/SalamunKawlam/ClodHopper/releases'
$Latest = "$Releases/latest"      # leads to the newest version's page, whose address ends in its number
function Open-Site {
    try { Start-Process $Site } catch { Show-Error "Couldn't open the website" "Go to $Site in your browser." }
}
function Show-About {
    $ans = Show-Dialog -Title "ClodHopper $($script:Version)" -Primary 'Open website' -Secondary 'Close' `
        -Text "Switches Claude Desktop between your accounts and keeps your coding sessions in all of them.`n`nUnofficial, not made by Anthropic."
    if ($ans.Ok) { Open-Site }
}

# --- Updates ---
# These two run on a thread of their own, where this script's functions can't be seen.
$AskNewest = {
    param($Link)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $q = [Net.WebRequest]::Create($Link)
    $q.Method = 'HEAD'; $q.AllowAutoRedirect = $false; $q.UserAgent = 'ClodHopper'; $q.Timeout = 10000
    $r = $q.GetResponse(); $r.Headers['Location']; $r.Close()
}
# Downloads $File of version $Version next to $To, as "<To>.<id>.new", and checks it against the
# release's checksums.txt. (GitHub's API knows the checksums too, but it answers only 60 times an
# hour for everyone on the same internet connection.)
$GetUpdate = {
    param($Releases, $Version, $File, $To, $Id)
    $ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    function Open-Link([string]$Link) {
        $q = [Net.WebRequest]::Create($Link); $q.UserAgent = 'ClodHopper'; $q.Timeout = 20000; $q.ReadWriteTimeout = 30000
        try { return $q.GetResponse() } catch {
            $r = $_.Exception.GetBaseException().Response
            throw $(if ($r) { "GitHub can't send the file right now (error $([int]$r.StatusCode))." } else { "GitHub can't be reached. Check your internet connection." })
        }
    }
    $new = "$To.$Id.new"; $zip = "$To.$Id.zip"
    $got = $(if ($File -like '*.zip') { $zip } else { $new })
    $ok = $false; $out = $null
    try {
        $out = [IO.File]::Create($got)      # first, because it tells whether this folder can be written to
        $r = Open-Link "$Releases/download/v$Version/checksums.txt"
        try { $sums = (New-Object IO.StreamReader ($r.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() } finally { $r.Close() }
        if ($sums -notmatch "(?m)^([0-9a-fA-F]{64}) [ *]$([regex]::Escape($File))\r?`$") { throw "The checksum of this version's file is missing." }
        $sum = $Matches[1]
        $r = Open-Link "$Releases/download/v$Version/$File"
        try { $r.GetResponseStream().CopyTo($out) } finally { $r.Close() }
        $out.Position = 0
        $is = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256CryptoServiceProvider).ComputeHash($out)).Replace('-', '')
        $out.Close(); $out = $null
        if ($is -ne $sum) { throw 'The download is damaged.' }
        if ($got -eq $zip) {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $new); [IO.File]::Delete($zip)
            $right = [IO.File]::ReadAllText("$new\Claude-Accounts.ps1").Contains("script:Version = '$Version'")
        } else { $right = [Diagnostics.FileVersionInfo]::GetVersionInfo($new).FileVersion -eq "$Version.0" }
        if (-not $right) { throw 'The download is a different version.' }
        $ok = $true
    } finally {
        if ($out) { $out.Close() }
        if (-not $ok) { foreach ($x in $zip, $new) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue } } }
    }
}

$script:Asides = @()      # those still at work
function Start-Aside([scriptblock]$Work, [object[]]$With) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($Work.ToString())
    foreach ($x in $With) { [void]$ps.AddArgument($x) }
    $a = @{ Shell = $ps; Run = $ps.BeginInvoke() }
    $script:Asides = @($script:Asides | Where-Object { -not $_.Run.IsCompleted }) + $a
    return $a
}
# Runs $Work and waits for its answer, while the window stays alive and can be closed.
function Invoke-Aside([scriptblock]$Work, [object[]]$With, [int]$Seconds) {
    $script:Asking = Start-Aside $Work $With
    $script:Asking.Until = (Get-Date).AddSeconds($Seconds); $script:Asking.Frame = New-Object System.Windows.Threading.DispatcherFrame
    $tm = New-Object System.Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(100)
    $tm.Add_Tick({ if ($script:Asking.Run.IsCompleted -or (Get-Date) -gt $script:Asking.Until) { $script:Asking.Frame.Continue = $false } })
    $tm.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($script:Asking.Frame); $tm.Stop()
    $a = $script:Asking; $script:Asking = $null
    if (-not $a.Run.IsCompleted) { [void]$a.Shell.BeginStop($null, $null); throw 'It took too long.' }
    try { return $a.Shell.EndInvoke($a.Run) } finally { $a.Shell.Dispose() }
}

function ConvertTo-Version([string]$Link) { if ($Link -match '/releases/tag/v(\d+\.\d+\.\d+)$') { return [version]$Matches[1] } }
function Get-NewestVersion {      # $null if GitHub can't be asked
    try { return (ConvertTo-Version @(Invoke-Aside $AskNewest @($Latest) 12)[0]) } catch { return $null }
}
# The update that's out, or $null.
function Get-Update {
    if ($script:Settings.Newest -and [version]$script:Settings.Newest -gt [version]$script:Version) { return [version]$script:Settings.Newest }
}
# The button in the corner: the menu on the home page, Back on the others.
$script:BackShown = $false
function Update-MenuButton {
    $back = $ui.HomePage.Visibility -ne 'Visible'; $new = Get-Update
    $ui.MenuDot.Visibility = $(if ($new -and -not $back) { 'Visible' } else { 'Collapsed' })
    [System.Windows.Automation.AutomationProperties]::SetName($ui.MenuBtn, $(if ($back) { 'Back' } elseif ($new) { 'Menu, an update is available' } else { 'Menu' }))
    $ui.MenuBtn.ToolTip = $(if ($back) { 'Back' })
    if ($back -eq $script:BackShown) { return }
    $script:BackShown = $back
    $ms = $(if ($script:Motion) { 160 } else { 0 })
    $ui.MenuLines.BeginAnimation($OpacityProp, (New-Anim ([int](-not $back)) $ms))
    $ui.BackArrow.BeginAnimation($OpacityProp, (New-Anim ([int]$back) $ms))
    $ui.BackMove.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, (New-Anim $(if ($back) { 0 } else { 6 }) $ms $(if ($back) { 6 })))
}
function Get-UnixTime { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Save-Newest([version]$Newest) {
    $script:Settings.Newest = "$Newest"; $script:Settings.AskedAt = Get-UnixTime
    try { Save-AppSettings $script:Settings } catch { }
    Update-MenuButton
}
# Is there an update? Asked at most once each time the app is opened, and once a day: a moment
# after everything has loaded, when nothing else is going on. Without an answer, it's left
# until the app is opened another time.
$script:Looking = $null; $script:Looked = $false
function Update-Newest {
    if ($script:Looking) {
        if (-not $script:Looking.Run.IsCompleted) { return }
        $a = $script:Looking; $script:Looking = $null
        try { $new = ConvertTo-Version @($a.Shell.EndInvoke($a.Run))[0]; if ($new) { Save-Newest $new } } catch { } finally { $a.Shell.Dispose() }
        return
    }
    if ($script:Looked -or -not $script:State -or $script:Job -or $script:BusyOn -or $script:DlgFrame -or
        ((Get-Date) - $script:LastCheck).TotalSeconds -lt 5) { return }
    $script:Looked = $true
    $since = (Get-UnixTime) - $script:Settings.AskedAt
    if ($since -lt 0 -or $since -ge 86400) { $script:Looking = Start-Aside $AskNewest @($Latest) }
}

function Invoke-UpdateCheck {
    Set-Busy 'Checking for updates' 'Asking GitHub for the newest version...'
    try { $new = Get-NewestVersion } finally { Clear-Busy }
    if (-not $new) { Show-Error "Couldn't check for updates" 'Check your internet connection, then try again.'; return }
    Save-Newest $new
    if (Get-Update) { Show-Update } else { [void](Show-Dialog -Title 'You have the newest version' -Text "This is ClodHopper $($script:Version)." -Primary 'OK') }
}
function Show-Update {
    $new = Get-Update; $at = Get-UpdatePlace
    if ($at) {
        $ans = Show-Dialog -Title "ClodHopper $new is out" -Primary 'Update' -Secondary 'Not now' `
            -Text "You have $($script:Version). ClodHopper downloads the update, closes, and opens again by itself. Your accounts, chats and settings stay."
        if ($ans.Ok) { Install-Update $new $at }
    } else {
        $ans = Show-Dialog -Title "ClodHopper $new is out" -Primary 'Open website' -Secondary 'Not now' `
            -Text "You have $($script:Version). Get the new one from the website. Your accounts, chats and settings stay."
        if ($ans.Ok) { Open-Site }
    }
}
# What an update replaces: this exe, or the folder that docs\install.ps1 made. $null when the
# scripts run from anywhere else (a copy of the source code, say).
function Get-UpdatePlace {
    if ($script:Splash) { return @{ File = 'ClodHopper.exe'; To = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName } }
    $dir = Join-Path $env:LOCALAPPDATA 'Programs\ClodHopper'
    if ($PSScriptRoot -eq $dir) { return @{ File = 'ClodHopper.scripts.zip'; To = $dir } }
}
# Downloads the update; a helper puts it in place once this window has closed, and opens it.
function Install-Update([version]$New, $At) {
    Set-Busy "Updating to ClodHopper $New" 'Downloading...'
    $id = [guid]::NewGuid().ToString('N')
    try {
        [void](Invoke-Aside $GetUpdate @($Releases, "$New", $At.File, $At.To, $id) 300)
        $si = New-Object System.Diagnostics.ProcessStartInfo
        $si.FileName = Get-PowerShellPath
        $si.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Wait {1} -New "{2}" -To "{3}"' -f (Join-Path $PSScriptRoot 'ClaudeAccountsUpdate.ps1'), $PID, "$($At.To).$id.new", $At.To
        $si.WorkingDirectory = Join-Path $env:WINDIR 'System32'      # not the folder that gets replaced
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true
        [void][System.Diagnostics.Process]::Start($si)
    } catch {
        $why = $_.Exception.GetBaseException().Message
        Clear-Busy
        $ans = Show-Dialog -Title "Couldn't get the update" -Primary 'Open website' -Secondary 'Close' -Text "$why`n`nNothing was changed. Try again later, or get the new version from the website."
        if ($ans.Ok) { Open-Site }
        return
    }
    try { [void][ClaudeAccounts.Dpi]::AllowSetForegroundWindow(-1) } catch { }      # so the new window opens in front
    $script:BusyOn = $false
    Close-App
}
# What an update that was cut short left behind.
function Remove-UpdateLeftovers {
    $at = Get-UpdatePlace
    if (-not $at) { return }
    $name = [regex]::Escape((Split-Path -Leaf $at.To))
    foreach ($f in @(Get-ChildItem -LiteralPath (Split-Path -Parent $at.To) -ErrorAction SilentlyContinue)) {
        if ($f.Name -match "^$name\.[0-9a-f]{32}\.(new|old|zip)$" -and $f.LastWriteTime -lt (Get-Date).AddHours(-1)) { Remove-Item -LiteralPath $f.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
function Close-App { $script:Win.Close() }
$ui.MenuBtn.Add_Click({
    if ($ui.HomePage.Visibility -ne 'Visible') { Show-Page 'home'; return }
    if (Test-MenuJustClosed $ui.MenuBtn) { return }
    $menu = New-Menu
    $new = Get-Update
    if ($new) { [void]$menu.Items.Add((New-MenuEntry "Update to $new" 'Show-Update' $null -Icon ([string][char]0xE896))) }
    else { [void]$menu.Items.Add((New-MenuEntry 'Check for updates' 'Invoke-UpdateCheck' $null -Icon ([string][char]0xE896))) }
    if ($script:State -and @($script:State.Rows | Where-Object { Test-KeptOut $_ }).Count) { [void]$menu.Items.Add((New-MenuEntry 'Dismissed chats' 'Open-DeletedPage' $null -Icon ([string][char]0xE7B8))) }
    [void]$menu.Items.Add((New-MenuEntry 'About ClodHopper' 'Show-About' $null -Icon ([string][char]0xE946)))
    [void]$menu.Items.Add((New-MenuLine))
    [void]$menu.Items.Add((New-MenuEntry 'Exit' 'Close-App' $null -Icon ([string][char]0xE7E8)))
    Open-Menu $menu $ui.MenuBtn
})

# --- Theme: as Windows / light / dark ---
$Themes = [ordered]@{
    system = @{ Name = 'Same as Windows'; Text = 'Changes along with your Windows setting' }
    light  = @{ Name = 'Light';           Text = 'Always light' }
    dark   = @{ Name = 'Dark';            Text = 'Always dark' }
}
function Update-ThemeCard {
    $m = $Themes[$script:Settings.Theme]
    $ui.ThemeName.Text = $m.Name
    $ui.ThemeText.Text = $m.Text
    [System.Windows.Automation.AutomationProperties]::SetName($ui.ThemeBtn, "Theme: $($m.Name)")
}
function Set-Theme([string]$Theme) {
    $script:Settings.Theme = $Theme
    Update-ThemeCard
    Update-Theme
    Save-AppSettings $script:Settings
}
$ui.ThemeBtn.Add_Click({
    if (Test-MenuJustClosed $ui.ThemeBtn) { return }
    $menu = New-Menu
    foreach ($k in $Themes.Keys) {
        [void]$menu.Items.Add((New-MenuEntry $Themes[$k].Name 'Set-Theme' $k -Icon $(if ($k -eq $script:Settings.Theme) { [string][char]0xE73E } else { ' ' })))
    }
    Open-Menu $menu $ui.ThemeBtn
})

# Asks before switching (or adding an account), then closes Claude. Returns
# $null for no, else @{ Sync }. With "ask", the box has a switch for syncing;
# otherwise it says what will happen.
function Confirm-Switch([string]$Title, [string]$Text, [string]$Primary, [switch]$AlwaysAsk) {
    $mode = $script:Settings.SwitchSync
    $running = Test-ClaudeDesktopRunning
    $sync = ($mode -eq 'always')
    if ($mode -eq 'ask' -or $running -or $AlwaysAsk) {
        $first = $(if ($mode -eq 'always') { 'Your chats are synced first, so nothing is left behind.' } elseif ($mode -eq 'never') { "Your chats aren't synced first; you set that to Never." })
        $body = (@($Text, $first) | Where-Object { $_ }) -join "`n`n"
        $note = $(if ($running) { 'Claude will close while this happens and open again afterwards. If a chat is still working, let it finish first.' })
        $start = $(if ($mode -eq 'ask') { [bool]$script:Settings.LastSync })
        $ans = Show-Dialog -Title $Title -Text $body -Primary $Primary -Secondary 'Cancel' -Switch $start -Note $note
        if (-not $ans.Ok) { return $null }
        if ($mode -eq 'ask') {
            $sync = $start
            if ($null -ne $ans.PSObject.Properties['Switch'] -and $null -ne $ans.Switch) { $sync = [bool]$ans.Switch }
            if ($sync -ne $script:Settings.LastSync) {
                $script:Settings.LastSync = $sync
                try { Save-AppSettings $script:Settings } catch { }
            }
        }
    }
    if (-not (Close-Claude)) { return $null }
    return [pscustomobject]@{ Sync = $sync; Reopen = $running }
}

function Invoke-AddAccount([string]$Who) {
    if (Test-Working) { return }
    $title = $(if ($Who) { "Set up $Who" } else { 'Add another account' })
    $text = "Claude will open on its sign-in screen. Sign in with " + $(if ($Who) { "$Who's account" } else { 'the other account' }) + " there, just this once. If a browser opens, make sure it uses that account too."
    if ($script:LastSignedIn) { $text += " $(Get-ShortName $script:LastSignedIn) stays saved here, so you can switch back any time." }
    $go = Confirm-Switch $title $text 'Continue' -AlwaysAsk
    if ($go) { Start-Switch 'add' $null $go.Sync $go.Reopen }
}

function Invoke-SwitchTo($Item) {
    if (-not $Item -or (Test-Working)) { return }
    if (-not $Item.Saved) { Invoke-AddAccount $Item.Name; return }
    $go = Confirm-Switch "Switch to $($Item.Name)?" '' 'Switch'
    if ($go) { Start-Switch 'switch' $Item.Id $go.Sync $go.Reopen }
}

function Invoke-Rename($Item) {
    $current = Get-Name $Item.Id
    if (-not $current) { $current = '' }
    $ans = Show-Dialog -Title 'Rename account' -Text "The name is only used in this window. Account ID $($Item.Id.Substring(0, 8))." `
        -InputText $current -Primary 'Save' -Secondary 'Cancel' -Look (Get-Look $Item.Id)
    if (-not $ans.Ok) { return }
    $new = ([string]$ans.Text).Trim()
    $script:Names = Read-AccountNames
    if ($new) { $script:Names[$Item.Id] = $new } else { $script:Names.Remove($Item.Id) }
    Save-AccountNames $script:Names
    if ($ans.Look) { $script:Looks[$Item.Id] = $ans.Look; Save-AccountLooks $script:Looks }
    Update-Accounts
}

function Invoke-Forget($Item) {
    $ans = Show-Dialog -Title "Forget $($Item.Name)'s saved sign-in?" `
        -Text "You'd need to set it up again to switch to it. Its chats aren't affected." -Primary 'Forget' -Secondary 'Cancel' -Danger
    if (-not $ans.Ok) { return }
    Remove-SavedLogin $Item.Id
    Update-Accounts
}

function Test-CanRemove($Item) {
    if (Test-Working) { return $false }
    if ($Item.Id -eq $script:LastSignedIn) {
        Show-Error "Claude is signed in to $($Item.Name)" 'Switch to another account first, then remove this one.'
        return $false
    }
    return $true
}

# Hides the account here and stops syncing to it. Nothing is deleted.
function Invoke-RemoveAccount($Item) {
    if (-not (Test-CanRemove $Item)) { return }
    $ans = Show-Dialog -Title "Remove $($Item.Name)?" `
        -Text "It won't show here and won't be synced any more, and its saved sign-in is forgotten. Its chats stay on this PC.`n`nTo bring it back, sign in to it in Claude again." `
        -Primary 'Remove' -Secondary 'Cancel' -Danger
    if (-not $ans.Ok) { return }
    try {
        Remove-SavedLogin $Item.Id
        Set-AccountRemoved $Item.Id $true
    } catch { Show-Error "Couldn't remove $($Item.Name)" $_.Exception.Message; return }
    Show-Info "Removed $($Item.Name). Its chats are still on this PC."
    Invoke-Refresh
}

# Also sends the account's Code-tab chat list to the Recycle Bin.
function Invoke-DeleteAccount($Item) {
    if (-not (Test-CanRemove $Item)) { return }
    $ans = Show-Dialog -Title "Remove $($Item.Name) and delete its chats?" `
        -Text "Its Code-tab chat list on this PC goes to the Recycle Bin, and its saved sign-in is forgotten.`n`nYour other accounts keep every chat they have. Nothing changes on claude.ai." `
        -Primary 'Remove and delete' -Secondary 'Cancel' -Danger
    if (-not $ans.Ok) { return }
    try {
        Remove-AccountData $Item.Id
        $script:Names = Read-AccountNames
        if ($script:Names.ContainsKey($Item.Id)) { $script:Names.Remove($Item.Id); Save-AccountNames $script:Names }
        if ($script:Looks.ContainsKey($Item.Id)) { $script:Looks.Remove($Item.Id); Save-AccountLooks $script:Looks }
    } catch { Show-Error "Couldn't delete $($Item.Name)'s chats" $_.Exception.Message; Invoke-Refresh; return }
    Show-Info "Removed $($Item.Name) and moved its chat list to the Recycle Bin."
    Invoke-Refresh
}

function New-Menu {
    $menu = New-Object System.Windows.Controls.ContextMenu
    $menu.Resources.MergedDictionaries.Add($script:Colors)   # a menu isn't inside the window
    $menu.Style = $script:Win.FindResource('Menu')
    return $menu
}

# A menu entry that calls function $Action with the account. (The account
# rides on the entry's Tag: a closure would run where this script's functions
# can't be seen once the script runs inside ClodHopper.exe.)
function New-MenuEntry([string]$Header, [string]$Action, $Item, [switch]$Danger, [string]$Icon) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Style = $script:Win.FindResource('MenuEntry')
    $mi.Header = $Header
    $mi.Icon = $Icon
    $mi.Tag = [pscustomobject]@{ Action = $Action; Item = $Item }
    if ($Danger) { Set-Paint $mi 'Foreground' 'Danger' }
    $mi.Add_Click({
        param($s, $e)
        try { & $s.Tag.Action $s.Tag.Item }
        catch { Show-Error 'Something went wrong' $_.Exception.Message }
    })
    return $mi
}

# Turns a menu button's arrow over while its menu is open.
function Set-ArrowTurn($Btn, [double]$To) {
    $arrow = $(if ($Btn -eq $ui.FromBtn) { $ui.FromArrow } elseif ($Btn -eq $ui.ToBtn) { $ui.ToArrow } elseif ($Btn -eq $ui.ModeBtn) { $ui.ModeArrow } elseif ($Btn -eq $ui.ThemeBtn) { $ui.ThemeArrow } elseif ($Btn -eq $ui.SyncMoreBtn) { $ui.SyncArrow } elseif ($Btn -eq $ui.SyncOnly) { $ui.SyncOnlyArrow } elseif ($Btn -eq $ui.CopyOnly) { $ui.CopyOnlyArrow })
    if (-not $arrow -or -not $script:Motion) { return }
    if ($arrow.RenderTransform -isnot [System.Windows.Media.RotateTransform]) { $arrow.RenderTransform = New-Object System.Windows.Media.RotateTransform }
    $arrow.RenderTransform.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, (New-Anim $To 200))
}

# Opens $Menu under $Btn (or under $Under), and $Btn stays lit while it's open.
function Open-Menu($Menu, $Btn, $Under = $Btn) {
    $Menu.PlacementTarget = $Under
    $Menu.Placement = 'Bottom'
    if ($Btn -eq $ui.MenuBtn) { $Menu.HorizontalOffset = 4 }      # that one is at the window's edge
    $script:MenuBtn = $Btn
    Set-Paint $Btn 'Background' $(if ($Btn -eq $ui.SyncMoreBtn) { 'AccentLit' } elseif ($Btn -eq $ui.MenuBtn) { 'BarLit' } else { 'BtnLit' })
    Set-ArrowTurn $Btn 180
    $Menu.Add_Closed({
        Set-ArrowTurn $script:MenuBtn 0
        if ($script:MenuBtn) { $script:MenuBtn.ClearValue([System.Windows.Controls.Control]::BackgroundProperty) }
        $script:MenuClosedAt = Get-Date
    })
    $Menu.IsOpen = $true
}
# Clicking the button of an open menu closes the menu; that click shouldn't open it again.
function Test-MenuJustClosed($Btn) {
    return ($script:MenuClosedAt -and $script:MenuBtn -eq $Btn -and ((Get-Date) - $script:MenuClosedAt).TotalMilliseconds -lt 250 -and
            [System.Windows.Input.InputManager]::Current.MostRecentInputDevice -is [System.Windows.Input.MouseDevice])
}

function New-MenuLine {
    $sep = New-Object System.Windows.Controls.Separator
    $sep.Template = [Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Separator"><Border Height="1" Margin="-4,4" Background="{DynamicResource Line}"/></ControlTemplate>')
    return $sep
}

function New-AccountMenu($Item) {
    $menu = New-Menu
    [void]$menu.Items.Add((New-MenuEntry 'Rename' 'Invoke-Rename' $Item -Icon ([string][char]0xE8AC)))
    if ($Item.Saved -and -not $Item.Here) { [void]$menu.Items.Add((New-MenuEntry 'Forget saved sign-in' 'Invoke-Forget' $Item -Icon ([string][char]0xE8D7))) }
    [void]$menu.Items.Add((New-MenuLine))
    [void]$menu.Items.Add((New-MenuEntry 'Remove account' 'Invoke-RemoveAccount' $Item -Danger -Icon ([string][char]0xE711)))
    [void]$menu.Items.Add((New-MenuEntry 'Remove and delete its chats' 'Invoke-DeleteAccount' $Item -Danger -Icon ([string][char]0xE74D)))
    return $menu
}

$ui.AccountList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $btn = $e.OriginalSource
    if (-not ($btn -is [System.Windows.Controls.Button])) { return }
    $item = $btn.DataContext
    if (-not $item) { return }
    if ($btn.Tag -eq 'go') { Invoke-SwitchTo $item; return }
    if ($btn.Tag -eq 'look') { Invoke-Rename $item; return }
    if ($btn.Tag -eq 'more') {
        if (Test-MenuJustClosed $btn) { return }
        Open-Menu (New-AccountMenu $item) $btn ([System.Windows.Media.VisualTreeHelper]::GetParent($btn))
    }
})
$ui.AddBtn.Add_Click({ Invoke-AddAccount $null })

$ui.ClaudeBtn.Add_Click({
    if (Test-Working) { return }
    if (Test-ClaudeDesktopRunning) {
        $ans = Show-Dialog -Title 'Quit Claude?' -Text 'Your chats are saved. If one is still working, let it finish first.' -Primary 'Quit' -Secondary 'Cancel'
        if ($ans.Ok) { [void](Close-Claude) }
    } else {
        if ($script:Job) { Wait-QuietJob 'Opening Claude' }
        Set-Opening
        Start-Work 'Opening Claude' $JobOpen $null {
            param($result, $err)
            if ($err) { $script:OpeningUntil = $null; Update-ClaudeState -Force; Show-Error "Couldn't open Claude" $err }
        } -Quiet
    }
})

$script:Win.Add_Closing({
    param($s, $e)
    if ($script:BusyOn -and -not $script:Asking) { $e.Cancel = $true; $ui.BusyText.Text = 'Almost done. The window can close once this finishes.' }
})
# An open dialog counts as cancelled when the window closes. (Its nested loop
# would otherwise keep the app running with no window.)
$script:Win.Add_Closed({
    $script:Closed = $true
    Close-Dialog 'secondary'
    foreach ($f in $script:WaitFrame, $script:CheckFrame, $script:Asking.Frame) { if ($f) { $f.Continue = $false } }
})

# An unexpected error in a click handler is shown; it doesn't end the app.
$script:Win.Dispatcher.Add_UnhandledException({
    param($s, $e)
    $e.Handled = $true
    $script:LastError = $e.Exception.Message
    if ($script:Closed) { return }
    $null = $script:Win.Dispatcher.BeginInvoke('Background', [Action]{
        if (-not $script:Job) { Clear-Busy }
        Show-Error 'Something went wrong' $script:LastError
    })
})

# Looks whether Windows went dark or light, and what Claude is doing.
$script:NextLook = [DateTime]::MinValue
function Update-Look {
    $script:NextLook = (Get-Date).AddMilliseconds(1900)
    Update-Theme
    if ((Test-Working) -or $script:DlgFrame) { return }
    $before = $script:LastSignedIn
    Update-ClaudeState
    # Someone just signed in: read that account's chats too.
    if ($script:State -and $script:LastSignedIn -and $before -ne $script:LastSignedIn) { Invoke-Refresh -Quiet }
    Update-Newest
}
# Opened a second time: come to the front instead.
function Show-Again {
    if ($script:Win.WindowState -eq 'Minimized') { $script:Win.WindowState = 'Normal' }
    [void]$script:Win.Activate()
}
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Add_Tick({
    try {
        Update-Job
        if (-not $script:Notice -and $script:ShowSignal -and $script:ShowSignal.WaitOne(0)) { Show-Again }
        if ((Get-Date) -ge $script:NextLook) { Update-Look }
    } catch { }
    Update-Pace
})
# How often the timer runs: quickly while work is going on, slowly while you use
# another window, and not at all while this one is minimized.
$script:Live = $false
function Update-Pace {
    if (-not $script:Live) { return }
    $ms = $(if ($script:Job) { 250 }
        elseif (-not $script:Notice) { 1000 }
        elseif ((Test-InFront) -or $script:OpeningUntil) { 2000 }
        elseif ($script:Win.WindowState -eq 'Minimized') { 0 }
        else { 5000 })
    if (-not $ms) { $timer.Stop(); return }
    if ($timer.Interval.TotalMilliseconds -ne $ms) { $timer.Interval = [TimeSpan]::FromMilliseconds($ms) }
    $timer.Start()
}
$script:Win.Add_Activated({
    Update-CoverPace
    if (-not $script:Live) { return }
    if ((Get-Date) -ge $script:NextLook) { try { Update-Look } catch { } }
    # Back after a while: check the chats again, quietly.
    if ($script:State -and -not $script:Job -and -not $script:DlgFrame -and -not $script:BusyOn -and $ui.HomePage.Visibility -eq 'Visible' -and
        ((Get-Date) - $script:LastCheck).TotalMinutes -ge 5) { Invoke-Refresh -Quiet }
    Update-Pace
})
$script:Win.Add_Deactivated({ Update-CoverPace; Update-Pace })
$script:Win.Add_StateChanged({ Update-Pace })
# ---------------------------------------------------------------------------
# Start
# ---------------------------------------------------------------------------
# Only one window: a second start brings the first one forward. (Two at once
# could switch accounts under each other.)
if (-not $RenderTo) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $id = [BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($script:Root.ToLowerInvariant()))).Replace('-', '').Substring(0, 16)
    $first = $false
    $script:ShowSignal = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::AutoReset, "Local\ClaudeAccounts-$id", [ref]$first)
    if (-not $first) {
        try { [void][ClaudeAccounts.Dpi]::AllowSetForegroundWindow(-1) } catch { }
        [void]$script:ShowSignal.Set()
        Close-Splash
        $script:Win.Close()
        return
    }
    if ($script:Splash) { $script:Splash::Again = $script:ShowSignal }
}

Update-ModeCard
Update-ThemeCard
$ui.VersionText.Text = "Version $($script:Version)"
Update-ClaudeState -Force
Update-Accounts
Update-Home
Update-MenuButton
$said = $env:CLODHOPPER_UPDATE; $env:CLODHOPPER_UPDATE = $null      # from ClaudeAccountsUpdate.ps1
if ($said -eq 'done') { Show-Info "Updated to ClodHopper $($script:Version)." }
elseif ($said -eq 'failed') { Show-Info "The update couldn't be installed, so this is still ClodHopper $($script:Version)." 'warn' }

# After the window has closed. Only a quiet check (which changes nothing) can still be
# running: the window won't close during anything else.
function Stop-App {
    Stop-Worker
    # A question to GitHub that's still waiting would keep the app alive without a window,
    # and then it couldn't be opened again. (The exe always ends right away.)
    if (-not $script:Splash -and @($script:Asides | Where-Object { -not $_.Run.IsCompleted }).Count) { [System.Diagnostics.Process]::GetCurrentProcess().Kill() }
}

# Puts the window right behind the first picture, which fades out once it's drawn.
function Start-HandOver {
    if (-not $script:Splash -or -not $script:Splash::Showing) { return }
    $script:Win.WindowStartupLocation = 'Manual'
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Win).EnsureHandle()
    $script:Win.ShowActivated = $script:Splash::HandOver($h)   # not if you went to another window meanwhile
    # "Rendered" comes before the picture is on the screen, sometimes by half a second:
    # wait for a few frames, or the empty window would flash. Never longer than 1.5 s.
    $script:Win.Add_ContentRendered({
        if ($script:Frames) { return }
        $script:Frames = @{ Count = 0; Last = $null; Tick = $null; Timer = New-Object System.Windows.Threading.DispatcherTimer }
        $script:EndHandOver = { [System.Windows.Media.CompositionTarget]::remove_Rendering($script:Frames.Tick); $script:Frames.Timer.Stop(); $script:Splash::Leave() }
        $script:Frames.Tick = [EventHandler] {
            param($from, $e)
            if ($e.RenderingTime -ne $script:Frames.Last) { $script:Frames.Last = $e.RenderingTime; $script:Frames.Count++ }
            if ($script:Frames.Count -ge 4) { & $script:EndHandOver }
        }
        $script:Frames.Timer.Interval = [TimeSpan]::FromMilliseconds(1500)
        $script:Frames.Timer.Add_Tick({ & $script:EndHandOver })
        $script:Frames.Timer.Start()
        [System.Windows.Media.CompositionTarget]::add_Rendering($script:Frames.Tick)
    })
}

if ($RenderTo) {
    $script:Win.ShowInTaskbar = $false
    $script:Win.WindowStartupLocation = 'Manual'
    $script:Win.Left = -20000; $script:Win.Top = -20000
    $script:Win.Show()
    if ($RenderScene -ne 'loading') {
        Invoke-Refresh -Quiet
        while ($script:Job) { Start-Sleep -Milliseconds 150; Update-Job }
    }
    switch ($RenderScene) {
        'sync' {
            Update-SyncPage
            foreach ($r in @($script:Lists.Sync.Rows | Select-Object -First 2)) { $r.Ticked = $true }
            Update-Ticks $ui.SyncList; Update-Ticked 'Sync'
            Show-Page 'sync'
        }
        'copy' { Open-CopyPage }
        'dialog' {
            $t = @($ui.AccountList.ItemsSource | Where-Object { $_.Saved -and -not $_.Here })[0]
            if (-not $t) { $t = @($ui.AccountList.ItemsSource | Where-Object { -not $_.Here })[0] }
            Set-DialogContent "Switch to $($t.Name)?" '' 'Switch' 'Cancel' $null -Switch $true -Note 'Claude will close while this happens and open again afterwards. If a chat is still working, let it finish first.'
        }
        'homeend' { $script:Win.UpdateLayout(); $ui.HomeScroll.ScrollToEnd() }
        'states' {
            # Every button state side by side (for checking the styles).
            $wrap = New-Object System.Windows.Controls.StackPanel
            $wrap.Margin = '36,28'
            foreach ($style in 'Btn', 'AccentBtn', 'LinkBtn', 'RowBtn', 'SideBtn', 'Check', 'Switch') {
                foreach ($on in $(if ($style -in 'Check', 'Switch') { $false, $true } else { ,$false })) {
                    $row = New-Object System.Windows.Controls.Primitives.UniformGrid
                    $row.Rows = 1; $row.Margin = '0,0,0,10'
                    foreach ($st in 'Normal', 'MouseOver', 'Pressed', 'Disabled') {
                        $c = $(switch ($style) { { $_ -in 'Check', 'Switch' } { New-Object System.Windows.Controls.CheckBox } default { New-Object System.Windows.Controls.Button } })
                        $c.Style = $script:Win.FindResource($style); $c.Content = $st; $c.Margin = '4'
                        if ($on) { $c.IsChecked = $true }
                        [void]$row.Children.Add($c)
                    }
                    [void]$wrap.Children.Add($row)
                }
            }
            $ui.HomePage.Visibility = 'Collapsed'
            [void]$ui.RootGrid.Children.Insert(0, $wrap)
            $script:Win.UpdateLayout()
            foreach ($row in $wrap.Children) { foreach ($c in $row.Children) { [void][System.Windows.VisualStateManager]::GoToState($c, [string]$c.Content, $false) } }
        }
        'busy' { Set-Busy 'Switching to Personal' 'Syncing chats first, so nothing is left behind...' }
        'deleted' { Update-DeletedPage; Show-Page 'deleted' }
        'deletedialog' {
            Update-DeletedPage; Show-Page 'deleted'
            $script:TestAnswer = { param($t, $x, $in) Set-DialogContent $t $x 'Delete everywhere' 'Cancel' $null -Danger; [pscustomobject]@{ Ok = $false } }
            $first = @($ui.DeletedList.ItemsSource)[0]
            if ($first) { Invoke-DeletedChoice $first 'delete' }
        }
        default { Show-Info 'Brought 15 chats up to date and added 72 chats.' }
    }
    # Let the short control transitions finish first.
    $settled = New-Object System.Windows.Threading.DispatcherFrame
    $tm = New-Object System.Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(500)
    $tm.Add_Tick({ $settled.Continue = $false })
    $tm.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($settled); $tm.Stop()
    $root = $ui.RootGrid
    $scale = 1.25
    $w = [int]($root.ActualWidth * $scale); $h = [int]($root.ActualHeight * $scale)
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ($w, $h, (96 * $scale), (96 * $scale), [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($root)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [System.IO.File]::Create($RenderTo); $enc.Save($fs); $fs.Close()
    $script:Win.Close()
    return
}

$script:Live = $true
Remove-UpdateLeftovers
Invoke-Refresh -Quiet
Update-Pace
Start-HandOver
if (-not $script:Splash -or -not $script:Splash::Closed) { [void]$script:Win.ShowDialog() }
Close-Splash
$script:Live = $false; $timer.Stop()
Stop-App
