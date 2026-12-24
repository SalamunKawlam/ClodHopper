#requires -Version 5.1
<#
  Builds "ClodHopper.exe": one file with the app's scripts and icon
  inside, so it runs from anywhere. It uses only what ships with Windows (the
  .NET Framework C# compiler and Windows PowerShell 5.1).

  The exe unpacks its scripts to %LOCALAPPDATA%\ClaudeAccountSwitcher\app\<version>
  and runs the window inside its own process (no console, its own taskbar
  icon). Run this again after changing any of the scripts.

  Next to it goes "ClodHopper.scripts.zip": the same scripts without the exe, for
  docs\install.ps1. Smart App Control in Windows 11 blocks an unsigned exe, but not these.

  Usage:  powershell -ExecutionPolicy Bypass -File Build-Exe.ps1 [-Out <path>]
#>
param([string]$Out = (Join-Path (Split-Path $PSScriptRoot) 'dist\ClodHopper.exe'))
$ErrorActionPreference = 'Stop'

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$sma = [System.Management.Automation.PSObject].Assembly.Location
$files = 'Claude-Accounts.ps1', 'ClaudeAccountsCore.ps1', 'ClaudeAccountsWorker.ps1', 'ClaudeAccountsUpdate.ps1', 'ClaudeAccounts.ico', 'fonts\HankenGrotesk-Regular.ttf', 'fonts\HankenGrotesk-SemiBold.ttf', 'fonts\OFL.txt'
foreach ($f in $files + 'Native.cs', 'Splash.cs') { if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $f))) { throw "Missing $f next to this script." } }

$source = @'
using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Windows.Forms;

[assembly: AssemblyTitle("ClodHopper")]
[assembly: AssemblyProduct("ClodHopper")]
[assembly: AssemblyDescription("Switch Claude Desktop between accounts and keep Code-tab chats in sync")]
[assembly: AssemblyVersion("@version.0")]
[assembly: AssemblyFileVersion("@version.0")]

static class Program {
    static readonly string[] Files = { "Claude-Accounts.ps1", "ClaudeAccountsCore.ps1", "ClaudeAccountsCore.dll", "ClaudeAccountsWorker.ps1", "ClaudeAccountsUpdate.ps1", "ClaudeAccounts.ico", @"fonts\HankenGrotesk-Regular.ttf", @"fonts\HankenGrotesk-SemiBold.ttf", @"fonts\OFL.txt" };

    [STAThread]
    static void Main() { Environment.Exit(Run()); }      // without waiting for a question to GitHub

    static int Run() {
        // .NET treats an exe built this way as an old one and refuses long paths (\\?\...).
        AppContext.SetSwitch("Switch.System.IO.UseLegacyPathHandling", false);
        AppContext.SetSwitch("Switch.System.IO.BlockLongPaths", false);
        // A first picture of the window while the rest loads.
        if (!ClaudeAccounts.Splash.Start()) return 0;
        try {
            string dir = Unpack();
            var iss = InitialSessionState.CreateDefault();
            iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
            using (var rs = RunspaceFactory.CreateRunspace(iss)) {
                rs.ApartmentState = System.Threading.ApartmentState.STA;
                rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
                rs.Open();
                using (var ps = PowerShell.Create()) {
                    ps.Runspace = rs;
                    ps.AddCommand(Path.Combine(dir, "Claude-Accounts.ps1"));
                    var output = ps.Invoke();
                    // Only when started with its output redirected (tests,
                    // diagnostics): pass the script's output and errors on.
                    if (Console.IsOutputRedirected) {
                        foreach (var o in output) Console.Out.WriteLine(o == null ? "" : o.ToString());
                        Console.Out.Flush();
                    }
                    if (Console.IsErrorRedirected) {
                        foreach (var er in ps.Streams.Error) Console.Error.WriteLine(er.ToString() + " " + (er.InvocationInfo != null ? er.InvocationInfo.PositionMessage : ""));
                        Console.Error.Flush();
                    }
                    if (ps.HadErrors && ps.Streams.Error.Count > 0) {
                        var e = ps.Streams.Error[0];
                        // Errors the window already showed itself are not repeated.
                        if (e.FullyQualifiedErrorId != null && e.FullyQualifiedErrorId.Contains("ScriptHalted")) return 1;
                    }
                }
            }
            return 0;
        } catch (Exception ex) {
            ClaudeAccounts.Splash.Close();
            MessageBox.Show("ClodHopper couldn't start:\n\n" + ex.Message, "ClodHopper", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        } finally { ClaudeAccounts.Splash.Close(); }
    }

    // Writes the scripts out once per version (a folder named after their hash).
    static string Unpack() {
        var asm = Assembly.GetExecutingAssembly();
        var data = Files.Select(f => {
            using (var s = asm.GetManifestResourceStream(f))
            using (var m = new MemoryStream()) { s.CopyTo(m); return m.ToArray(); }
        }).ToArray();
        string hash;
        using (var sha = SHA1.Create()) {
            foreach (var d in data) sha.TransformBlock(d, 0, d.Length, null, 0);
            sha.TransformFinalBlock(new byte[0], 0, 0);
            hash = BitConverter.ToString(sha.Hash).Replace("-", "").Substring(0, 12);
        }
        string local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (string.IsNullOrEmpty(local) || !Path.IsPathRooted(local)) local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (string.IsNullOrEmpty(local) || !Path.IsPathRooted(local)) local = Path.GetTempPath();
        string root = Path.Combine(local, "ClaudeAccountSwitcher", "app");
        string dir = Path.Combine(root, hash);
        if (!File.Exists(Path.Combine(dir, ".complete"))) {
            string tmp = dir + "." + Guid.NewGuid().ToString("N") + ".tmp";
            Directory.CreateDirectory(Path.Combine(tmp, "fonts"));
            for (int i = 0; i < Files.Length; i++) File.WriteAllBytes(Path.Combine(tmp, Files[i]), data[i]);
            File.WriteAllText(Path.Combine(tmp, ".complete"), "");
            try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }   // only partly there
            try { Directory.Move(tmp, dir); }
            catch (IOException) { try { Directory.Delete(tmp, true); } catch { } }   // another copy got there first
        }
        // Older versions that are no longer used.
        foreach (var old in Directory.GetDirectories(root)) {
            if (string.Equals(old, dir, StringComparison.OrdinalIgnoreCase)) continue;
            try { Directory.Delete(old, true); } catch { }
        }
        return dir;
    }
}
'@

# What the first picture (Splash.cs) is drawn from: the window's own colours, shapes
# and words, as outlines, so drawing it needs neither WPF nor the font.
function Get-SplashData {
    Add-Type -AssemblyName PresentationCore, WindowsBase
    $app = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Claude-Accounts.ps1'))
    $inv = [Globalization.CultureInfo]::InvariantCulture
    function Find-Text([string]$Pattern) { $m = [regex]::Match($app, $Pattern); if (-not $m.Success) { throw "Not found in Claude-Accounts.ps1: $Pattern" }; $m.Groups }
    function Get-Outline([string]$Name, $Geometry) {
        $flat = $Geometry.GetFlattenedPathGeometry(0.01, 'Absolute')
        $parts = foreach ($fig in $flat.Figures) {
            $pts = @($fig.StartPoint) + @($fig.Segments | ForEach-Object { if ($_ -is [System.Windows.Media.PolyLineSegment]) { $_.Points } else { $_.Point } })
            ($pts | ForEach-Object { $_.X.ToString('0.###', $inv) + ' ' + $_.Y.ToString('0.###', $inv) }) -join ' '
        }
        (@($Name, [int]($flat.FillRule -eq 'Nonzero')) + @($parts)) -join '|'
    }
    foreach ($c in 'Bg', 'CardBg', 'Text', 'Line', 'Groove', 'Sky', 'Hill', 'SkyText', 'Paper', 'Ink', 'Logo') {
        $m = Find-Text "\b$c\s*=\s*'(#\w{6})', '(#\w{6})'"; "color|$c|$($m[1].Value)|$($m[2].Value)"
    }
    $shapes = [ordered]@{
        logo   = 'x:Name="LogoMark"[^>]*Data="([^"]+)"'
        sun    = 'Data="([^"]+)">\s*<Path\.RenderTransform>\s*<TransformGroup><RotateTransform x:Name="SunTurn"'
        hill   = '<Path Fill="\{DynamicResource Hill\}" Stretch="Fill"[^>]*Data="([^"]+)"'
        front  = '<Path Fill="\{DynamicResource Bg\}" Stretch="Fill"[^>]*Data="([^"]+)"'
        person = 'x:Name="LeftMove"[\s\S]*?Data="([^"]+)"'
        bubble = 'x:Name="BubbleAMove"[\s\S]*?Data="([^"]+)"'
    }
    foreach ($k in $shapes.Keys) { Get-Outline $k ([System.Windows.Media.Geometry]::Parse((Find-Text $shapes[$k])[1].Value)) }
    $family = New-Object System.Windows.Media.FontFamily ([Uri]"$PSScriptRoot\fonts\"), './#Hanken Grotesk'
    $name = Find-Text 'Text="(ClodHopper)" FontSize="(\d+)"'
    $head = Find-Text 'FontSize="(\d+)"[^>]*>([^<]+)<LineBreak/>([^<]+)</TextBlock>'
    foreach ($x in @('name', $name[1].Value, $name[2].Value, 'SemiBold'), @('head1', $head[2].Value, $head[1].Value, 'Normal'), @('head2', $head[3].Value, $head[1].Value, 'Normal'), @('accounts', 'Accounts', 14, 'SemiBold')) {
        $face = New-Object System.Windows.Media.Typeface ($family, 'Normal', $x[3], 'Normal')
        $ft = New-Object System.Windows.Media.FormattedText ($x[1], $inv, 'LeftToRight', $face, $x[2], [System.Windows.Media.Brushes]::Black)
        Get-Outline $x[0] $ft.BuildGeometry((New-Object System.Windows.Point 0, 0))
    }
}

$outDir = Split-Path -Parent $Out
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
$work = Join-Path $env:TEMP ('ClaudeAccountsBuild-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $cs = Join-Path $work 'Program.cs'
    $v = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Claude-Accounts.ps1')), "script:Version = '(\d+\.\d+\.\d+)'").Groups[1].Value
    if (-not $v) { throw 'The version in Claude-Accounts.ps1 was not found.' }
    [System.IO.File]::WriteAllText($cs, $source.Replace('@version', $v))
    [System.IO.File]::WriteAllLines((Join-Path $work 'splash.txt'), [string[]]@(Get-SplashData))
    # The core's own C#, compiled here: on some PCs it can't be (see ClaudeAccountsCore.ps1).
    $m = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ClaudeAccountsCore.ps1')), "(?s)ScannerSource = @'\r?\n(.*?)\n'@")
    if (-not $m.Success) { throw 'The C# in ClaudeAccountsCore.ps1 was not found.' }
    [System.IO.File]::WriteAllText((Join-Path $work 'Core.cs'), $m.Groups[1].Value)
    $dll = Join-Path $work 'ClaudeAccountsCore.dll'
    $p = Start-Process -FilePath $csc -ArgumentList '/nologo', '/target:library', '/optimize+', "/out:`"$dll`"", "`"$(Join-Path $work 'Core.cs')`"" -NoNewWindow -Wait -PassThru -RedirectStandardOutput (Join-Path $work 'out.txt')
    if ($p.ExitCode -ne 0) { throw ("Build failed:`n" + (Get-Content (Join-Path $work 'out.txt') -Raw)) }
    $res = @(('/resource:"{0}",splash.txt' -f (Join-Path $work 'splash.txt')), ('/resource:"{0}",ClaudeAccountsCore.dll' -f $dll)) + @($files | ForEach-Object { '/resource:"{0}",{1}' -f (Join-Path $PSScriptRoot $_), $_ })
    $argsList = @('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
        ('/out:"{0}"' -f $Out),
        ('/win32icon:"{0}"' -f (Join-Path $PSScriptRoot 'ClaudeAccounts.ico')),
        ('/r:"{0}"' -f $sma), '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll', '/r:System.Core.dll') + $res + @("`"$cs`"", ('"{0}"' -f (Join-Path $PSScriptRoot 'Native.cs')), ('"{0}"' -f (Join-Path $PSScriptRoot 'Splash.cs')))
    $p = Start-Process -FilePath $csc -ArgumentList $argsList -NoNewWindow -Wait -PassThru -RedirectStandardOutput (Join-Path $work 'out.txt')
    if ($p.ExitCode -ne 0) { throw ("Build failed:`n" + (Get-Content (Join-Path $work 'out.txt') -Raw)) }
    "Built $Out ($([int]((Get-Item -LiteralPath $Out).Length / 1KB)) KB)"
    $license = Join-Path (Split-Path $PSScriptRoot) 'LICENSE'
    if (Test-Path -LiteralPath $license) {      # not in the copies the tests build
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $zipPath = [System.IO.Path]::ChangeExtension($Out, 'scripts.zip')
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        $zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
        try {
            foreach ($f in $files + 'Native.cs') { [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $PSScriptRoot $f), $f.Replace('\', '/')) }
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $license, 'LICENSE')
        } finally { $zip.Dispose() }
        "Built $zipPath ($([int]((Get-Item -LiteralPath $zipPath).Length / 1KB)) KB)"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
