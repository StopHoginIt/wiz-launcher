# A full launch on Windows with a stand-in game: the real app unlocks a made-up vault, starts two
# game windows, types the logins, shows the progress strip, hides the taskbar and puts it back.
# Only runs on GitHub's throwaway machine, because it takes over the taskbar and the app's lock.
param([string]$Out = 'shots')
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { Write-Host 'Skipped: this test only runs on GitHub.'; exit 0 }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).ProviderPath
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'WizLauncher.ps1'
$tmp = Join-Path $env:TEMP ('wiz-launch-' + [Guid]::NewGuid().ToString('N'))
$bin = Join-Path $tmp 'Wizard101\Bin'; $data = Join-Path $tmp 'AppData\WizLauncher'
New-Item -ItemType Directory -Force -Path $bin, $data | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Security
$text = [IO.File]::ReadAllText($script)
$cs = [regex]::Match($text, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value
Add-Type -TypeDefinition $cs -ReferencedAssemblies 'System.Core', 'System.Windows.Forms', 'System.Drawing' -IgnoreWarnings

# ---- the stand-in game: a window of the game's class that writes down what is typed into it
$game = @'
using System; using System.IO; using System.Runtime.InteropServices;
public static class Game {
    delegate IntPtr Proc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct WC { public uint style; public Proc proc; public int a, b; public IntPtr inst, icon, cursor, brush; public string menu, name; }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr h; public uint m; public IntPtr w, l; public uint t; public int x, y; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern ushort RegisterClassW(ref WC c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowExW(uint ex, string c, string t, uint s, int x, int y, int w, int h, IntPtr p, IntPtr m, IntPtr i, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern int GetMessageW(out MSG m, IntPtr h, uint a, uint b);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
    [DllImport("user32.dll")] static extern void PostQuitMessage(int c);
    static string file; static Proc keep = P;
    static IntPtr P(IntPtr h, uint m, IntPtr w, IntPtr l) {
        if (m == 0x0102) File.AppendAllText(file, ((char)w.ToInt64()).ToString());
        if (m == 0x0100) File.AppendAllText(file, "<" + w.ToInt64() + ">");
        if (m == 0x0002) { PostQuitMessage(0); return IntPtr.Zero; }
        return DefWindowProcW(h, m, w, l);
    }
    public static void Main() {
        file = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "typed-" + System.Diagnostics.Process.GetCurrentProcess().Id + ".txt");
        WC c = new WC(); c.proc = keep; c.name = "Wizard Graphical Client"; c.brush = new IntPtr(6);
        RegisterClassW(ref c);
        CreateWindowExW(0, c.name, "Wizard101", 0x10CF0000, 10, 10, 500, 400, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        MSG g; while (GetMessageW(out g, IntPtr.Zero, 0, 0) > 0) DispatchMessageW(ref g);
    }
}
'@
Add-Type -TypeDefinition $game -OutputAssembly (Join-Path $bin 'WizardGraphicalClient.exe') -OutputType WindowsApplication

# ---- made-up accounts, unlocked automatically, launched as soon as the app opens
$master = 'Test master 1'
$json = '[{"Label":"Main","Username":"demo1","Password":"Pass one"},{"Label":"Alt 1","Username":"demo2","Password":"Pass two"}]'
[IO.File]::WriteAllText((Join-Path $data 'vault.dat'), [WizVault]::Encrypt($json, $master))
$key = [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($master), [Text.Encoding]::UTF8.GetBytes('WizLauncher-remember-v1'), 'CurrentUser'))
$set = @{ BinPath = $bin; RememberKey = $key; CheckGameUpdates = $false; CheckAppUpdates = $false; ShortcutOffered = $true; LaunchOnStart = $true; HideTaskbar = $true; LoginWaitSeconds = 2; Checked = @('Main', 'Alt 1') }
$scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$set.Placed = @{ 'Alt 1' = "0,300,$($scr.Width),$($scr.Height),0,0" }      # dragged to the left side
[IO.File]::WriteAllText((Join-Path $data 'settings.json'), ($set | ConvertTo-Json))
$log = Join-Path $data 'launcher.log'
function Read-Log { if ([IO.File]::Exists($log)) { try { [IO.File]::ReadAllText($log) } catch { '' } } else { '' } }
function Save-Shot([string]$name) {
    $r = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $b = New-Object System.Drawing.Bitmap($r.Width, $r.Height); $g = [System.Drawing.Graphics]::FromImage($b)
    $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $g.Dispose(); $b.Save((Join-Path $Out "$name.png")); $b.Dispose()
}
$failed = 0
function Check([string]$name, $ok, [string]$detail = '') { if ($ok) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name $detail"; $script:failed++ } }

Add-Type 'using System; using System.Runtime.InteropServices; public static class Diag { [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string c, string t); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h); [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l); public static IntPtr Find(string t) { IntPtr h = FindWindowW(null, t); return IsWindowVisible(h) ? h : IntPtr.Zero; } }'
$taskbar = [WizWin]::GetTaskbarState()
$oldAppData = $env:APPDATA
$env:WIZ_REHOSTED = '1'; $env:APPDATA = Join-Path $tmp 'AppData'
$p = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script`"" -PassThru
$env:APPDATA = $oldAppData
try {
    $strip = $false; $hidden = $false
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 90 -and -not $p.HasExited -and (Read-Log) -notmatch 'All 2 account|Finished:|Error:') {
        Start-Sleep -Milliseconds 300
        if (-not $strip -and (Read-Log) -match 'Alt 1 - waiting') {
            $h = [Diag]::Find('Wiz Launcher progress'); $strip = $h -ne [IntPtr]::Zero
            $hidden = ([WizWin]::GetTaskbarState() -band 1) -eq 1
            Save-Shot 'launching'
        }
    }
    Start-Sleep -Seconds 1
    Save-Shot 'launched'
    $all = Read-Log
    Check 'both accounts launched' ($all -match 'All 2 account\(s\) launched and arranged') $all
    Check 'progress strip was on screen while launching' $strip
    Check 'taskbar set to auto-hide while playing' $hidden
    $typed = @(Get-ChildItem -LiteralPath $bin -Filter 'typed-*.txt' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) } | Sort-Object)
    Check 'each login went to its own window' (($typed -join '|') -ceq 'demo1<9>Pass one<13>|demo2<9>Pass two<13>') ($typed -join '|')
    $titles = @([WizWin]::GetHandles() | ForEach-Object { [WizWin]::GetTitle($_) } | Sort-Object)
    Check 'windows are named after their accounts' (($titles -join '|') -eq 'Wizard101 - Alt 1|Wizard101 - Main') ($titles -join '|')
    Check 'windows are borderless' (-not @([WizWin]::GetHandles() | Where-Object { -not [WizWin]::IsBorderless($_) }))
    $alt = @([WizWin]::GetHandles() | Where-Object { [WizWin]::GetTitle($_) -eq 'Wizard101 - Alt 1' })[0]
    $at = [WizWin]::GetRect($alt)
    Check 'a dragged account opens at its own place' ($at[0] -eq 0 -and $at[1] -eq 300) ($at -join ',')
    Check 'no passwords or usernames in the log' ($all -notmatch 'demo1|demo2|Pass one|Pass two')
    foreach ($h in [WizWin]::GetHandles()) { [WizWin]::CloseWindow($h) }
    $sw.Restart(); while ($sw.Elapsed.TotalSeconds -lt 15 -and [WizWin]::GetTaskbarState() -ne $taskbar) { Start-Sleep -Milliseconds 300 }
    Check 'taskbar put back when the games close' ([WizWin]::GetTaskbarState() -eq $taskbar) "$([WizWin]::GetTaskbarState()) instead of $taskbar"
    $ver = [regex]::Match($text, "(?m)^\`$AppVersion = '([^']+)'").Groups[1].Value
    [void][Diag]::PostMessageW([Diag]::Find("Wiz Launcher $ver"), 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    Check 'closes cleanly' ($p.WaitForExit(15000))
} finally {
    if (-not $p.HasExited) { $p.Kill() }
    Get-Process WizardGraphicalClient -ErrorAction SilentlyContinue | Stop-Process -Force
    [WizWin]::SetTaskbarState($taskbar)
}
if ($failed) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All launch checks passed'
