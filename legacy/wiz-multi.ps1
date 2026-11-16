<#
  Wizard101 multi-account launcher

  What it does:
    - Starts one Wizard101 client per account, straight at the login screen (skips the patcher).
    - Types each account's username and password into its own window, the same way
      wiz-q-launcher / WizWalker do it (window keystroke messages). No game memory is read
      or changed and no game files are touched.
    - Renames each window ("Wizard101 - Main") and tiles them in a grid.

  Where your logins live:
    Saved with Windows' built-in encryption (DPAPI) in %APPDATA%\WizMulti\<label>.xml.
    Only your Windows account on this PC can decrypt them. Nothing is stored in plain text.

  Usage (or use the .bat files next to this script):
    wiz-multi.ps1 -Setup              enter/replace logins for every account
    wiz-multi.ps1 -Setup -Only Alt2   redo a single account
    wiz-multi.ps1                     launch and log in all accounts
    wiz-multi.ps1 -Only Main,Alt1     launch just those accounts
    wiz-multi.ps1 -Arrange            re-tile Wizard101 windows that are already open
#>
param(
    [switch]$Setup,
    [switch]$Arrange,
    [string[]]$Only
)

# ======================= Settings: edit these =======================
# One label per account. Labels are just names for you; your usernames are saved
# encrypted during -Setup, not here. Order = launch order and grid position.
$Accounts = @('Main', 'Alt1', 'Alt2', 'Alt3')

# Wizard101 Bin folder. The first one that exists is used.
$WizBinCandidates = @(
    'C:\ProgramData\KingsIsle Entertainment\Wizard101\Bin',
    'C:\Program Files (x86)\Steam\steamapps\common\Wizard101\Bin'
)

# EU players: 'login.eu.wizard101.com'
$LoginServer = 'login.us.wizard101.com'
$LoginPort   = 12000

$LoginWaitSeconds     = 6    # wait after the window appears before typing. Raise if login is typed too early.
$WindowTimeoutSeconds = 45   # give up on a client if no window appears in this time
$BetweenLaunchSeconds = 2    # pause before starting the next client
$TabMethod            = 'KeyPress'  # how Tab and Enter are sent to the login screen: 'KeyPress' or 'Char'
$KeyDelayMs           = 15   # pause between typed characters
$RenameWindows        = $true
$TileWindows          = $true
$ResizeWindows        = $false  # $true stretches windows to fill the grid, but that throws off the game's mouse.
                                # Leave $false and pick a matching resolution in the game's settings instead.
# ===================================================================

$ErrorActionPreference = 'Stop'
trap {
    Write-Host ''
    Write-Host "Something went wrong: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "At line $($_.InvocationInfo.ScriptLineNumber) of wiz-multi.ps1" -ForegroundColor Red
    Read-Host 'Press Enter to close'
    exit 1
}
Write-Host 'Wizard101 multi-account launcher' -ForegroundColor Cyan
$CredDir = Join-Path $env:APPDATA 'WizMulti'
$script:HadProblem = $false

if ($Only) { $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$Selected = if ($Only) { @($Accounts | Where-Object { $Only -contains $_ }) } else { $Accounts }
if ($Only) {
    foreach ($o in $Only) {
        if ($Accounts -notcontains $o) { Write-Warning "'$o' is not in the `$Accounts list at the top of the script."; $script:HadProblem = $true }
    }
}

function Get-CredPath([string]$label) { Join-Path $CredDir "$label.xml" }

function Invoke-Setup([string[]]$labels) {
    New-Item -ItemType Directory -Force -Path $CredDir | Out-Null
    Write-Host 'Tip: to paste, press Ctrl+V or right-click in this window. The password stays hidden while you paste/type it.'
    foreach ($label in $labels) {
        Write-Host ''
        Write-Host "Wizard101 login for '$label'  (leave the username blank to skip)" -ForegroundColor Yellow
        $user = (Read-Host '  Username').Trim()
        if (-not $user) { Write-Host "  Skipped $label"; continue }
        $pass = Read-Host '  Password' -AsSecureString
        if ($pass.Length -eq 0) { Write-Host "  No password entered, skipped $label"; continue }
        New-Object System.Management.Automation.PSCredential($user, $pass) | Export-Clixml -Path (Get-CredPath $label)
        Write-Host "  Saved $label" -ForegroundColor Green
    }
}

if ($Setup) {
    Invoke-Setup $Selected
    Read-Host 'Done. Press Enter to close'
    return
}

# ---- Win32 helpers ----
if (-not ('WizWin' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class WizWin {
    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageW(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowTextW(IntPtr hWnd, string text);
    [DllImport("user32.dll")] public static extern bool EnableWindow(IntPtr hWnd, bool enable);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

    private const string WizClass = "Wizard Graphical Client";
    private const uint WM_CHAR = 0x0102;

    public static List<IntPtr> GetHandles() {
        List<IntPtr> found = new List<IntPtr>();
        EnumProc cb = delegate (IntPtr h, IntPtr l) {
            StringBuilder sb = new StringBuilder(64);
            GetClassNameW(h, sb, 64);
            if (sb.ToString() == WizClass) found.Add(h);
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        GC.KeepAlive(cb);
        return found;
    }

    public static string GetTitle(IntPtr h) {
        StringBuilder sb = new StringBuilder(256);
        GetWindowTextW(h, sb, 256);
        return sb.ToString();
    }

    public static void TypeChar(IntPtr h, int c) {
        SendMessageW(h, WM_CHAR, new IntPtr(c), IntPtr.Zero);
    }

    public static void TypeText(IntPtr h, string text, int delayMs) {
        foreach (char c in text) {
            TypeChar(h, (int)c);
            if (delayMs > 0) System.Threading.Thread.Sleep(delayMs);
        }
    }

    // Press and release a key (no WM_CHAR), e.g. Tab = vk 0x09, scan 0x0F
    public static void KeyPress(IntPtr h, int vk, int scan) {
        long down = 1L | ((long)scan << 16);
        long up = down | (1L << 30) | (1L << 31);
        SendMessageW(h, 0x0100, new IntPtr(vk), new IntPtr(down));
        System.Threading.Thread.Sleep(30);
        SendMessageW(h, 0x0101, new IntPtr(vk), new IntPtr(up));
    }
}
'@
}
[WizWin]::SetProcessDPIAware() | Out-Null
Add-Type -AssemblyName System.Windows.Forms
$Area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea

function Move-ToSlot([IntPtr]$hwnd, [int]$index, [int]$count) {
    if ($count -lt 1) { return }
    $cols = [int][math]::Ceiling([math]::Sqrt($count))
    $rows = [int][math]::Ceiling($count / $cols)
    $w = [int][math]::Floor($Area.Width / $cols)
    $h = [int][math]::Floor($Area.Height / $rows)
    $x = $Area.X + ($index % $cols) * $w
    $y = $Area.Y + [int][math]::Floor($index / $cols) * $h
    [WizWin]::ShowWindow($hwnd, 9) | Out-Null                       # SW_RESTORE
    $flags = 0x0044                       # NOZORDER | SHOWWINDOW
    if (-not $ResizeWindows) { $flags = $flags -bor 0x0001 }   # NOSIZE: move only
    [WizWin]::SetWindowPos($hwnd, [IntPtr]::Zero, $x, $y, $w, $h, $flags) | Out-Null
}

function Get-LabelFromTitle([string]$title) {
    if ($title -like 'Wizard101 - *') { return $title.Substring(12) }
    return $null
}

if ($Arrange) {
    $handles = @([WizWin]::GetHandles())
    if ($handles.Count -eq 0) { Write-Host 'No Wizard101 windows are open.'; Read-Host 'Press Enter to close'; return }
    # Known accounts keep their own spot; any other windows fill the remaining spots.
    $taken = @{}
    $unknown = @()
    foreach ($h in $handles) {
        $i = [array]::IndexOf($Accounts, (Get-LabelFromTitle ([WizWin]::GetTitle($h))))
        if ($i -ge 0 -and -not $taken.ContainsKey($i)) { $taken[$i] = $h } else { $unknown += $h }
    }
    $count = [math]::Max($Accounts.Count, $handles.Count)
    $slot = 0
    foreach ($h in $unknown) {
        while ($taken.ContainsKey($slot)) { $slot++ }
        $taken[$slot] = $h
    }
    foreach ($k in $taken.Keys) { Move-ToSlot $taken[$k] $k $count }
    Write-Host "Arranged $($handles.Count) window(s)."
    return
}

# ---- Launch ----
$WizBin = $WizBinCandidates | Where-Object { Test-Path (Join-Path $_ 'WizardGraphicalClient.exe') } | Select-Object -First 1
if (-not $WizBin) {
    Write-Host 'Could not find WizardGraphicalClient.exe. Edit $WizBinCandidates at the top of wiz-multi.ps1.' -ForegroundColor Red
    Read-Host 'Press Enter to close'
    return
}
$Exe = Join-Path $WizBin 'WizardGraphicalClient.exe'

$missing = @($Selected | Where-Object { -not (Test-Path (Get-CredPath $_)) })
if ($missing.Count -gt 0) {
    Write-Host "No saved login yet for: $($missing -join ', '). Let's add them now."
    Invoke-Setup $missing
}

foreach ($label in $Selected) {
    $credFile = Get-CredPath $label
    if (-not (Test-Path $credFile)) { Write-Warning "Skipping $label (no saved login)."; $script:HadProblem = $true; continue }

    try {
        $cred = Import-Clixml -Path $credFile
        $user = $cred.UserName.TrimStart('\')
        $pass = $cred.GetNetworkCredential().Password

        Write-Host "Starting $label..."
        $before = @([WizWin]::GetHandles())
        Start-Process -FilePath $Exe -ArgumentList @('-L', $LoginServer, "$LoginPort") -WorkingDirectory $WizBin | Out-Null

        $hwnd = $null
        $deadline = (Get-Date).AddSeconds($WindowTimeoutSeconds)
        while (-not $hwnd -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
            $hwnd = [WizWin]::GetHandles() | Where-Object { $before -notcontains $_ } | Select-Object -First 1
        }
        if (-not $hwnd) { throw "no Wizard101 window appeared within $WindowTimeoutSeconds seconds" }

        # Block mouse/keyboard input on that window while the login is typed, like wiz-q-launcher does.
        [WizWin]::EnableWindow($hwnd, $false) | Out-Null
        try {
            Start-Sleep -Seconds $LoginWaitSeconds
            [WizWin]::TypeText($hwnd, $user, $KeyDelayMs)
            Start-Sleep -Milliseconds 300
            if ($TabMethod -eq 'Char') { [WizWin]::TypeChar($hwnd, 9) } else { [WizWin]::KeyPress($hwnd, 0x09, 0x0F) }   # Tab
            Start-Sleep -Milliseconds 300
            [WizWin]::TypeText($hwnd, $pass, $KeyDelayMs)
            Start-Sleep -Milliseconds 300
            if ($TabMethod -eq 'Char') { [WizWin]::TypeChar($hwnd, 13) } else { [WizWin]::KeyPress($hwnd, 0x0D, 0x1C) }  # Enter
        }
        finally {
            [WizWin]::EnableWindow($hwnd, $true) | Out-Null
        }
        $pass = $null

        if ($RenameWindows) { [WizWin]::SetWindowTextW($hwnd, "Wizard101 - $label") | Out-Null }
        if ($TileWindows)   { Move-ToSlot $hwnd ([array]::IndexOf($Accounts, $label)) $Accounts.Count }
        Write-Host "  $label logged in." -ForegroundColor Green
    }
    catch {
        Write-Warning "$label failed: $($_.Exception.Message)"
        $script:HadProblem = $true
    }

    Start-Sleep -Seconds $BetweenLaunchSeconds
}

if ($script:HadProblem) { Read-Host 'Finished with problems (see above). Press Enter to close' }
