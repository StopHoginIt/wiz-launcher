# Opens the real app in preview mode (made-up accounts), clicks through every tab and the account
# menu, and saves screenshots. Fails if it doesn't start or shows an error. Needs a Windows desktop;
# GitHub runs it on Windows PowerShell 5.1 and keeps the pictures with the run.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\smoke.ps1 -Out shots
param([string]$Out = 'shots')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type -Namespace Smoke -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
[void][Smoke.Native]::SetProcessDPIAware()
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).ProviderPath
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'WizLauncher.ps1'
$UIA = [System.Windows.Automation.AutomationElement]
$tree = [System.Windows.Automation.TreeScope]

function Get-Windows($p) { @($UIA::RootElement.FindAll($tree::Children, (New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $p.Id)))) }
function Save-Shot([string]$name, $rect) {
    $b = New-Object System.Drawing.Bitmap([int]$rect.Width, [int]$rect.Height)
    $g = [System.Drawing.Graphics]::FromImage($b)
    $g.CopyFromScreen([int]$rect.X, [int]$rect.Y, 0, 0, $b.Size); $g.Dispose()
    $b.Save((Join-Path $Out "$name.png")); $b.Dispose()
}
# An error message box is a window of the app that isn't the main window.
function Assert-NoError($p, [string]$when) {
    if ($p.HasExited) { throw "Wiz Launcher closed ($when)." }
    foreach ($w in Get-Windows $p) {
        $texts = @($w.FindAll($tree::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::Text))) | ForEach-Object { $_.Current.Name })
        $bad = $texts | Where-Object { $_ -match 'Something went wrong|hit an error|could not start' }
        if ($bad) { Save-Shot 'error' $w.Current.BoundingRectangle; throw "Error ($when): $bad" }
    }
}

$env:WIZ_REHOSTED = '1'
$p = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$script`" -Preview" -PassThru
try {
    $main = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $main -and $sw.Elapsed.TotalSeconds -lt 60) {
        Start-Sleep -Milliseconds 500
        Assert-NoError $p 'starting'
        $main = Get-Windows $p | Where-Object { $_.Current.Name -match '^Wiz Launcher \d' } | Select-Object -First 1
    }
    if (-not $main) { throw 'The main window did not open within 60 seconds.' }
    [void][Smoke.Native]::SetForegroundWindow([IntPtr]$main.Current.NativeWindowHandle)
    Start-Sleep -Seconds 1
    foreach ($name in 'Launch', 'Accounts', 'Windows', 'Settings') {
        $tab = $main.FindFirst($tree::Descendants, (New-Object System.Windows.Automation.AndCondition((New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)), (New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, $name)))))
        if (-not $tab) { throw "There is no $name tab." }
        $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
        Start-Sleep -Milliseconds 800
        Assert-NoError $p "$name tab"
        Save-Shot $name.ToLower() $main.Current.BoundingRectangle
        if ($name -eq 'Launch') {
            $row = $main.FindFirst($tree::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, 'Alt 1')))
            $r = $row.Current.BoundingRectangle
            [void][Smoke.Native]::SetCursorPos([int]($r.X + 60), [int]($r.Y + $r.Height / 2))
            [Smoke.Native]::mouse_event(8, 0, 0, 0, [IntPtr]::Zero); [Smoke.Native]::mouse_event(16, 0, 0, 0, [IntPtr]::Zero)
            Start-Sleep -Seconds 1
            Assert-NoError $p 'account menu'
            Save-Shot 'launch-menu' $main.Current.BoundingRectangle
            $item = $UIA::RootElement.FindFirst($tree::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, 'Restart and log in again...')))
            if (-not $item) { throw 'Right-clicking an account did not open its menu.' }
            [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
            Start-Sleep -Milliseconds 300
        }
        Write-Host "PASS  $name tab"
    }
    # Only on GitHub's throwaway machine: does Windows accept the taskbar setting, and take it back?
    if ($env:GITHUB_ACTIONS) {
        $cs = [regex]::Match([IO.File]::ReadAllText($script), "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value
        Add-Type -TypeDefinition $cs -ReferencedAssemblies 'System.Core' -IgnoreWarnings
        $was = [WizWin]::GetTaskbarState()
        [WizWin]::SetTaskbarState($was -bxor 1); Start-Sleep -Seconds 2; $changed = [WizWin]::GetTaskbarState()
        [WizWin]::SetTaskbarState($was); Start-Sleep -Seconds 2; $back = [WizWin]::GetTaskbarState()
        Write-Host "Taskbar state: $was, changed to $changed, back to $back (explorer running: $([bool](Get-Process explorer -ErrorAction SilentlyContinue)))"
        if (($changed -band 1) -eq ($was -band 1) -or $back -ne $was) { throw 'The taskbar setting did not change and change back.' }
        Write-Host 'PASS  taskbar auto-hide on and off'
    }
    [void]$p.CloseMainWindow()
    $main.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()
    if (-not $p.WaitForExit(15000)) { throw 'Wiz Launcher did not close.' }
    Write-Host 'PASS  opens and closes without an error'
} finally { if (-not $p.HasExited) { $p.Kill() } }
