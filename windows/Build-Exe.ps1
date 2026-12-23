#requires -Version 5.1
<#
  Builds "ClodHopper.exe": one file with the app's scripts and icon
  inside, so it runs from anywhere. It uses only what ships with Windows (the
  .NET Framework C# compiler and Windows PowerShell 5.1).

  The exe unpacks its scripts to %LOCALAPPDATA%\ClaudeAccountSwitcher\app\<version>
  and runs the window inside its own process (no console, its own taskbar
  icon). Run this again after changing any of the scripts.

  Usage:  powershell -ExecutionPolicy Bypass -File Build-Exe.ps1 [-Out <path>]
#>
param([string]$Out = (Join-Path (Split-Path $PSScriptRoot) 'dist\ClodHopper.exe'))
$ErrorActionPreference = 'Stop'

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$sma = [System.Management.Automation.PSObject].Assembly.Location
$files = 'Claude-Accounts.ps1', 'ClaudeAccountsCore.ps1', 'ClaudeAccountsWorker.ps1', 'ClaudeAccounts.ico', 'fonts\HankenGrotesk-Regular.ttf', 'fonts\HankenGrotesk-SemiBold.ttf', 'fonts\OFL.txt'
foreach ($f in $files + 'Native.cs') { if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $f))) { throw "Missing $f next to this script." } }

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
[assembly: AssemblyVersion("1.5.0.0")]
[assembly: AssemblyFileVersion("1.5.0.0")]

static class Program {
    static readonly string[] Files = { "Claude-Accounts.ps1", "ClaudeAccountsCore.ps1", "ClaudeAccountsWorker.ps1", "ClaudeAccounts.ico", @"fonts\HankenGrotesk-Regular.ttf", @"fonts\HankenGrotesk-SemiBold.ttf", @"fonts\OFL.txt" };

    [STAThread]
    static int Main(string[] args) {
        // .NET treats an exe built this way as an old one and refuses long paths (\\?\...).
        AppContext.SetSwitch("Switch.System.IO.UseLegacyPathHandling", false);
        AppContext.SetSwitch("Switch.System.IO.BlockLongPaths", false);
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
            MessageBox.Show("ClodHopper couldn't start:\n\n" + ex.Message, "ClodHopper", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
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

$outDir = Split-Path -Parent $Out
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
$work = Join-Path $env:TEMP ('ClaudeAccountsBuild-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $cs = Join-Path $work 'Program.cs'
    [System.IO.File]::WriteAllText($cs, $source)
    $res = @($files | ForEach-Object { '/resource:"{0}",{1}' -f (Join-Path $PSScriptRoot $_), $_ })
    $argsList = @('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
        ('/out:"{0}"' -f $Out),
        ('/win32icon:"{0}"' -f (Join-Path $PSScriptRoot 'ClaudeAccounts.ico')),
        ('/r:"{0}"' -f $sma), '/r:System.Windows.Forms.dll', '/r:System.Core.dll') + $res + @("`"$cs`"", ('"{0}"' -f (Join-Path $PSScriptRoot 'Native.cs')))
    $p = Start-Process -FilePath $csc -ArgumentList $argsList -NoNewWindow -Wait -PassThru -RedirectStandardOutput (Join-Path $work 'out.txt')
    if ($p.ExitCode -ne 0) { throw ("Build failed:`n" + (Get-Content (Join-Path $work 'out.txt') -Raw)) }
    "Built $Out ($([int]((Get-Item -LiteralPath $Out).Length / 1KB)) KB)"
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
