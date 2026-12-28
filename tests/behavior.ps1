# Behavior tests: runs the app's own functions against made-up files and game windows. Nothing here
# touches a real vault, the game, the taskbar or the network. GitHub runs it on Windows PowerShell 5.1.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\behavior.ps1
$ErrorActionPreference = 'Stop'
$text = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'WizLauncher.ps1'))
$failed = 0
function Check([string]$name, $ok, [string]$detail = '') {
    if ($ok) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name $detail"; $script:failed++ }
}

# ---- the app's functions, with the real vault code and a pretend WizWin (no real windows)
$ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$null)
foreach ($f in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
$cs = [regex]::Match($text, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value.Replace('public static class WizWin {', 'public static class WizWinReal {')
$fake = @'
public class FakeWindow { public string Title = ""; public int Pid; public int[] Rect = new int[] { 0, 0, 800, 600 }; public string Typed = ""; public bool Closes = true, Min = false; }
public static class WizWin {
    public static Dictionary<long, FakeWindow> W = new Dictionary<long, FakeWindow>();
    public static List<IntPtr> Order = new List<IntPtr>();
    public static Dictionary<long, int[]> Placed = new Dictionary<long, int[]>();
    public static int Taskbar = 2, TaskbarSets = 0; public static bool TitleWorks = true, TypingWorks = true;
    public static void Reset() { W.Clear(); Order.Clear(); Placed.Clear(); Taskbar = 2; TaskbarSets = 0; TitleWorks = true; TypingWorks = true; }
    public static void Add(long h, string title, int pid) { FakeWindow f = new FakeWindow(); f.Title = title; f.Pid = pid; W[h] = f; Order.Add(new IntPtr(h)); }
    public static void Drop(long h) { W.Remove(h); Order.Remove(new IntPtr(h)); }
    public static List<IntPtr> GetHandles() { return new List<IntPtr>(Order); }
    public static string GetTitle(IntPtr h) { return W[h.ToInt64()].Title; }
    public static int GetPid(IntPtr h) { return W[h.ToInt64()].Pid; }
    public static bool SetTitle(IntPtr h, string t) { if (TitleWorks) W[h.ToInt64()].Title = t; return TitleWorks; }
    public static bool IsWindow(IntPtr h) { return W.ContainsKey(h.ToInt64()); }
    public static bool IsIconic(IntPtr h) { return W[h.ToInt64()].Min; }
    public static bool IsBorderless(IntPtr h) { return true; }
    public static bool EnableWindow(IntPtr h, bool e) { return true; }
    public static int[] GetRect(IntPtr h) { return W[h.ToInt64()].Rect; }
    public static int[] GetClientSize(IntPtr h) { int[] r = W[h.ToInt64()].Rect; return new int[] { r[2], r[3] }; }
    public static void Place(IntPtr h, int x, int y, int w, int hh, bool b) { W[h.ToInt64()].Min = false; Placed[h.ToInt64()] = new int[] { x, y, w, hh }; }
    public static bool TypeText(IntPtr h, string t, int d) { if (TypingWorks) W[h.ToInt64()].Typed += t; return TypingWorks; }
    public static bool PressTab(IntPtr h) { return true; }
    public static bool PressEnter(IntPtr h) { return true; }
    public static void CloseWindow(IntPtr h) { if (W[h.ToInt64()].Closes) Drop(h.ToInt64()); }
    public static void Flash(IntPtr h) { }
    public static int GetTaskbarState() { return Taskbar; }
    public static void SetTaskbarState(int s) { Taskbar = s; TaskbarSets++; }
}
'@
# (PowerShell 7 on Linux has no window library, so the progress strip's class is left out)
$cs = [regex]::Replace($cs, '(?s)public class WizStrip.*$', '')
if ($PSVersionTable.PSEdition -eq 'Core') { Add-Type -TypeDefinition ($cs + "`n" + $fake) -IgnoreWarnings }
else { Add-Type -TypeDefinition ($cs + "`n" + $fake) -ReferencedAssemblies 'System.Core' -IgnoreWarnings }

# Constants and default settings, taken from the script itself.
foreach ($st in $ast.EndBlock.Statements) {
    if ($st -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { continue }
    if ($st.Left.Extent.Text -match '^\$(TitlePrefix|GameSettingFiles|Layouts|FallbackResolutions|WindowWaitSec|LoginServer|LoginPort|script:Defaults|script:PidLabels|script:LoginState|script:TaskbarDone|script:Stage)$') { . ([scriptblock]::Create($st.Extent.Text)) }
}
# Things that need a real window
function Px([int]$v) { $v }
function Write-Log([string]$t) { [void]$script:Log.Add($t) }
function Set-Progress { }
function Update-AccountStatus { }
function Wait-UI([int]$ms) { if ($script:StopAt -and $ms -ge $script:StopAt) { throw (New-Object System.OperationCanceledException 'Stopped.') } }
function Invoke-Busy([scriptblock]$job) { $script:Busy = $true; try { & $job | Out-Null } catch [System.OperationCanceledException] { Write-Log 'Stopped.' } finally { $script:Busy = $false } }
function Confirm-YesNo([string]$t) { [void]$script:Asked.Add($t); $script:YesNo }
function Read-YesNoCancel([string]$t) { [void]$script:Asked.Add($t); $script:YesNoCancel }
function Show-MasterDialog([string]$mode) { [void]$script:Asked.Add($mode); if ($script:Dialogs.Count) { $r = $script:Dialogs[0]; $script:Dialogs.RemoveAt(0); $r } }
function Protect-Text([string]$t) { 'key:' + $t }
function Unprotect-Text([string]$t) { if ($t -like 'key:*') { $t.Substring(4) } }
$screen = [pscustomobject]@{ DeviceName = 'D1'; Primary = $true
    Bounds = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1080 }; WorkingArea = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1040 } }
function Get-TargetScreen { $script:screen }
function Start-Process { $script:NextPid++; $id = $script:NextPid; [WizWin]::Add(1000 + $id, 'Wizard101', $id); [pscustomobject]@{ Id = $id; HasExited = $false } }

$Preview = $false
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('wiz-tests-' + [Guid]::NewGuid().ToString('N'))
function Reset {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    foreach ($d in 'data', 'game/Bin', 'app') { New-Item -ItemType Directory -Force -Path (Join-Path $tmp $d) | Out-Null }
    $script:DataDir = Join-Path $tmp 'data'; $script:VaultPath = Join-Path $DataDir 'vault.dat'; $script:SettingsPath = Join-Path $DataDir 'settings.json'
    $script:BackupDir = Join-Path $DataDir 'backup'; $script:OldCredDir = Join-Path $tmp 'none'; $script:Bin = Join-Path $tmp 'game/Bin'
    [IO.File]::WriteAllText((Join-Path $Bin 'WizardGraphicalClient.exe'), 'x')
    $script:S = [ordered]@{}; foreach ($k in $script:Defaults.Keys) { $script:S[$k] = $script:Defaults[$k] }
    $script:S.SavedLayout = @{}; $script:S.Placed = @{}; $script:S.CheckGameUpdates = $false; $script:S.BinPath = $script:Bin
    $script:Log = New-Object System.Collections.ArrayList; $script:Asked = New-Object System.Collections.ArrayList; $script:Dialogs = New-Object System.Collections.ArrayList
    $script:StartupNotes = New-Object System.Collections.ArrayList; $script:Accounts = New-Object System.Collections.ArrayList
    $script:Master = $null; $script:PidLabels = @{}; $script:LoginState = @{}; $script:Stage = @{}; $script:TaskbarDone = $false; $script:Busy = $false
    $script:StopAt = 0; $script:YesNo = $false; $script:YesNoCancel = 'Cancel'; $script:NextPid = 100; $script:MainForm = [pscustomobject]@{ Handle = [IntPtr]::Zero }
    [WizWin]::Reset(); [WizVault]::Forget()
}
function Add-Accounts([int]$n) { foreach ($i in 1..$n) { [void]$script:Accounts.Add([pscustomobject]@{ Label = "A$i"; Username = "user$i"; Password = "pw$i" }) } }
function Text([string]$p) { [IO.File]::ReadAllText($p) }

try {
    # ---- 1: a drive that isn't there
    Reset
    $gone = @(foreach ($c in 'Q', 'V', 'W', 'Y') { if (-not (Test-Path -LiteralPath "${c}:\")) { $c } })[0] + ':\Games\Wizard101\Bin'
    Check 'missing drive: resolving the folder gives "not found"' ((Resolve-WizBin $gone) -eq '')
    function Find-WizBin { '' }
    $script:S.BinPath = $gone; Save-Settings; $script:S.BinPath = ''
    Import-Settings
    Check 'missing drive: settings still load, the old folder is remembered' ($script:S.BinPath -eq '' -and $script:S.LastBinPath -eq $gone) "$($script:S.BinPath)|$($script:S.LastBinPath)"
    $script:S.LastBinPath = $Bin; Save-Settings
    Import-Settings
    Check 'missing drive: found again when it is back' ($script:S.BinPath -eq $Bin -and $script:S.LastBinPath -eq '')

    # ---- 2: vault.dat gone, backup there
    Reset; Add-Accounts 2; $script:Master = 'password1'; Save-Vault; Save-Vault
    Check 'vault: several accounts survive a save and open' ((Open-Vault 'password1') -eq 'ok' -and $script:Accounts.Count -eq 2 -and $script:Accounts[1].Password -eq 'pw2')
    Check 'vault: a wrong password is refused' ((Open-Vault 'Password1') -eq 'wrong')
    [IO.File]::Delete($VaultPath)
    Check 'missing vault: Cancel closes and changes nothing' (-not (Initialize-Vault) -and [IO.File]::Exists("$VaultPath.bak") -and -not [IO.File]::Exists($VaultPath))
    $script:YesNoCancel = 'Yes'; [void]$script:Dialogs.Add(@{ Password = 'password1'; Remember = $false; Forgot = $false })
    Check 'missing vault: Yes brings the accounts back' ((Initialize-Vault) -and $script:Accounts.Count -eq 2)
    [IO.File]::Delete($VaultPath); $script:YesNoCancel = 'No'; [void]$script:Dialogs.Add(@{ Password = 'password2'; Remember = $false; Forgot = $false })
    Check 'missing vault: No starts over and keeps the backup' ((Initialize-Vault) -and $script:Accounts.Count -eq 0 -and @(Get-ChildItem -LiteralPath $DataDir -Filter 'vault.dat.old-*').Count -eq 1)
    Reset; [void]$script:Dialogs.Add(@{ Password = 'password1'; Remember = $true; Forgot = $false })
    Check 'first run: no question about a backup' ((Initialize-Vault) -and $script:Asked.Count -eq 1 -and $script:S.RememberKey)

    # A vault made by version 0.4.1 must always open.
    [IO.File]::WriteAllText($VaultPath, 'WZV1:200000:X/3pvze7iJhuZtBlv3hriA==:pod8h5ROUbyi+KBKmRnEnA==:r6AGv0CS2RIQ+QBsPFidvDR7ObxGj5aH7b7ffMeEiBCL+UfL0Ve5WTnARYdz0BoD1Q/VgD/026CCK1GjLeyfCLVObFciiXyFsmhtsh3phtuLpgNorJd447e3yv8wtBmwG9TMoAM3yH96szOPpr6aJeyLSq1B6eEsBLS10vxdUSYGtOhr0CrzPIYaeevpdf7u:65xhwN1kj6r6CK2PwUc871Nb49LXVUpUyrdf6tWENtQ=')
    Check 'a vault from 0.4.1 opens' ((Open-Vault 'Test master 1') -eq 'ok' -and $script:Accounts.Count -eq 2 -and $script:Accounts[0].Label -eq 'Main' -and $script:Accounts[1].Username -eq 'demo2')

    # ---- 10: Forgot it?, then Cancel
    Reset; Add-Accounts 1; $script:Master = 'password1'; Save-Vault; $before = Text $VaultPath; $script:YesNo = $true
    [void]$script:Dialogs.Add(@{ Forgot = $true }); [void]$script:Dialogs.Add($null); [void]$script:Dialogs.Add(@{ Password = 'password1'; Remember = $false; Forgot = $false })
    Check 'forgot, then cancel: back at the password prompt, accounts intact' ((Initialize-Vault) -and (Text $VaultPath) -ceq $before -and $script:Accounts.Count -eq 1)
    [void]$script:Dialogs.Add(@{ Forgot = $true }); [void]$script:Dialogs.Add(@{ Password = 'password2'; Remember = $false; Forgot = $false })
    Check 'forgot: starts over and keeps the old file' ((Initialize-Vault) -and $script:Accounts.Count -eq 0 -and @(Get-ChildItem -LiteralPath $DataDir -Filter 'vault.dat.forgotten-*').Count -eq 1 -and (Open-Vault 'password2') -eq 'ok')

    # ---- 11: damaged settings, good backup
    Reset; $script:S.RememberKey = 'key:abc'; $script:S.Layout = '2x1'; Save-Settings; Save-Settings
    [IO.File]::WriteAllText($SettingsPath, '{"BinPath": "C:\\x", "Lay')
    $script:S.RememberKey = ''; $script:S.Layout = 'Auto'; Import-Settings
    Check 'damaged settings: the backup is used' ($script:S.RememberKey -eq 'key:abc' -and $script:S.Layout -eq '2x1')
    Save-Settings
    Check 'damaged settings: the backup stays good' ((Text "$SettingsPath.bak") -match 'key:abc' -and [IO.File]::Exists("$SettingsPath.bad"))
    Set-RememberKey $false
    Check 'turning automatic unlock off leaves no key behind' (-not (@(Get-ChildItem -LiteralPath $DataDir -Filter 'settings*') | Where-Object { (Text $_.FullName) -match 'key:' }) -and -not [IO.File]::Exists("$SettingsPath.bad"))
    foreach ($p in $SettingsPath, "$SettingsPath.bak") { [IO.File]::WriteAllText($p, '') }
    Import-Settings
    Check 'damaged settings and backup: defaults, no crash' ($script:StartupNotes[-1] -match 'default settings')

    # ---- 3 and 4: a login that didn't finish
    Reset; Add-Accounts 2; $script:S.AutoResolution = $false; $script:StopAt = 6000
    Invoke-Launch @($Accounts[0]) $false
    Check 'stop during login: the window still belongs to its account' ((Get-OpenLabels) -contains 'A1' -and (Get-StatusText 'A1') -eq 'Login not sent')
    $script:StopAt = 0; Invoke-Launch @($Accounts[0]) $false
    Check 'launch again, answer No: no second copy' ([WizWin]::Order.Count -eq 1 -and $script:Asked[-1] -match "didn't finish")
    $script:YesNo = $true; Invoke-Launch @($Accounts[0]) $false
    Check 'launch again, answer Yes: one window, logged in' ([WizWin]::Order.Count -eq 1 -and (Get-StatusText 'A1') -eq 'Login sent' -and [WizWin]::W[1102].Typed -ceq 'user1pw1')
    $n = $script:Asked.Count; Invoke-Launch @($Accounts[0], $Accounts[1]) $false
    Check 'a finished login is skipped without a question' ([WizWin]::Order.Count -eq 2 -and $script:Asked.Count -eq $n)
    Restart-Account $Accounts[1]
    Check 'restart and log in again: closes and starts that account only' ([WizWin]::Order.Count -eq 2 -and [WizWin]::IsWindow([IntPtr]1102) -and -not [WizWin]::IsWindow([IntPtr]1103))
    Reset; Add-Accounts 1; $script:S.AutoResolution = $false; [WizWin]::TitleWorks = $false
    Invoke-Launch @($Accounts[0]) $false; Invoke-Launch @($Accounts[0]) $false
    Check 'title could not be set: still no second copy' ([WizWin]::Order.Count -eq 1)
    Reset; Add-Accounts 1; $script:S.AutoResolution = $false; [WizWin]::TypingWorks = $false
    Invoke-Launch @($Accounts[0]) $false
    Check 'typing failed: says so' ((Get-StatusText 'A1') -eq 'Login not sent' -and ($script:Log -join ' ') -match "Didn't start: A1")

    Check 'typing failed: the account can be tried again' ($script:RetryAccounts.Count -eq 1 -and $script:RetryAccounts[0].Label -eq 'A1')

    # ---- 5: save layout
    Reset; $script:S.SavedLayout = @{ A1 = '1,1,800,600,1'; A2 = '2,2,800,600,1' }
    $r = Save-WindowLayout
    Check 'save layout with nothing open keeps the old one' ($r.Saved -eq 0 -and $script:S.SavedLayout.Count -eq 2)
    [WizWin]::Add(1, 'Wizard101 - A1', 11); [WizWin]::W[1].Rect = [int[]](50, 60, 800, 600); [void](Save-WindowLayout)
    Check 'save layout with one open updates only that one' ($script:S.SavedLayout.A1 -eq '50,60,800,600,1' -and $script:S.SavedLayout.A2 -eq '2,2,800,600,1')

    # ---- 7: tiles don't depend on which window was clicked last
    Reset; Add-Accounts 4; $script:S.Layout = '2x1'
    [WizWin]::Add(1, 'Wizard101 - A1', 11); [WizWin]::Add(3, 'Wizard101 - A3', 13)
    [void](Invoke-Arrange); $a = [WizWin]::Placed[1][0]; $b = [WizWin]::Placed[3][0]
    [WizWin]::Order.Reverse(); [void](Invoke-Arrange)
    Check 'arrange keeps windows in place' ($a -lt $b -and [WizWin]::Placed[1][0] -eq $a -and [WizWin]::Placed[3][0] -eq $b)

    # ---- accounts dragged to their own place (made-up 4K screen: 2x2 tiles, 1920x1080 windows)
    $small = $screen
    $script:screen = [pscustomobject]@{ DeviceName = 'D1'; Primary = $true
        Bounds = [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2160 }; WorkingArea = [pscustomobject]@{ X = 0; Y = 0; Width = 3840; Height = 2100 } }
    Reset; Add-Accounts 2
    $script:S.Layout = '2x2'
    [IO.File]::WriteAllText((Join-Path $Bin 'Capabilities.log'), "<List name=`"Resolutions`">`r`n<Item>800x600</Item>`r`n<Item>1920x1080</Item>`r`n</List>")
    function At([int]$i) { $p = @(Get-PictureItems | Where-Object { $_.Label -eq "A$i" })[0]; "$($p.X),$($p.Y)" }
    Check 'drag: nothing moved yet, both on the grid' ((At 1) -eq '0,0' -and (At 2) -eq '1920,0') "$(At 1) $(At 2)"
    $items = @(Get-PictureItems); $a2 = $items[1]; $others = @($items[0])
    $xy = Get-SnappedPlace 40 1060 1920 1080 $others 60
    Check 'drag: snaps to the screen edge and under the other window' ($xy[0] -eq 0 -and $xy[1] -eq 1080) "$xy"
    $xy = Get-SnappedPlace 700 500 1920 1080 $others 60
    Check 'drag: free placement away from any edge' ($xy[0] -eq 700 -and $xy[1] -eq 500) "$xy"
    $xy = Get-SnappedPlace -900 9000 1920 1080 $others 60
    Check 'drag: never leaves the screen' ($xy[0] -eq 0 -and $xy[1] -eq 1080) "$xy"
    [WizWin]::Add(1, 'Wizard101 - A1', 11); [WizWin]::Add(2, 'Wizard101 - A2', 12)
    foreach ($h in 1, 2) { [WizWin]::W[$h].Rect = [int[]](0, 0, 1920, 1080) }
    Complete-Drop $a2 0 1080 $null
    Check 'drop: only that window moves, right away' ([WizWin]::Placed.Count -eq 1 -and ([WizWin]::Placed[2] -join ',') -eq '0,1080,0,0') "$([WizWin]::Placed[2])"
    $script:S.Placed = @{}; Import-Settings
    [WizWin]::Placed.Clear(); [void](Invoke-Arrange)
    Check 'drop: remembered, and used by Arrange' ((At 2) -eq '0,1080' -and ([WizWin]::Placed[2] -join ',') -eq '0,1080,0,0' -and [WizWin]::Placed.Count -eq 2) "$(At 2) $([WizWin]::Placed[2])"
    $items = @(Get-PictureItems); $i1 = $items | Where-Object { $_.Label -eq 'A1' }; $i2 = $items | Where-Object { $_.Label -eq 'A2' }
    $t = Get-SwapTarget 100 900 1920 1080 @($i2)
    Check 'drop on another account finds it, next to it does not' ($t.Label -eq 'A2' -and -not (Get-SwapTarget 0 500 1920 1080 @($i2)))
    Complete-Drop $i1 100 900 $t
    Check 'drop on another account swaps them' ((At 1) -eq '0,1080' -and (At 2) -eq "$($i1.X),$($i1.Y)") "$(At 1) $(At 2)"
    Rename-AccountRefs 'A1' 'Zed'; $Accounts[0].Label = 'Zed'
    Check 'a renamed account keeps its place' ($script:S.Placed['Zed'] -eq '0,1080,3840,2160,0,1080' -and -not $script:S.Placed.ContainsKey('A1'))
    $Accounts[0].Label = 'A1'; $script:S.Placed = @{ A1 = '1920,1080,3840,2160,0,0' }
    [WizWin]::Reset(); $script:S.AutoResolution = $false; Invoke-Launch @($Accounts[0]) $false
    Check 'a launched account goes to its own place' ((@([WizWin]::Placed.Values)[0] -join ',') -eq '1920,1080,0,0') "$(@([WizWin]::Placed.Values)[0])"
    $script:screen = $small
    Check 'a smaller screen: scaled and kept on the screen' ((At 1) -eq '960,480' -or (At 1) -eq '960,540') (At 1)
    [IO.File]::WriteAllText($SettingsPath, '{"Placed":{"A1":"5,5,100,100,0,0","A2":"nonsense","A3":"1,1,0,0,0,0"}}'); Import-Settings
    Check 'damaged places in the settings are ignored' ($script:S.Placed.Count -eq 1 -and $script:S.Placed['A1'] -eq '5,5,100,100,0,0')

    # what the first independent testers found
    $script:screen = [pscustomobject]@{ DeviceName = 'D2'; Primary = $false        # left of the main screen
        Bounds = [pscustomobject]@{ X = -2880; Y = -100; Width = 2880; Height = 1620 }; WorkingArea = [pscustomobject]@{ X = -2880; Y = -100; Width = 2880; Height = 1580 } }
    Reset; Add-Accounts 4
    [IO.File]::WriteAllText((Join-Path $Bin 'Capabilities.log'), "<List name=`"Resolutions`">`r`n<Item>800x600</Item>`r`n<Item>1366x768</Item>`r`n</List>")
    function Item([int]$i) { @(Get-PictureItems | Where-Object { $_.Label -eq "A$i" })[0] }
    $a3 = Item 3; $was = At 2
    Complete-Drop (Item 2) -2880 752 $a3
    Check 'swap into a screen corner: the corner wins, the other one takes the old place' ((At 2) -eq '-2880,752' -and (At 3) -eq $was) "$(At 2) $(At 3)"
    [WizWin]::Add(2, 'Wizard101 - A2', 12); [WizWin]::Add(1, 'Wizard101 - A1', 11); [WizWin]::W[1].Rect = [int[]](0, 0, 1366, 768); [WizWin]::W[2].Rect = [int[]](0, 0, 800, 600)
    [void](Invoke-Arrange)
    Check 'a smaller window stays in its corner, in the picture and with Arrange' ((At 2) -eq '-2880,920' -and ([WizWin]::Placed[2] -join ',') -eq '-2880,920,0,0') "$(At 2) $([WizWin]::Placed[2])"
    Reset; Add-Accounts 4; $script:S.Layout = '2x1'
    [WizWin]::Add(3, 'Wizard101 - A3', 13); [WizWin]::Add(4, 'Wizard101 - A4', 14)
    Check 'more accounts than tiles: the open ones are in the picture' ((@(Get-PictureItems | ForEach-Object { $_.Label }) -join ',') -eq 'A3,A4')
    $script:S.Layout = '2x2'; $i = Item 3
    Complete-Drop $i -2880 -100 $null; $n = $script:S.Placed.Count; Complete-Drop (Item 3) $i.X $i.Y $null
    Check 'back on its own tile: on the grid again' ($n -eq 1 -and $script:S.Placed.Count -eq 0)
    Complete-Drop $i $i.X $i.Y $null
    Check 'dropped where it was: nothing is saved' ($script:S.Placed.Count -eq 0)
    foreach ($h in 3, 4) { [WizWin]::W[$h].Rect = [int[]](0, 0, 1366, 768) }
    $t1 = Item 1; $script:S.Placed = @{}; Set-AccountPlace 'A3' $t1.X $t1.Y $t1.W $t1.H
    Check 'a game without login does not cover a placed one' ((Get-FreeSlot (Get-WindowSlots 4).Taken 4) -eq 1)
    Set-AccountPlace 'A4' ($t1.X + 200) $t1.Y $t1.W $t1.H
    Check 'overlapping places are reported' ((@(Get-PlacedOverlap @(Get-PictureItems)) | Sort-Object) -join ',' -eq 'A3,A4')
    $script:S.Placed = @{}; $big = Item 3; $big.X = 0; $big.Y = 0; $big.W = 1366; $big.H = 768
    Check 'a big window can be swapped with a smaller one' ((Get-SwapTarget 0 0 1366 768 @([pscustomobject]@{ Label = 'S'; X = 100; Y = 50; W = 800; H = 600 })).Label -eq 'S')
    $script:S.Layout = '2x1'; [WizWin]::Add(1, 'Wizard101 - A1', 11); [WizWin]::W[1].Rect = [int[]](0, 0, 1366, 768); [void](Invoke-Arrange)
    # A1 and A3 share the first tile; dragging A4 out of the second one frees it for A3
    [WizWin]::Placed.Clear(); Complete-Drop (Item 4) -2880 752 $null
    $q = Item 3; $r = [WizWin]::Placed[3]
    Check 'more open accounts than tiles: every window goes where the picture shows it' ($r -and $q.X -eq $r[0] + [math]::Max(0, [int][math]::Floor(($r[2] - 1366) / 2)) -and -not [WizWin]::Placed.ContainsKey(1)) "$($q.X) $r"
    Set-AccountPlace 'A1' -1514 752 1366 768
    [WizWin]::W[1].Rect = [int[]](0, 0, 2000, 1200); [WizWin]::W[1].Min = $true; [void](Invoke-Arrange)
    Check 'a minimized window comes back completely on the screen' (([WizWin]::Placed[1] -join ',') -eq '-2000,320,0,0') "$([WizWin]::Placed[1])"
    $script:S.SavedLayout = @{ Keys = '1,1,800,600,1' }; [void](Save-WindowLayout)
    Check 'an account named Keys keeps its saved position' ($script:S.SavedLayout['Keys'] -eq '1,1,800,600,1' -and $script:S.SavedLayout.Count -eq 4)
    $script:screen = $small

    # ---- 8: undo only the video values
    Reset; $cfg = Join-Path $Bin 'config.xml'
    $xml = "<A>`r`n<Resolution TYPE=`"STR`">1920x1080</Resolution><IsFullscreen TYPE=`"INT`">1</IsFullscreen><WindowedX TYPE=`"INT`">-5</WindowedX><WindowedY TYPE=`"INT`">7</WindowedY><Music TYPE=`"INT`">50</Music></A>"
    [IO.File]::WriteAllText($cfg, $xml, (New-Object Text.UTF8Encoding($true)))
    $missing = @(Set-GameVideo 800 600 10 20)
    Check 'auto-resolution writes the four values' ($missing.Count -eq 0 -and (Text $cfg) -match '800x600' -and (Text $cfg) -match '<IsFullscreen TYPE="INT">0<' -and (Text $cfg) -match '<WindowedY TYPE="INT">20<')
    [IO.File]::WriteAllText($cfg, (Text $cfg).Replace('>50<', '>80<'), (New-Object Text.UTF8Encoding($true)))
    [void](Restore-GameSettings)
    Check 'undo puts back the video values and keeps the rest' ((Text $cfg) -ceq $xml.Replace('>50<', '>80<') -and [IO.File]::ReadAllBytes($cfg)[0] -eq 0xEF)

    # ---- 9: an update that fails half-way
    foreach ($fail in 'WizLauncher.ps1', 'Wiz Launcher.bat') {
        Reset; $ScriptPath = Join-Path $tmp 'app/WizLauncher.ps1'; $bat = Join-Path $tmp 'app/Wiz Launcher.bat'
        [IO.File]::WriteAllText($ScriptPath, 'old script'); [IO.File]::WriteAllText($bat, 'old bat')
        function Test-UpdateScript { '' }; function Test-UpdateBat { $true }
        function Move-AppFileNew([string]$path) { if ((Split-Path -Leaf $path) -eq $fail) { [IO.File]::WriteAllText($path, 'ha'); throw (New-Object IO.IOException 'disk error') }; [IO.File]::Copy("$path.new", $path, $true) }
        $msg = ''; try { Install-AppUpdate @{ Version = '9.9.9'; Script = 'new'; Bat = 'new' } } catch { $msg = $_.Exception.Message }
        Check "failed update ($fail): both files are put back" ((Text $ScriptPath) -eq 'old script' -and (Text $bat) -eq 'old bat' -and $msg -match 'Nothing was changed') $msg
    }

    # ---- hide the taskbar while playing
    Reset; Add-Accounts 1; $script:S.AutoResolution = $false
    Invoke-Launch @($Accounts[0]) $false; Update-TaskbarHide
    Check 'taskbar: off by default, never touched' ([WizWin]::TaskbarSets -eq 0)
    $script:S.HideTaskbar = $true; Update-TaskbarHide
    Check 'taskbar: hidden while a game is open, old state saved first' ([WizWin]::Taskbar -eq 3 -and (Text $SettingsPath) -match '"TaskbarBefore":\s*"2"')
    Update-TaskbarHide; [WizWin]::Taskbar = 2; Update-TaskbarHide
    Check 'taskbar: turning it back on by hand is respected' ([WizWin]::Taskbar -eq 2)
    [WizWin]::Taskbar = 3; [WizWin]::Drop(1101); Update-TaskbarHide
    Check 'taskbar: put back when the last game closes' ([WizWin]::Taskbar -eq 2 -and $script:S.TaskbarBefore -eq '')
    [WizWin]::Taskbar = 3; $script:S.TaskbarBefore = '2'; $script:TaskbarDone = $false; Update-TaskbarHide
    Check 'taskbar: put back at the next start after a crash' ([WizWin]::Taskbar -eq 2)
    [WizWin]::Taskbar = 1; [WizWin]::TaskbarSets = 0; [WizWin]::Add(5, 'Wizard101', 5); Update-TaskbarHide; [WizWin]::Drop(5); Update-TaskbarHide
    Check 'taskbar: someone who always auto-hides keeps that' ([WizWin]::Taskbar -eq 1 -and [WizWin]::TaskbarSets -eq 0)
} finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } }

if ($failed) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All behavior checks passed'
