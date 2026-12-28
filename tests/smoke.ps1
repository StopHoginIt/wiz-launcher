# Opens the real app in preview mode (made-up accounts), clicks through every tab and the account
# menu, and saves screenshots. Fails if it doesn't start or shows an error. Needs a Windows desktop;
# GitHub runs it on Windows PowerShell 5.1 and keeps the pictures with the run.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\smoke.ps1 -Out shots
param([string]$Out = 'shots')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Smoke -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, int[] r);
[DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out int pid);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr h, System.Text.StringBuilder s, int n);
private delegate bool Cb(IntPtr h, IntPtr l);
[DllImport("user32.dll")] private static extern bool EnumWindows(Cb cb, IntPtr l);
public class Win { public IntPtr Handle; public string Title; public int X, Y, Width, Height; }
public static System.Collections.Generic.List<Win> Windows(int pid) {
    var list = new System.Collections.Generic.List<Win>();
    EnumWindows(delegate(IntPtr h, IntPtr l) {
        int p; GetWindowThreadProcessId(h, out p);
        if (p != pid || !IsWindowVisible(h)) return true;
        var t = new System.Text.StringBuilder(256); GetWindowTextW(h, t, 256);
        int[] r = new int[4]; GetWindowRect(h, r);
        list.Add(new Win { Handle = h, Title = t.ToString(), X = r[0], Y = r[1], Width = r[2] - r[0], Height = r[3] - r[1] });
        return true;
    }, IntPtr.Zero);
    return list;
}
'@
[void][Smoke.Native]::SetProcessDPIAware()
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).ProviderPath
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'WizLauncher.ps1'

function Get-Windows($p) { @([Smoke.Native]::Windows($p.Id)) }
function Save-Shot([string]$name, $rect) {
    $b = New-Object System.Drawing.Bitmap([int]$rect.Width, [int]$rect.Height)
    $g = [System.Drawing.Graphics]::FromImage($b)
    $g.CopyFromScreen([int]$rect.X, [int]$rect.Y, 0, 0, $b.Size); $g.Dispose()
    $b.Save((Join-Path $Out "$name.png")); $b.Dispose()
}
# Every message of the app is a box titled just "Wiz Launcher"; preview mode shouldn't show any here.
function Assert-NoError($p, [string]$when) {
    if ($p.HasExited) { throw "Wiz Launcher closed ($when)." }
    $box = Get-Windows $p | Where-Object { $_.Title -eq 'Wiz Launcher' } | Select-Object -First 1
    if ($box) { Save-Shot 'error' $box; throw "Wiz Launcher showed a message ($when); see error.png." }
}

$env:WIZ_REHOSTED = '1'
$p = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script`" -Preview" -PassThru
try {
    $main = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $main -and $sw.Elapsed.TotalSeconds -lt 60) {
        Start-Sleep -Milliseconds 500
        Assert-NoError $p 'starting'
        $main = Get-Windows $p | Where-Object { $_.Title -match '^Wiz Launcher \d' } | Select-Object -First 1
    }
    if (-not $main) { throw 'The main window did not open within 60 seconds.' }
    [void][Smoke.Native]::SetForegroundWindow($main.Handle)
    Start-Sleep -Seconds 1
    $box = $main
    foreach ($name in 'Launch', 'Accounts', 'Windows', 'Settings') {
        if ($name -ne 'Launch') { [System.Windows.Forms.SendKeys]::SendWait('^{TAB}') }       # next tab
        Start-Sleep -Milliseconds 900
        Assert-NoError $p "$name tab"
        Save-Shot $name.ToLower() $box
        if ($name -eq 'Launch') {
            # right-click the second account
            $before = @(Get-Windows $p).Count
            [void][Smoke.Native]::SetCursorPos([int]($box.X + $box.Width * 0.15), [int]($box.Y + $box.Height * 0.33))
            [Smoke.Native]::mouse_event(8, 0, 0, 0, [IntPtr]::Zero); [Smoke.Native]::mouse_event(16, 0, 0, 0, [IntPtr]::Zero)
            Start-Sleep -Seconds 1
            Assert-NoError $p 'account menu'
            Save-Shot 'launch-menu' $box
            if (@(Get-Windows $p).Count -le $before) { throw "Right-clicking an account did not open its menu. Windows: $((Get-Windows $p | ForEach-Object { '[{0}] {1},{2} {3}x{4}' -f $_.Title, $_.X, $_.Y, $_.Width, $_.Height }) -join '; ')" }
            [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
            Start-Sleep -Milliseconds 400
        }
        if ($name -eq 'Windows') {
            # drag the first account in the picture of the screen to the bottom right corner of the picture
            $x = [int]($box.X + $box.Width * 0.12); $y = [int]($box.Y + $box.Height * 0.36)
            [void][Smoke.Native]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
            [Smoke.Native]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
            foreach ($i in 1..10) { [void][Smoke.Native]::SetCursorPos($x + $i * 20, $y + $i * 10); Start-Sleep -Milliseconds 60 }
            Assert-NoError $p 'dragging an account'
            Save-Shot 'windows-dragging' $box
            [Smoke.Native]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 700
            Assert-NoError $p 'dropping an account'
            Save-Shot 'windows-dropped' $box
            # the drop was saved: the link to undo it is there now
            Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
            $named = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Put everyone back on the grid')
            if (-not [System.Windows.Automation.AutomationElement]::FromHandle($main.Handle).FindFirst('Descendants', $named)) { throw 'Dragging an account in the picture changed nothing.' }
        }
        Write-Host "PASS  $name tab"
    }
    # Only on GitHub's throwaway machine: does Windows accept the taskbar setting, and take it back?
    if ($env:GITHUB_ACTIONS) {
        $cs = [regex]::Match([IO.File]::ReadAllText($script), "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value
        Add-Type -TypeDefinition $cs -ReferencedAssemblies 'System.Core', 'System.Windows.Forms', 'System.Drawing' -IgnoreWarnings
        $was = [WizWin]::GetTaskbarState()
        [WizWin]::SetTaskbarState($was -bxor 1); Start-Sleep -Seconds 2; $changed = [WizWin]::GetTaskbarState()
        [WizWin]::SetTaskbarState($was); Start-Sleep -Seconds 2; $back = [WizWin]::GetTaskbarState()
        Write-Host "Taskbar state: $was, changed to $changed, back to $back (explorer running: $([bool](Get-Process explorer -ErrorAction SilentlyContinue)))"
        if (($changed -band 1) -eq ($was -band 1) -or $back -ne $was) { throw 'The taskbar setting did not change and change back.' }
        Write-Host 'PASS  taskbar auto-hide on and off'
    }
    [void][Smoke.Native]::PostMessageW($main.Handle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)       # WM_CLOSE
    if (-not $p.WaitForExit(15000)) { throw 'Wiz Launcher did not close.' }
    Write-Host 'PASS  opens and closes without an error'
} finally { if (-not $p.HasExited) { $p.Kill() } }
