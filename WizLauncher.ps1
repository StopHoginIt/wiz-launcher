<#
  Wiz Launcher - Wizard101 multi-account launcher (US)

  - Quick Launch: start the game straight to the login screen (skips the patcher).
  - Launch selected accounts and log in automatically (keystrokes sent to each
    window, the same way you would type them; no WizWalker, no memory reading).
  - Accounts encrypted with a master password (AES-256 + PBKDF2).
  - Window grid layouts, borderless windows, auto-resolution, save/restore layouts.

  Everything it changes in the game folder is the same video settings you can
  change in the game's Options (Resolution, Fullscreen, window position).
  The originals are backed up the first time.

  Data folder: %APPDATA%\WizLauncher
#>

$ErrorActionPreference = 'Stop'
$ScriptPath = $PSCommandPath
trap {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show(("Wiz Launcher could not start:`n`n{0}`n`nLine {1}" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber), 'Wiz Launcher', 'OK', 'Error')
    exit 1
}
Set-StrictMode -Off

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security

# ============================================================ Win32 + crypto helpers
if (-not ('WizWin' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

public static class WizWin {
    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageW(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowTextW(IntPtr hWnd, string text);
    [DllImport("user32.dll")] public static extern bool EnableWindow(IntPtr hWnd, bool enable);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong32(IntPtr h, int idx);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern int SetWindowLong32(IntPtr h, int idx, int val);
    [DllImport("user32.dll")] private static extern bool AdjustWindowRectEx(ref RECT r, int style, bool menu, int exStyle);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr dlg, int id);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] private static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageW")] private static extern IntPtr SendMessageStr(IntPtr h, uint msg, IntPtr w, string l);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    private const string WizClass = "Wizard Graphical Client";
    private const uint WM_CHAR = 0x0102;
    private const int GWL_STYLE = -16;
    private const int GWL_EXSTYLE = -20;
    private const int WS_CAPTION = 0x00C00000;
    private const int WS_SYSMENU = 0x00080000;
    private const int WS_MINIMIZEBOX = 0x00020000;
    private const int WS_OVERLAPPEDWINDOW = 0x00CF0000;
    private const int WS_VISIBLE = 0x10000000;
    private const uint SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010, SWP_FRAMECHANGED = 0x0020, SWP_SHOWWINDOW = 0x0040;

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
            if (delayMs > 0) Thread.Sleep(delayMs);
        }
    }

    // Press and release a key (no WM_CHAR). Tab = vk 0x09 scan 0x0F, Enter = vk 0x0D scan 0x1C
    public static void KeyPress(IntPtr h, int vk, int scan) {
        long down = 1L | ((long)scan << 16);
        long up = down | (1L << 30) | (1L << 31);
        SendMessageW(h, 0x0100, new IntPtr(vk), new IntPtr(down));
        Thread.Sleep(30);
        SendMessageW(h, 0x0101, new IntPtr(vk), new IntPtr(up));
    }

    // ---- KingsIsle's official launcher (WizardLauncher.exe): a standard dialog with
    // username edit 1014, password edit 1015 and the Login/Play button 1012.
    private const int OfficialUser = 1014, OfficialPass = 1015, OfficialButton = 1012;

    public static IntPtr FindOfficialDialog(int[] pids) {
        IntPtr found = IntPtr.Zero;
        EnumProc cb = delegate (IntPtr h, IntPtr l) {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (Array.IndexOf(pids, (int)pid) < 0 || !IsWindowVisible(h)) return true;
            StringBuilder sb = new StringBuilder(64);
            GetClassNameW(h, sb, 64);
            if (sb.ToString() == "#32770" && GetDlgItem(h, OfficialUser) != IntPtr.Zero && GetDlgItem(h, OfficialButton) != IntPtr.Zero) {
                found = h; return false;
            }
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        GC.KeepAlive(cb);
        return found;
    }

    public static bool OfficialLoginReady(IntPtr dlg) {
        IntPtr u = GetDlgItem(dlg, OfficialUser), p = GetDlgItem(dlg, OfficialPass);
        return u != IntPtr.Zero && p != IntPtr.Zero && IsWindowVisible(u) && IsWindowVisible(p) && IsWindowEnabled(u);
    }

    public static string OfficialButtonText(IntPtr dlg) {
        IntPtr b = GetDlgItem(dlg, OfficialButton);
        return b == IntPtr.Zero ? "" : GetTitle(b);
    }

    public static bool OfficialButtonEnabled(IntPtr dlg) {
        IntPtr b = GetDlgItem(dlg, OfficialButton);
        return b != IntPtr.Zero && IsWindowEnabled(b) && IsWindowVisible(b);
    }

    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] private static extern IntPtr SetFocus(IntPtr h);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();

    // Masks the password box first (it has no password style of its own), then fills both boxes.
    // WM_SETTEXT on a single-line edit sends EN_CHANGE, which is what enables the Login button.
    public static void FillOfficialLogin(IntPtr dlg, string user, string pass) {
        IntPtr u = GetDlgItem(dlg, OfficialUser), p = GetDlgItem(dlg, OfficialPass);
        SendMessageW(p, 0x00CC, new IntPtr('*'), IntPtr.Zero);   // EM_SETPASSWORDCHAR
        SendMessageStr(u, 0x000C, IntPtr.Zero, user);             // WM_SETTEXT
        SendMessageStr(p, 0x000C, IntPtr.Zero, pass);
    }

    // Fallback 1: tell the dialog each box got and lost focus (clears the "Password..." placeholder state).
    public static void NotifyOfficialFocus(IntPtr dlg) {
        foreach (int id in new int[] { OfficialUser, OfficialPass }) {
            IntPtr e = GetDlgItem(dlg, id);
            SendMessageW(dlg, 0x0111, new IntPtr((0x0100 << 16) | id), e);   // EN_SETFOCUS
            SendMessageW(dlg, 0x0111, new IntPtr((0x0200 << 16) | id), e);   // EN_KILLFOCUS
        }
    }

    // Fallback 2: give each box real keyboard focus inside the launcher's own input thread.
    public static void FocusOfficialBoxes(IntPtr dlg) {
        uint pid;
        uint tid = GetWindowThreadProcessId(dlg, out pid), me = GetCurrentThreadId();
        if (!AttachThreadInput(me, tid, true)) return;
        try {
            SetFocus(GetDlgItem(dlg, OfficialPass)); Thread.Sleep(150);
            SetFocus(GetDlgItem(dlg, OfficialUser)); Thread.Sleep(150);
        } finally { AttachThreadInput(me, tid, false); }
    }

    // Same as clicking the button: WM_COMMAND / BN_CLICKED to the dialog.
    public static void PressOfficialButton(IntPtr dlg) {
        IntPtr b = GetDlgItem(dlg, OfficialButton);
        PostMessageW(dlg, 0x0111, new IntPtr(OfficialButton), b);
    }

    // x, y, width, height of the whole window
    public static int[] GetRect(IntPtr h) {
        RECT r; GetWindowRect(h, out r);
        return new int[] { r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top };
    }

    // width, height of the game picture inside the window
    public static int[] GetClientSize(IntPtr h) {
        RECT r; GetClientRect(h, out r);
        return new int[] { r.Right - r.Left, r.Bottom - r.Top };
    }

    public static bool IsBorderless(IntPtr h) {
        return (GetWindowLong32(h, GWL_STYLE) & WS_CAPTION) != WS_CAPTION;
    }

    // Center the window inside a cell without ever stretching the game picture.
    // Borderless: the title bar and borders are removed and the window is sized to exactly the game resolution.
    public static void Place(IntPtr h, int cx, int cy, int cw, int ch, bool borderless) {
        if (IsIconic(h)) ShowWindow(h, 9);
        int style = GetWindowLong32(h, GWL_STYLE);
        int ex = GetWindowLong32(h, GWL_EXSTYLE);
        bool hasCaption = (style & WS_CAPTION) == WS_CAPTION;
        int[] client = GetClientSize(h);
        int newStyle = style;
        int outW, outH;
        if (borderless) {
            newStyle = (style & ~WS_OVERLAPPEDWINDOW) | WS_VISIBLE;
            outW = client[0]; outH = client[1];
        } else if (hasCaption) {
            int[] r = GetRect(h);
            outW = r[2]; outH = r[3];
        } else {
            newStyle = style | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
            RECT r = new RECT(); r.Right = client[0]; r.Bottom = client[1];
            AdjustWindowRectEx(ref r, newStyle, false, ex);
            outW = r.Right - r.Left; outH = r.Bottom - r.Top;
        }
        if (newStyle != style) SetWindowLong32(h, GWL_STYLE, newStyle);
        int x = cx + Math.Max(0, (cw - outW) / 2);
        int y = cy + Math.Max(0, (ch - outH) / 2);
        SetWindowPos(h, IntPtr.Zero, x, y, outW, outH, SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    }
}

// Asks the Wizard101 patch server which game build is current, the same first
// question KingsIsle's own launcher and the game client ask (MSG_LATEST_FILE_LIST_V2).
// Read-only: no login, nothing is downloaded.
public static class WizPatch {
    private static byte[] ReadExact(System.Net.Sockets.NetworkStream s, int n) {
        byte[] b = new byte[n];
        int off = 0;
        while (off < n) {
            int r = s.Read(b, off, n - off);
            if (r <= 0) throw new Exception("The patch server closed the connection.");
            off += r;
        }
        return b;
    }

    private static byte[] ReadFrame(System.Net.Sockets.NetworkStream s) {
        byte[] h = ReadExact(s, 4);
        if (BitConverter.ToUInt16(h, 0) != 0xF00D) throw new Exception("Unexpected reply from the patch server.");
        int len = BitConverter.ToUInt16(h, 2);
        if (len >= 0x8000) len = (int)BitConverter.ToUInt32(ReadExact(s, 4), 0);
        if (len < 5 || len > (1 << 20)) throw new Exception("Unexpected reply from the patch server.");
        return ReadExact(s, len);
    }

    private static void WriteFrame(System.Net.Sockets.NetworkStream s, bool control, byte opcode, byte[] data) {
        int raw = 4 + data.Length;
        byte[] b = new byte[4 + raw + 1];
        b[0] = 0x0D; b[1] = 0xF0;
        b[2] = (byte)((raw + 1) & 0xFF); b[3] = (byte)((raw + 1) >> 8);
        b[4] = (byte)(control ? 1 : 0); b[5] = opcode;
        Buffer.BlockCopy(data, 0, b, 8, data.Length);
        s.Write(b, 0, b.Length);
    }

    private static string ReadStr(byte[] b, ref int o) {
        int n = BitConverter.ToUInt16(b, o);
        string v = Encoding.ASCII.GetString(b, o + 2, n);
        o += 2 + n;
        return v;
    }

    // Returns { FileListUrl, UrlPrefix, FileListSize, FileListCrc (hex) }
    public static string[] GetLatestFileList(string host, int port, int timeoutMs) {
        using (System.Net.Sockets.TcpClient tcp = new System.Net.Sockets.TcpClient()) {
            IAsyncResult ar = tcp.BeginConnect(host, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) throw new Exception("Could not reach the Wizard101 patch server.");
            tcp.EndConnect(ar);
            System.Net.Sockets.NetworkStream s = tcp.GetStream();
            s.ReadTimeout = timeoutMs; s.WriteTimeout = timeoutMs;
            DateTime end = DateTime.UtcNow.AddMilliseconds(timeoutMs);
            while (DateTime.UtcNow < end) {
                byte[] f = ReadFrame(s);
                if (f[0] == 1) {
                    if (f[1] == 0 && f.Length >= 18) {
                        // Session offer: accept it, then ask for the latest file list.
                        byte[] acc = new byte[6 + 4 + 4 + 2 + 4 + 1 + 1];
                        Buffer.BlockCopy(f, 10, acc, 6, 4);   // time (seconds)
                        Buffer.BlockCopy(f, 14, acc, 10, 4);  // time (milliseconds)
                        Buffer.BlockCopy(f, 4, acc, 14, 2);   // session id
                        acc[16] = 1;                          // message length 1 (one zero byte)
                        WriteFrame(s, true, 5, acc);

                        byte[] body = new byte[30];           // empty LatestFileListV2 request
                        byte[] msg = new byte[4 + body.Length];
                        msg[0] = 8; msg[1] = 2;               // service 8 (PATCH), message 2
                        msg[2] = (byte)(msg.Length & 0xFF); msg[3] = (byte)(msg.Length >> 8);
                        Buffer.BlockCopy(body, 0, msg, 4, body.Length);
                        WriteFrame(s, false, 0, msg);
                    } else if (f[1] == 3) {
                        WriteFrame(s, true, 4, new byte[0]);  // keep-alive reply
                    }
                    continue;
                }
                if (f.Length >= 8 + 30 && f[4] == 8 && f[5] == 2) {
                    int o = 8 + 4;
                    ReadStr(f, ref o);                        // list file name
                    o += 4 + 4;                               // type, time
                    uint size = BitConverter.ToUInt32(f, o); o += 4;
                    uint crc = BitConverter.ToUInt32(f, o); o += 4;
                    string url = ReadStr(f, ref o);
                    string prefix = ReadStr(f, ref o);
                    return new string[] { url, prefix, size.ToString(), crc.ToString("X8") };
                }
            }
            throw new Exception("The patch server did not answer in time.");
        }
    }
}

public static class WizVault {
    private const int Iterations = 200000;

    private static byte[] Derive(string password, byte[] salt, int iter) {
        using (Rfc2898DeriveBytes kdf = new Rfc2898DeriveBytes(password, salt, iter, HashAlgorithmName.SHA256)) {
            return kdf.GetBytes(64);
        }
    }

    private static byte[] Random(int n) {
        byte[] b = new byte[n];
        using (RandomNumberGenerator rng = RandomNumberGenerator.Create()) { rng.GetBytes(b); }
        return b;
    }

    private static byte[] Mac(byte[] key, byte[] iv, byte[] ct) {
        byte[] data = new byte[iv.Length + ct.Length];
        Buffer.BlockCopy(iv, 0, data, 0, iv.Length);
        Buffer.BlockCopy(ct, 0, data, iv.Length, ct.Length);
        using (HMACSHA256 h = new HMACSHA256(key)) { return h.ComputeHash(data); }
    }

    public static string Encrypt(string plain, string password) {
        byte[] salt = Random(16);
        byte[] keys = Derive(password, salt, Iterations);
        byte[] encKey = new byte[32], macKey = new byte[32];
        Buffer.BlockCopy(keys, 0, encKey, 0, 32);
        Buffer.BlockCopy(keys, 32, macKey, 0, 32);
        byte[] iv = Random(16);
        byte[] ct;
        using (Aes aes = Aes.Create()) {
            aes.KeySize = 256; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
            aes.Key = encKey; aes.IV = iv;
            using (ICryptoTransform t = aes.CreateEncryptor()) {
                byte[] p = Encoding.UTF8.GetBytes(plain);
                ct = t.TransformFinalBlock(p, 0, p.Length);
            }
        }
        byte[] mac = Mac(macKey, iv, ct);
        return "WZV1:" + Iterations + ":" + Convert.ToBase64String(salt) + ":" + Convert.ToBase64String(iv) + ":" +
               Convert.ToBase64String(ct) + ":" + Convert.ToBase64String(mac);
    }

    // Returns null when the password is wrong or the file is damaged.
    public static string Decrypt(string blob, string password) {
        string[] p = blob.Trim().Split(':');
        if (p.Length != 6 || p[0] != "WZV1") return null;
        int iter = int.Parse(p[1]);
        byte[] salt = Convert.FromBase64String(p[2]);
        byte[] iv = Convert.FromBase64String(p[3]);
        byte[] ct = Convert.FromBase64String(p[4]);
        byte[] mac = Convert.FromBase64String(p[5]);
        byte[] keys = Derive(password, salt, iter);
        byte[] encKey = new byte[32], macKey = new byte[32];
        Buffer.BlockCopy(keys, 0, encKey, 0, 32);
        Buffer.BlockCopy(keys, 32, macKey, 0, 32);
        byte[] check = Mac(macKey, iv, ct);
        if (check.Length != mac.Length) return null;
        int diff = 0;
        for (int i = 0; i < mac.Length; i++) diff |= check[i] ^ mac[i];
        if (diff != 0) return null;
        using (Aes aes = Aes.Create()) {
            aes.KeySize = 256; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
            aes.Key = encKey; aes.IV = iv;
            using (ICryptoTransform t = aes.CreateDecryptor()) {
                byte[] plain = t.TransformFinalBlock(ct, 0, ct.Length);
                return Encoding.UTF8.GetString(plain);
            }
        }
    }
}
'@ -ReferencedAssemblies 'System.Core'
}

# ============================================================ paths & settings
$DataDir      = Join-Path $env:APPDATA 'WizLauncher'
$VaultPath    = Join-Path $DataDir 'vault.dat'
$SettingsPath = Join-Path $DataDir 'settings.json'
$BackupDir    = Join-Path $DataDir 'backup'
$OldCredDir   = Join-Path $env:APPDATA 'WizMulti'
$LoginServer  = 'login.us.wizard101.com'
$LoginPort    = 12000
$Layouts      = @('Auto', '2x1', '1x2', '2x2', '3x2', '2x3', '3x3', '4x3', '4x4')
$FallbackResolutions = @('800x600','1024x768','1152x864','1280x720','1280x800','1280x960','1280x1024','1366x768','1440x900','1600x900','1600x1200','1680x1050','1920x1080','2560x1440')

function Find-WizBin {
    $candidates = @(
        'C:\ProgramData\KingsIsle Entertainment\Wizard101\Bin',
        "${env:ProgramFiles(x86)}\Steam\steamapps\common\Wizard101\Bin",
        "$env:ProgramFiles\Steam\steamapps\common\Wizard101\Bin"
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path (Join-Path $c 'WizardGraphicalClient.exe'))) { return $c } }
    return ''
}

$script:S = [ordered]@{
    BinPath            = ''
    Layout             = 'Auto'
    Monitor            = ''        # device name, '' = primary
    Borderless         = $true
    CoverTaskbar       = $true
    AutoResolution     = $true
    ArrangeAfterLaunch = $true
    LoginWaitSeconds   = 6
    KeyDelayMs         = 15
    KeyMethod          = 'KeyPress'
    Checked            = @()
    SavedLayout        = @{}
    RememberKey        = ''
    ShortcutOffered    = $false
    CheckGameUpdates   = $true
    OfficialAutoLogin  = $true
}

function Load-Settings {
    if (Test-Path $SettingsPath) {
        try {
            $j = Get-Content -Raw -Path $SettingsPath | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if ($p.Name -eq 'SavedLayout') {
                    $h = @{}
                    if ($p.Value) { foreach ($q in $p.Value.PSObject.Properties) { $h[$q.Name] = [string]$q.Value } }
                    $script:S.SavedLayout = $h
                } elseif ($p.Name -eq 'Checked') {
                    $script:S.Checked = @($p.Value)
                } elseif ($script:S.Contains($p.Name)) {
                    $script:S[$p.Name] = $p.Value
                }
            }
        } catch { }
    }
    if (-not $script:S.BinPath -or -not (Test-Path (Join-Path $script:S.BinPath 'WizardGraphicalClient.exe'))) {
        $script:S.BinPath = Find-WizBin
    }
}

function Save-Settings {
    New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
    $script:S | ConvertTo-Json -Depth 5 | Set-Content -Path $SettingsPath -Encoding UTF8
}

# ============================================================ vault (accounts)
$script:Accounts = New-Object System.Collections.ArrayList
$script:Master = $null

function Save-Vault {
    New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
    $list = @($script:Accounts | ForEach-Object { [ordered]@{ Label = $_.Label; Username = $_.Username; Password = $_.Password } })
    $json = ConvertTo-Json -InputObject $list -Depth 3 -Compress
    if ($list.Count -eq 0) { $json = '[]' }
    [IO.File]::WriteAllText($VaultPath, [WizVault]::Encrypt($json, $script:Master))
}

function Open-Vault([string]$password) {
    $plain = [WizVault]::Decrypt([IO.File]::ReadAllText($VaultPath), $password)
    if ($null -eq $plain) { return $false }
    $script:Accounts.Clear()
    $arr = ConvertFrom-Json -InputObject $plain
    foreach ($a in $arr) {
        if ($null -eq $a) { continue }
        [void]$script:Accounts.Add([pscustomobject]@{ Label = [string]$a.Label; Username = [string]$a.Username; Password = [string]$a.Password })
    }
    $script:Master = $password
    return $true
}

function Protect-Text([string]$text) {
    $b = [Text.Encoding]::UTF8.GetBytes($text)
    [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect($b, $null, 'CurrentUser'))
}
function Unprotect-Text([string]$b64) {
    try {
        $b = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($b64), $null, 'CurrentUser')
        return [Text.Encoding]::UTF8.GetString($b)
    } catch { return $null }
}

# Bring in logins saved by the older wiz-multi script (Windows-encrypted .xml files)
function Import-OldLogins {
    $n = 0
    if (Test-Path $OldCredDir) {
        foreach ($f in Get-ChildItem -Path $OldCredDir -Filter '*.xml' | Sort-Object Name) {
            try {
                $c = Import-Clixml -Path $f.FullName
                $label = [IO.Path]::GetFileNameWithoutExtension($f.Name)
                if ($script:Accounts | Where-Object { $_.Label -eq $label }) { continue }
                [void]$script:Accounts.Add([pscustomobject]@{ Label = $label; Username = $c.UserName.TrimStart('\'); Password = $c.GetNetworkCredential().Password })
                $n++
            } catch { }
        }
    }
    return $n
}

# ============================================================ small dialogs
[WizWin]::SetProcessDPIAware() | Out-Null
[System.Windows.Forms.Application]::EnableVisualStyles()
$g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$script:Scale = [math]::Max(1.0, $g.DpiX / 96.0)
$g.Dispose()
function Px([int]$v) { [int]($v * $script:Scale) }
$UiFont = New-Object System.Drawing.Font('Segoe UI', 9)
$UiBold = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)

function New-Dialog([string]$title, [int]$w, [int]$h) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Font = $UiFont
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterScreen'
    $f.ClientSize = New-Object System.Drawing.Size((Px $w), (Px $h))
    $f.TopMost = $true
    return $f
}

function Add-Label($parent, [string]$text, [int]$x, [int]$y, [int]$w = 300) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $false
    $l.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $lh = if ($text.Length * 7 -gt $w) { 36 } else { 20 }
    $l.Size = New-Object System.Drawing.Size((Px $w), (Px $lh))
    $parent.Controls.Add($l); return $l
}
function Add-TextBox($parent, [int]$x, [int]$y, [int]$w, [bool]$secret = $false) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $t.Width = Px $w
    if ($secret) { $t.UseSystemPasswordChar = $true }
    $parent.Controls.Add($t); return $t
}
function Add-Button($parent, [string]$text, [int]$x, [int]$y, [int]$w = 100, [int]$h = 28) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $b.Size = New-Object System.Drawing.Size((Px $w), (Px $h))
    $parent.Controls.Add($b); return $b
}
function Add-Check($parent, [string]$text, [int]$x, [int]$y, [bool]$checked, [int]$w = 400) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text; $c.Checked = $checked
    $c.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $c.Size = New-Object System.Drawing.Size((Px $w), (Px 22))
    $parent.Controls.Add($c); return $c
}
function Show-Info([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Information') }
function Show-Error([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Error') }
function Ask-YesNo([string]$text) { ([System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'YesNo', 'Question')) -eq 'Yes' }

# Returns @{ Password; Remember } or $null
function Show-MasterDialog([bool]$create, [string]$message) {
    $h = if ($create) { 220 } else { 170 }
    $f = New-Dialog ($(if ($create) { 'Create master password' } else { 'Unlock Wiz Launcher' })) 380 $h
    Add-Label $f $message 15 12 350 | Out-Null
    Add-Label $f 'Master password:' 15 45 120 | Out-Null
    $p1 = Add-TextBox $f 140 42 220 $true
    $y = 75
    $p2 = $null
    if ($create) {
        Add-Label $f 'Confirm:' 15 78 120 | Out-Null
        $p2 = Add-TextBox $f 140 75 220 $true
        $y = 108
    }
    $rem = Add-Check $f 'Unlock automatically on this PC (no prompt)' 15 $y $false 350
    $ok = Add-Button $f 'OK' 170 ($y + 40) 90
    $cancel = Add-Button $f 'Cancel' 270 ($y + 40) 90
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    while ($true) {
        if ($f.ShowDialog() -ne 'OK') { return $null }
        if (-not $p1.Text) { Show-Error 'Enter a password.'; continue }
        if ($create -and $p1.Text -ne $p2.Text) { Show-Error 'The passwords do not match.'; continue }
        return @{ Password = $p1.Text; Remember = $rem.Checked }
    }
}

# Returns account object or $null
function Show-AccountDialog($acct) {
    $f = New-Dialog ($(if ($acct) { 'Edit account' } else { 'Add account' })) 400 210
    Add-Label $f 'Label (shown on the window):' 15 15 200 | Out-Null
    $tl = Add-TextBox $f 215 12 170
    Add-Label $f 'Wizard101 username:' 15 50 200 | Out-Null
    $tu = Add-TextBox $f 215 47 170
    Add-Label $f 'Password:' 15 85 200 | Out-Null
    $tp = Add-TextBox $f 215 82 170 $true
    $show = Add-Check $f 'Show password' 215 110 $false 170
    $show.Add_CheckedChanged({ $tp.UseSystemPasswordChar = -not $show.Checked })
    Add-Label $f 'Tip: paste from Proton Pass with Ctrl+V.' 15 140 300 | Out-Null
    $ok = Add-Button $f 'Save' 190 170 90
    $cancel = Add-Button $f 'Cancel' 290 170 90
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    if ($acct) { $tl.Text = $acct.Label; $tu.Text = $acct.Username; $tp.Text = $acct.Password }
    while ($true) {
        if ($f.ShowDialog() -ne 'OK') { return $null }
        $label = $tl.Text.Trim(); $user = $tu.Text.Trim()
        if (-not $label) { $label = $user }
        if (-not $user -or -not $tp.Text) { Show-Error 'Username and password are both needed.'; continue }
        $dupe = $script:Accounts | Where-Object { $_.Label -eq $label -and $_ -ne $acct }
        if ($dupe) { Show-Error "There is already an account labeled '$label'."; continue }
        return [pscustomobject]@{ Label = $label; Username = $user; Password = $tp.Text }
    }
}

# ============================================================ unlock / first run
function Initialize-Vault {
    if (-not (Test-Path $VaultPath)) {
        $r = Show-MasterDialog $true 'Choose a master password. It protects your saved Wizard101 logins.'
        if (-not $r) { return $false }
        $script:Master = $r.Password
        $n = Import-OldLogins
        Save-Vault
        $script:S.RememberKey = if ($r.Remember) { Protect-Text $r.Password } else { '' }
        Save-Settings
        if ($n -gt 0) { Show-Info "Imported $n login(s) saved by the old wiz-multi script." }
        return $true
    }
    if ($script:S.RememberKey) {
        $pw = Unprotect-Text $script:S.RememberKey
        if ($pw -and (Open-Vault $pw)) { return $true }
    }
    $msg = 'Enter your master password.'
    while ($true) {
        $r = Show-MasterDialog $false $msg
        if (-not $r) { return $false }
        if (Open-Vault $r.Password) {
            $script:S.RememberKey = if ($r.Remember) { Protect-Text $r.Password } else { '' }
            Save-Settings
            return $true
        }
        $msg = 'Wrong password, try again.'
    }
}

# ============================================================ game settings (resolution)
function Get-GameResolutions {
    $list = @()
    $cap = Join-Path $script:S.BinPath 'Capabilities.log'
    if (Test-Path $cap) {
        $inList = $false
        foreach ($line in Get-Content -Path $cap) {
            if ($line -match 'name="Resolutions"') { $inList = $true; continue }
            if ($inList -and $line -match '</List>') { break }
            if ($inList -and $line -match '<Item>(\d+)x(\d+)</Item>') { $list += [pscustomobject]@{ W = [int]$Matches[1]; H = [int]$Matches[2] } }
        }
    }
    if ($list.Count -eq 0) {
        foreach ($r in $FallbackResolutions) { $p = $r -split 'x'; $list += [pscustomobject]@{ W = [int]$p[0]; H = [int]$p[1] } }
    }
    return $list
}

function Get-BestResolution([int]$cw, [int]$ch) {
    if (-not $script:S.Borderless) { $cw -= (Px 16); $ch -= (Px 39) }
    $fit = Get-GameResolutions | Where-Object { $_.W -le $cw -and $_.H -le $ch } |
        Sort-Object -Property @{ Expression = { $_.W * $_.H } } -Descending | Select-Object -First 1
    if (-not $fit) { $fit = [pscustomobject]@{ W = 800; H = 600 } }
    return $fit
}

function Backup-GameSettings {
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    foreach ($n in 'config.xml', 'preferences.xml') {
        $src = Join-Path $script:S.BinPath $n
        $dst = Join-Path $BackupDir $n
        if ((Test-Path $src) -and -not (Test-Path $dst)) { Copy-Item -Path $src -Destination $dst }
    }
}

function Set-GameVideo([int]$w, [int]$h, [int]$x, [int]$y) {
    Backup-GameSettings
    $enc = New-Object System.Text.UTF8Encoding($false)
    foreach ($n in 'config.xml', 'preferences.xml') {
        $path = Join-Path $script:S.BinPath $n
        if (-not (Test-Path $path)) { continue }
        $t = [IO.File]::ReadAllText($path)
        $t = [regex]::Replace($t, '(<Resolution TYPE="STR">)[^<]*(</Resolution>)', ('${1}' + "${w}x${h}" + '${2}'))
        $t = [regex]::Replace($t, '(<IsFullscreen TYPE="INT">)-?\d+(</IsFullscreen>)', '${1}0${2}')
        $t = [regex]::Replace($t, '(<WindowedX TYPE="INT">)-?\d+(</WindowedX>)', ('${1}' + $x + '${2}'))
        $t = [regex]::Replace($t, '(<WindowedY TYPE="INT">)-?\d+(</WindowedY>)', ('${1}' + $y + '${2}'))
        [IO.File]::WriteAllText($path, $t, $enc)
    }
}

function Restore-GameSettings {
    $done = 0
    foreach ($n in 'config.xml', 'preferences.xml') {
        $src = Join-Path $BackupDir $n
        if (Test-Path $src) { Copy-Item -Path $src -Destination (Join-Path $script:S.BinPath $n) -Force; $done++ }
    }
    return $done
}

# ============================================================ grid / windows
function Get-TargetScreen {
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { if ($s.DeviceName -eq $script:S.Monitor) { return $s } }
    return [System.Windows.Forms.Screen]::PrimaryScreen
}

function Get-GridSize([int]$count) {
    if ($script:S.Layout -match '^(\d+)x(\d+)$') { return @([int]$Matches[1], [int]$Matches[2]) }
    $n = [math]::Max(1, $count)
    $cols = [int][math]::Ceiling([math]::Sqrt($n))
    $rows = [int][math]::Ceiling($n / $cols)
    return @($cols, $rows)
}

function Get-Cells {
    $scr = Get-TargetScreen
    $area = if ($script:S.CoverTaskbar) { $scr.Bounds } else { $scr.WorkingArea }
    $count = [math]::Max($script:Accounts.Count, @([WizWin]::GetHandles()).Count)
    $cr = Get-GridSize $count
    $cols = $cr[0]; $rows = $cr[1]
    $w = [int][math]::Floor($area.Width / $cols)
    $h = [int][math]::Floor($area.Height / $rows)
    $cells = @()
    for ($r = 0; $r -lt $rows; $r++) {
        for ($c = 0; $c -lt $cols; $c++) {
            $cells += [pscustomobject]@{ X = $area.X + $c * $w; Y = $area.Y + $r * $h; W = $w; H = $h }
        }
    }
    return $cells
}

function Get-LabelFromTitle([string]$title) {
    if ($title -like 'Wizard101 - *') { return $title.Substring(12) }
    return $null
}
function Get-AccountIndex([string]$label) {
    for ($i = 0; $i -lt $script:Accounts.Count; $i++) { if ($script:Accounts[$i].Label -eq $label) { return $i } }
    return -1
}

# Map every open game window to a grid slot: known accounts keep their own slot.
function Get-WindowSlots {
    $handles = @([WizWin]::GetHandles())
    $cells = @(Get-Cells)
    $taken = @{}
    $rest = @()
    foreach ($h in $handles) {
        $i = Get-AccountIndex (Get-LabelFromTitle ([WizWin]::GetTitle($h)))
        if ($i -ge 0) {
            $slot = $i % $cells.Count
            if (-not $taken.ContainsKey($slot)) { $taken[$slot] = $h; continue }
        }
        $rest += $h
    }
    foreach ($h in $rest) {
        $slot = 0
        while ($taken.ContainsKey($slot) -and $slot -lt $cells.Count) { $slot++ }
        if ($slot -ge $cells.Count) { $slot = 0 }
        $taken[$slot] = $h
    }
    return @{ Cells = $cells; Slots = $taken }
}

function Invoke-Arrange {
    $m = Get-WindowSlots
    $n = 0
    foreach ($k in @($m.Slots.Keys)) {
        $c = $m.Cells[$k]
        [WizWin]::Place($m.Slots[$k], $c.X, $c.Y, $c.W, $c.H, [bool]$script:S.Borderless)
        $n++
    }
    return $n
}

function Save-WindowLayout {
    $saved = @{}
    $n = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-LabelFromTitle ([WizWin]::GetTitle($h))
        if (-not $label) { continue }
        $r = [WizWin]::GetRect($h)
        $saved[$label] = '{0},{1},{2},{3},{4}' -f $r[0], $r[1], $r[2], $r[3], [int][WizWin]::IsBorderless($h)
        $n++
    }
    $script:S.SavedLayout = $saved
    Save-Settings
    return $n
}

function Restore-WindowLayout {
    $n = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-LabelFromTitle ([WizWin]::GetTitle($h))
        if (-not $label -or -not $script:S.SavedLayout.ContainsKey($label)) { continue }
        $p = $script:S.SavedLayout[$label] -split ','
        if ($p.Count -lt 5) { continue }
        [WizWin]::Place($h, [int]$p[0], [int]$p[1], [int]$p[2], [int]$p[3], ($p[4] -eq '1'))
        $n++
    }
    return $n
}

# ============================================================ game updates
# Wiz Launcher starts WizardGraphicalClient.exe directly, which skips KingsIsle's patcher.
# Before launching it asks the patch server for the current build and compares it with
# Bin\revision.dat. If the game is behind, it opens KingsIsle's own launcher to patch,
# waits until revision.dat matches, closes that launcher and carries on.
$PatchServer = 'patch.us.wizard101.com'
$script:UpdateCache = $null

function Get-GameRoot { Split-Path -Parent $script:S.BinPath }

function Get-RevisionNumber([string]$text) {
    if ($text -match 'r(\d+)') { return [int64]$Matches[1] }
    return $null
}

function Get-InstalledGameRevision {
    $f = Join-Path $script:S.BinPath 'revision.dat'
    if (-not (Test-Path $f)) { return $null }
    return ([IO.File]::ReadAllText($f)).Trim()
}

# Returns @{ Installed; Latest; UpToDate; Error }
function Get-GameUpdateStatus([bool]$useCache = $true) {
    if ($useCache -and $script:UpdateCache -and ((Get-Date) - $script:UpdateCache.Time).TotalSeconds -lt 60) {
        $c = $script:UpdateCache
        $inst = Get-InstalledGameRevision
        return @{ Installed = $inst; Latest = $c.Latest; UpToDate = ((Get-RevisionNumber $inst) -eq (Get-RevisionNumber $c.Latest)); Error = $null }
    }
    $inst = Get-InstalledGameRevision
    # Steam installs use their own build tree (port 12700) and are updated by Steam
    $port = if ((Get-GameRoot) -match '\\steamapps\\') { 12700 } else { 12500 }
    try {
        $r = [WizPatch]::GetLatestFileList($PatchServer, $port, 6000)
        $latest = if ($r[0] -match '/V_(r\d+[^/]*)/') { $Matches[1] } elseif ($r[1] -match '/V_(r\d+[^/]*)/') { $Matches[1] } else { $null }
        if (-not $latest) { throw "unexpected answer: $($r[0])" }
    } catch {
        return @{ Installed = $inst; Latest = $null; UpToDate = $true; Error = $_.Exception.Message }
    }
    $script:UpdateCache = @{ Latest = $latest; Time = Get-Date }
    $ok = $inst -and ((Get-RevisionNumber $inst) -eq (Get-RevisionNumber $latest))
    return @{ Installed = $inst; Latest = $latest; UpToDate = [bool]$ok; Error = $null }
}

function Get-OfficialLauncherProcesses {
    @(Get-Process -Name 'WizardLauncher', 'Wizard101' -ErrorAction SilentlyContinue)
}

function Get-OfficialDialog {
    $pids = [int[]]@(Get-Process -Name 'WizardLauncher' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    if ($pids.Count -eq 0) { return [IntPtr]::Zero }
    return [WizWin]::FindOfficialDialog($pids)
}

# Fills the official launcher's login with $acct and presses Login. Returns $true if it pressed Login.
function Invoke-OfficialLogin($acct, [int]$timeoutSec = 90) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $dlg = [IntPtr]::Zero
    while ($sw.Elapsed.TotalSeconds -lt $timeoutSec) {
        $dlg = Get-OfficialDialog
        if ($dlg -ne [IntPtr]::Zero -and [WizWin]::OfficialLoginReady($dlg)) { break }
        $dlg = [IntPtr]::Zero
        Wait-UI 500
    }
    if ($dlg -eq [IntPtr]::Zero) { Write-Log 'The official launcher''s login box did not appear.'; return $false }
    Wait-UI 1500   # let it finish loading before filling in
    # Try a plain fill first; if Login stays greyed out, nudge the boxes' focus state and fill again.
    $ok = $false
    foreach ($step in 0, 1, 2) {
        if ($step -eq 1) { [WizWin]::NotifyOfficialFocus($dlg) }
        if ($step -eq 2) { [WizWin]::FocusOfficialBoxes($dlg) }
        [WizWin]::FillOfficialLogin($dlg, $acct.Username, $acct.Password)
        $sw.Restart()
        while (-not [WizWin]::OfficialButtonEnabled($dlg) -and $sw.Elapsed.TotalSeconds -lt 3) { Wait-UI 200 }
        if ([WizWin]::OfficialButtonEnabled($dlg)) { $ok = $true; break }
    }
    if (-not $ok) { Write-Log 'Filled in the login, but the Login button stayed greyed out. Press it yourself.'; return $false }
    [WizWin]::PressOfficialButton($dlg)
    Write-Log "Logged in to the official launcher as $($acct.Label); it is installing the update..."
    return $true
}

function Close-OfficialLauncher {
    $procs = Get-OfficialLauncherProcesses
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch { } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-OfficialLauncherProcesses).Count -gt 0 -and $sw.Elapsed.TotalSeconds -lt 8) { Wait-UI 250 }
    foreach ($p in Get-OfficialLauncherProcesses) { try { $p.Kill() } catch { } }
}

# Opens KingsIsle's launcher, logs in with $acct (if given) and waits until the game files
# are at $latest. Returns $true when the game is up to date.
function Invoke-GamePatch([string]$latest, $acct) {
    $root = Get-GameRoot
    if ($root -match '\\steamapps\\') {
        Write-Log 'This is the Steam version of Wizard101: let Steam install the update, then launch again.'
        return $false
    }
    $exe = Join-Path $root 'Wizard101.exe'
    if (-not (Test-Path $exe)) { Write-Log "Could not find $exe to install the update."; return $false }

    $open = @([WizWin]::GetHandles())
    if ($open.Count -gt 0) {
        Write-Log "Close all $($open.Count) Wizard101 window(s) first: the update can't install while the game is running."
        Show-Info "Wizard101 has an update ($latest).`n`nClose all Wizard101 windows, then press Launch again and Wiz Launcher will install it."
        return $false
    }

    $target = Get-RevisionNumber $latest
    if ((Get-OfficialLauncherProcesses).Count -eq 0) {
        Write-Log 'Opening the official Wizard101 launcher to install the update...'
        Start-Process -FilePath $exe -WorkingDirectory $root | Out-Null
    } else {
        Write-Log 'The official Wizard101 launcher is already open; waiting for it to finish the update...'
    }
    $loggedIn = $false
    if ($acct -and $script:S.OfficialAutoLogin) { $loggedIn = Invoke-OfficialLogin $acct }
    if (-not $loggedIn) { Write-Log 'Log in there with any account. Wiz Launcher continues by itself when the update is done.' }

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lastNote = 0
    $goneSince = $null
    $revAt = $null
    while ($sw.Elapsed.TotalMinutes -lt 45) {
        Wait-UI 2000
        # Done when revision.dat is at the new build and the official launcher offers "Play"
        # (or 30 seconds after revision.dat changed, in case the button reads differently).
        if ((Get-RevisionNumber (Get-InstalledGameRevision)) -eq $target) {
            if ($null -eq $revAt) { $revAt = $sw.Elapsed.TotalSeconds }
            $dlg = Get-OfficialDialog
            $play = ($dlg -ne [IntPtr]::Zero) -and ([WizWin]::OfficialButtonText($dlg) -match 'play') -and [WizWin]::OfficialButtonEnabled($dlg)
            if ($play -or ($sw.Elapsed.TotalSeconds - $revAt) -ge 30 -or (Get-OfficialLauncherProcesses).Count -eq 0) {
                Write-Log "Update installed ($latest). Closing the official launcher..."
                Close-OfficialLauncher
                $script:UpdateCache = $null
                # After patching, the official launcher starts the game logged in as the account it used.
                # If that happened, label the window so launching treats that account as already open.
                Wait-UI 3000
                $started = @([WizWin]::GetHandles())
                if ($started.Count -gt 0 -and $loggedIn) {
                    [WizWin]::SetWindowTextW($started[0], "Wizard101 - $($acct.Label)") | Out-Null
                    Write-Log "The official launcher opened the game for $($acct.Label); keeping that window."
                }
                return $true
            }
            continue
        }
        if ((Get-OfficialLauncherProcesses).Count -eq 0) {
            if (-not $goneSince) { $goneSince = $sw.Elapsed.TotalSeconds }
            elseif ($sw.Elapsed.TotalSeconds - $goneSince -gt 6) {
                Write-Log 'The official launcher was closed before the update finished.'
                return $false
            }
        } else { $goneSince = $null }
        if ($sw.Elapsed.TotalSeconds - $lastNote -ge 60) {
            $lastNote = $sw.Elapsed.TotalSeconds
            if ($lastNote -gt 0) { Write-Log 'Still waiting for the update to finish...' }
        }
    }
    Write-Log 'Gave up waiting for the update after 45 minutes.'
    return $false
}

# Called before every launch. Returns $true to go ahead with launching.
# $acct = the account to log in to the official launcher with if an update is needed
function Confirm-GameUpToDate($acct) {
    if (-not $script:S.CheckGameUpdates) { return $true }
    $st = Get-GameUpdateStatus
    if ($st.Error) { Write-Log "Could not check for game updates ($($st.Error)). Launching anyway."; return $true }
    if ($st.UpToDate) { return $true }
    $from = if ($st.Installed) { $st.Installed } else { 'unknown' }
    Write-Log "Wizard101 update found: installed $from, latest $($st.Latest)."
    return (Invoke-GamePatch $st.Latest $acct)
}

# ============================================================ launching
$script:Busy = $false

function Wait-UI([int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $ms) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 25
    }
}

function Write-Log([string]$text) {
    if ($script:LogBox) {
        $script:LogBox.AppendText(('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $text) + [Environment]::NewLine)
        [System.Windows.Forms.Application]::DoEvents()
    }
}

# $acct = account to log in, or $null for Quick Launch
function Start-WizInstance($acct) {
    $exe = Join-Path $script:S.BinPath 'WizardGraphicalClient.exe'
    if (-not (Test-Path $exe)) { throw 'Wizard101 was not found. Set the Wizard101 Bin folder on the Settings tab.' }

    $cells = @(Get-Cells)
    if ($acct) { $slot = (Get-AccountIndex $acct.Label) % $cells.Count }
    else {
        $used = (Get-WindowSlots).Slots
        $slot = 0
        while ($used.ContainsKey($slot) -and $slot -lt $cells.Count) { $slot++ }
        if ($slot -ge $cells.Count) { $slot = 0 }
    }
    $cell = $cells[$slot]
    $name = if ($acct) { $acct.Label } else { 'Quick Launch' }

    if ($script:S.AutoResolution) {
        $res = Get-BestResolution $cell.W $cell.H
        $wx = $cell.X + [math]::Max(0, [int](($cell.W - $res.W) / 2))
        $wy = $cell.Y + [math]::Max(0, [int](($cell.H - $res.H) / 2))
        try { Set-GameVideo $res.W $res.H $wx $wy; Write-Log "$name - game resolution set to $($res.W)x$($res.H)" }
        catch { Write-Log "$name - could not set resolution: $($_.Exception.Message)" }
    }

    Write-Log "$name - starting Wizard101..."
    $before = @([WizWin]::GetHandles())
    Start-Process -FilePath $exe -ArgumentList @('-L', $LoginServer, "$LoginPort") -WorkingDirectory $script:S.BinPath | Out-Null

    $hwnd = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $hwnd -and $sw.Elapsed.TotalSeconds -lt 45) {
        Wait-UI 400
        $hwnd = [WizWin]::GetHandles() | Where-Object { $before -notcontains $_ } | Select-Object -First 1
    }
    if (-not $hwnd) { throw "$name - no game window appeared within 45 seconds." }

    if ($acct) {
        [WizWin]::EnableWindow($hwnd, $false) | Out-Null
        try {
            Wait-UI ([int]$script:S.LoginWaitSeconds * 1000)
            $delay = [int]$script:S.KeyDelayMs
            [WizWin]::TypeText($hwnd, $acct.Username, $delay)
            Wait-UI 300
            if ($script:S.KeyMethod -eq 'Char') { [WizWin]::TypeChar($hwnd, 9) } else { [WizWin]::KeyPress($hwnd, 0x09, 0x0F) }
            Wait-UI 300
            [WizWin]::TypeText($hwnd, $acct.Password, $delay)
            Wait-UI 300
            if ($script:S.KeyMethod -eq 'Char') { [WizWin]::TypeChar($hwnd, 13) } else { [WizWin]::KeyPress($hwnd, 0x0D, 0x1C) }
        } finally {
            [WizWin]::EnableWindow($hwnd, $true) | Out-Null
        }
        [WizWin]::SetWindowTextW($hwnd, "Wizard101 - $($acct.Label)") | Out-Null
        Write-Log "$name - login sent."
    }
    if ($script:S.ArrangeAfterLaunch) {
        [WizWin]::Place($hwnd, $cell.X, $cell.Y, $cell.W, $cell.H, [bool]$script:S.Borderless)
    }
}

function Invoke-Launch([object[]]$accounts, [bool]$quick) {
    if ($script:Busy) { return }
    $script:Busy = $true
    Set-LaunchButtons $false
    try {
        if (-not $quick -and $accounts.Count -eq 0) { Write-Log 'Tick at least one account first.'; return }
        $patchAcct = if ($accounts.Count -gt 0) { $accounts[0] } elseif ($script:Accounts.Count -gt 0) { $script:Accounts[0] } else { $null }
        if (-not (Confirm-GameUpToDate $patchAcct)) { Write-Log 'Launch stopped.'; return }
        if ($quick) {
            try { Start-WizInstance $null } catch { Write-Log "Error: $($_.Exception.Message)" }
        } else {
            if ($accounts.Count -eq 0) { Write-Log 'Tick at least one account first.'; return }
            $open = @([WizWin]::GetHandles() | ForEach-Object { Get-LabelFromTitle ([WizWin]::GetTitle($_)) })
            foreach ($a in $accounts) {
                if ($open -contains $a.Label) { Write-Log "$($a.Label) - already open, skipped."; continue }
                try { Start-WizInstance $a } catch { Write-Log "Error: $($_.Exception.Message)" }
                Wait-UI 1500
            }
        }
        if ($script:S.ArrangeAfterLaunch) {
            Wait-UI 3000
            $n = Invoke-Arrange
            Write-Log "Arranged $n window(s)."
        }
        Write-Log 'Done.'
    } finally {
        $script:Busy = $false
        Set-LaunchButtons $true
    }
}

# ============================================================ desktop shortcut
function New-DesktopShortcut {
    $dir = Split-Path -Parent $ScriptPath
    $gameExe = Join-Path $script:S.BinPath 'WizardGraphicalClient.exe'
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Wiz Launcher.lnk'))
    # conhost + hidden keeps the console window out of the way (Windows Terminal ignores "hidden")
    $lnk.TargetPath = "$env:SystemRoot\System32\conhost.exe"
    $lnk.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $ScriptPath + '"'
    $lnk.WorkingDirectory = $dir
    $lnk.WindowStyle = 7
    if (Test-Path $gameExe) { $lnk.IconLocation = "$gameExe,0" }
    $lnk.Description = 'Wizard101 multi-account launcher'
    $lnk.Save()
}

# ============================================================ main window
function Build-MainForm {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Wiz Launcher'
    $form.Font = $UiFont
    $form.StartPosition = 'CenterScreen'
    $form.ClientSize = New-Object System.Drawing.Size((Px 560), (Px 500))
    $form.FormBorderStyle = 'FixedSingle'
    $form.MaximizeBox = $false
    $gameExe = Join-Path $script:S.BinPath 'WizardGraphicalClient.exe'
    if (Test-Path $gameExe) { try { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($gameExe) } catch { } }

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'
    $form.Controls.Add($tabs)
    $tLaunch = New-Object System.Windows.Forms.TabPage 'Launch'
    $tAcc    = New-Object System.Windows.Forms.TabPage 'Accounts'
    $tWin    = New-Object System.Windows.Forms.TabPage 'Windows'
    $tSet    = New-Object System.Windows.Forms.TabPage 'Settings'
    $tabs.TabPages.AddRange(@($tLaunch, $tAcc, $tWin, $tSet))

    # ---------------- Launch tab
    Add-Label $tLaunch 'Accounts to launch:' 10 10 200 | Out-Null
    $clb = New-Object System.Windows.Forms.CheckedListBox
    $clb.CheckOnClick = $true
    $clb.Location = New-Object System.Drawing.Point((Px 10), (Px 32))
    $clb.Size = New-Object System.Drawing.Size((Px 250), (Px 170))
    $tLaunch.Controls.Add($clb)
    $script:Clb = $clb

    $bAll  = Add-Button $tLaunch 'Select all' 10 208 120
    $bNone = Add-Button $tLaunch 'Select none' 140 208 120

    $bGo = Add-Button $tLaunch 'Launch + log in' 280 32 250 48
    $bGo.Font = $UiBold
    $bQuick = Add-Button $tLaunch 'Quick Launch (no login)' 280 88 250 34
    $bArr = Add-Button $tLaunch 'Arrange windows' 280 130 250 30
    Add-Label $tLaunch 'Tip: double-click an account to launch just that one.' 280 170 260 | Out-Null

    $log = New-Object System.Windows.Forms.TextBox
    $log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
    $log.Location = New-Object System.Drawing.Point((Px 10), (Px 246))
    $log.Size = New-Object System.Drawing.Size((Px 520), (Px 180))
    $tLaunch.Controls.Add($log)
    $script:LogBox = $log
    $script:LaunchButtons = @($bGo, $bQuick, $bArr)

    $bAll.Add_Click({ for ($i = 0; $i -lt $script:Clb.Items.Count; $i++) { $script:Clb.SetItemChecked($i, $true) }; Save-Checked })
    $bNone.Add_Click({ for ($i = 0; $i -lt $script:Clb.Items.Count; $i++) { $script:Clb.SetItemChecked($i, $false) }; Save-Checked })
    $clb.Add_DoubleClick({
        $i = $script:Clb.SelectedIndex
        if ($i -ge 0) { Invoke-Launch @($script:Accounts[$i]) $false }
    })
    $bGo.Add_Click({
        Save-Checked
        $sel = @()
        for ($i = 0; $i -lt $script:Clb.Items.Count; $i++) { if ($script:Clb.GetItemChecked($i)) { $sel += $script:Accounts[$i] } }
        Invoke-Launch $sel $false
    })
    $bQuick.Add_Click({ Invoke-Launch @() $true })
    $bArr.Add_Click({ $n = Invoke-Arrange; Write-Log "Arranged $n window(s)." })

    # ---------------- Accounts tab
    $lb = New-Object System.Windows.Forms.ListBox
    $lb.Location = New-Object System.Drawing.Point((Px 10), (Px 10))
    $lb.Size = New-Object System.Drawing.Size((Px 300), (Px 300))
    $tAcc.Controls.Add($lb)
    $script:Lb = $lb
    $bAdd  = Add-Button $tAcc 'Add...' 325 10 200
    $bEdit = Add-Button $tAcc 'Edit...' 325 45 200
    $bDel  = Add-Button $tAcc 'Delete' 325 80 200
    $bUp   = Add-Button $tAcc 'Move up' 325 125 200
    $bDown = Add-Button $tAcc 'Move down' 325 160 200
    $bPw   = Add-Button $tAcc 'Change master password...' 325 215 200
    Add-Label $tAcc 'The order here is the order windows are placed in the grid (left to right, top to bottom).' 10 320 520 | Out-Null
    Add-Label $tAcc 'Logins are encrypted with your master password (AES-256).' 10 345 520 | Out-Null

    $bAdd.Add_Click({
        $a = Show-AccountDialog $null
        if ($a) { [void]$script:Accounts.Add($a); Save-Vault; Refresh-Accounts; $script:Lb.SelectedIndex = $script:Accounts.Count - 1 }
    })
    $editAction = {
        $i = $script:Lb.SelectedIndex
        if ($i -lt 0) { return }
        $old = $script:Accounts[$i]
        $a = Show-AccountDialog $old
        if ($a) {
            $script:Accounts[$i] = $a
            if ($old.Label -ne $a.Label) {
                $script:S.Checked = @($script:S.Checked | ForEach-Object { if ($_ -eq $old.Label) { $a.Label } else { $_ } })
                Save-Settings
            }
            Save-Vault; Refresh-Accounts; $script:Lb.SelectedIndex = $i
        }
    }
    $bEdit.Add_Click($editAction)
    $lb.Add_DoubleClick($editAction)
    $bDel.Add_Click({
        $i = $script:Lb.SelectedIndex
        if ($i -lt 0) { return }
        if (Ask-YesNo "Delete the account '$($script:Accounts[$i].Label)'?") {
            $script:Accounts.RemoveAt($i); Save-Vault; Refresh-Accounts
        }
    })
    $bUp.Add_Click({
        $i = $script:Lb.SelectedIndex
        if ($i -le 0) { return }
        $t = $script:Accounts[$i]; $script:Accounts[$i] = $script:Accounts[$i - 1]; $script:Accounts[$i - 1] = $t
        Save-Vault; Refresh-Accounts; $script:Lb.SelectedIndex = $i - 1
    })
    $bDown.Add_Click({
        $i = $script:Lb.SelectedIndex
        if ($i -lt 0 -or $i -ge $script:Accounts.Count - 1) { return }
        $t = $script:Accounts[$i]; $script:Accounts[$i] = $script:Accounts[$i + 1]; $script:Accounts[$i + 1] = $t
        Save-Vault; Refresh-Accounts; $script:Lb.SelectedIndex = $i + 1
    })
    $bPw.Add_Click({
        $cur = Show-MasterDialog $false 'Enter your current master password.'
        if (-not $cur) { return }
        if ($cur.Password -ne $script:Master) { Show-Error 'That is not the current master password.'; return }
        $new = Show-MasterDialog $true 'Choose a new master password.'
        if (-not $new) { return }
        $script:Master = $new.Password
        Save-Vault
        $script:S.RememberKey = if ($new.Remember) { Protect-Text $new.Password } else { '' }
        Save-Settings
        $script:ChkRemember.Checked = [bool]$script:S.RememberKey
        Show-Info 'Master password changed.'
    })

    # ---------------- Windows tab
    Add-Label $tWin 'Grid layout:' 10 14 100 | Out-Null
    $cbLayout = New-Object System.Windows.Forms.ComboBox
    $cbLayout.DropDownStyle = 'DropDownList'
    $cbLayout.Location = New-Object System.Drawing.Point((Px 110), (Px 10))
    $cbLayout.Width = Px 120
    $cbLayout.Items.AddRange($Layouts)
    $cbLayout.SelectedItem = if ($Layouts -contains $script:S.Layout) { $script:S.Layout } else { 'Auto' }
    $tWin.Controls.Add($cbLayout)
    $script:CbLayout = $cbLayout

    Add-Label $tWin 'Monitor:' 250 14 60 | Out-Null
    $cbMon = New-Object System.Windows.Forms.ComboBox
    $cbMon.DropDownStyle = 'DropDownList'
    $cbMon.Location = New-Object System.Drawing.Point((Px 310), (Px 10))
    $cbMon.Width = Px 220
    $screens = [System.Windows.Forms.Screen]::AllScreens
    $selMon = 0
    for ($i = 0; $i -lt $screens.Count; $i++) {
        $s = $screens[$i]
        $txt = '{0}: {1}x{2}{3}' -f ($i + 1), $s.Bounds.Width, $s.Bounds.Height, $(if ($s.Primary) { ' (main)' } else { '' })
        [void]$cbMon.Items.Add($txt)
        if ($s.DeviceName -eq $script:S.Monitor -or (-not $script:S.Monitor -and $s.Primary)) { $selMon = $i }
    }
    $cbMon.SelectedIndex = $selMon
    $tWin.Controls.Add($cbMon)
    $script:CbMon = $cbMon
    $script:Screens = $screens

    $chkBorder = Add-Check $tWin 'Borderless windows (no title bars, pixel-perfect)' 10 50 $script:S.Borderless 520
    $chkTask   = Add-Check $tWin 'Use the whole screen, including the taskbar area' 10 76 $script:S.CoverTaskbar 520
    $chkRes    = Add-Check $tWin 'Auto-resolution: set the game resolution to fit each grid cell at launch' 10 102 $script:S.AutoResolution 520
    $chkArr    = Add-Check $tWin 'Arrange windows automatically after launching' 10 128 $script:S.ArrangeAfterLaunch 520
    $script:ChkBorder = $chkBorder; $script:ChkTask = $chkTask; $script:ChkRes = $chkRes; $script:ChkArr = $chkArr

    $info = Add-Label $tWin '' 10 158 520
    $info.Height = Px 40
    $script:GridInfo = $info

    $bArr2 = Add-Button $tWin 'Arrange now' 10 205 160 30
    $bSave = Add-Button $tWin 'Save layout' 180 205 160 30
    $bRest = Add-Button $tWin 'Restore layout' 350 205 160 30
    Add-Label $tWin 'Open game windows:' 10 248 200 | Out-Null
    $lbWin = New-Object System.Windows.Forms.ListBox
    $lbWin.Location = New-Object System.Drawing.Point((Px 10), (Px 270))
    $lbWin.Size = New-Object System.Drawing.Size((Px 400), (Px 130))
    $tWin.Controls.Add($lbWin)
    $script:LbWin = $lbWin
    $bRef = Add-Button $tWin 'Refresh' 420 270 110 30
    Add-Label $tWin 'Auto-resolution applies when a window is launched. Already-open windows are only moved, never stretched.' 10 405 530 | Out-Null

    $applyWin = {
        $script:S.Layout = [string]$script:CbLayout.SelectedItem
        $script:S.Monitor = $script:Screens[$script:CbMon.SelectedIndex].DeviceName
        $script:S.Borderless = $script:ChkBorder.Checked
        $script:S.CoverTaskbar = $script:ChkTask.Checked
        $script:S.AutoResolution = $script:ChkRes.Checked
        $script:S.ArrangeAfterLaunch = $script:ChkArr.Checked
        Save-Settings
        Update-GridInfo
    }
    $cbLayout.Add_SelectedIndexChanged($applyWin)
    $cbMon.Add_SelectedIndexChanged($applyWin)
    foreach ($c in @($chkBorder, $chkTask, $chkRes, $chkArr)) { $c.Add_CheckedChanged($applyWin) }

    $bArr2.Add_Click({ $n = Invoke-Arrange; Refresh-WindowList; Write-Log "Arranged $n window(s)." })
    $bSave.Add_Click({ $n = Save-WindowLayout; Show-Info "Saved the position of $n labeled window(s)." })
    $bRest.Add_Click({ $n = Restore-WindowLayout; Refresh-WindowList; Show-Info "Restored $n window(s)." })
    $bRef.Add_Click({ Refresh-WindowList })
    $tabs.Add_SelectedIndexChanged({ if ($this.SelectedTab.Text -eq 'Windows') { Refresh-WindowList; Update-GridInfo } })

    # ---------------- Settings tab
    Add-Label $tSet 'Wizard101 Bin folder:' 10 14 200 | Out-Null
    $tbBin = Add-TextBox $tSet 10 36 420
    $tbBin.Text = $script:S.BinPath
    $script:TbBin = $tbBin
    $bBrowse = Add-Button $tSet 'Browse...' 440 34 90 26
    $bDetect = Add-Button $tSet 'Auto-detect' 440 64 90 26

    Add-Label $tSet 'Wait before typing the login (seconds):' 10 100 260 | Out-Null
    $nudWait = New-Object System.Windows.Forms.NumericUpDown
    $nudWait.Location = New-Object System.Drawing.Point((Px 280), (Px 98))
    $nudWait.Width = Px 70
    $nudWait.Minimum = 2; $nudWait.Maximum = 60
    $nudWait.Value = [math]::Min(60, [math]::Max(2, [int]$script:S.LoginWaitSeconds))
    $tSet.Controls.Add($nudWait)
    $script:NudWait = $nudWait

    Add-Label $tSet 'How keys are sent:' 10 134 260 | Out-Null
    $cbKey = New-Object System.Windows.Forms.ComboBox
    $cbKey.DropDownStyle = 'DropDownList'
    $cbKey.Location = New-Object System.Drawing.Point((Px 280), (Px 130))
    $cbKey.Width = Px 150
    $cbKey.Items.AddRange(@('KeyPress', 'Char'))
    $cbKey.SelectedItem = if ($script:S.KeyMethod -eq 'Char') { 'Char' } else { 'KeyPress' }
    $tSet.Controls.Add($cbKey)
    $script:CbKey = $cbKey

    $chkRem = Add-Check $tSet 'Unlock automatically on this PC (skip the master password prompt)' 10 168 ([bool]$script:S.RememberKey) 520
    $script:ChkRemember = $chkRem

    $bShortcut = Add-Button $tSet 'Create desktop shortcut' 10 210 250 32
    $bRestore  = Add-Button $tSet 'Undo game video setting changes' 270 210 260 32
    $bData     = Add-Button $tSet 'Open data folder' 10 250 250 32
    $bUpdate   = Add-Button $tSet 'Check for game update' 270 250 260 32
    Add-Label $tSet 'Undo puts back the game settings files exactly as they were before Wiz Launcher first changed them.' 10 292 520 | Out-Null
    $chkUpd = Add-Check $tSet 'Check for Wizard101 updates before launching (and install them with the official launcher)' 10 336 ([bool]$script:S.CheckGameUpdates) 530
    $script:ChkUpdates = $chkUpd
    $chkOff = Add-Check $tSet 'Log in to the official launcher for me when updating (uses the first account being launched)' 10 362 ([bool]$script:S.OfficialAutoLogin) 530
    $script:ChkOfficialLogin = $chkOff

    $bBrowse.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Select the Wizard101 "Bin" folder (it contains WizardGraphicalClient.exe)'
        if ($d.ShowDialog() -eq 'OK') { $script:TbBin.Text = $d.SelectedPath }
    })
    $bDetect.Add_Click({
        $f = Find-WizBin
        if ($f) { $script:TbBin.Text = $f } else { Show-Error 'Could not find Wizard101 automatically.' }
    })
    $tbBin.Add_TextChanged({
        $t = $script:TbBin.Text
        if ($t -and (Test-Path (Join-Path $t 'WizardGraphicalClient.exe'))) { $script:S.BinPath = $t; Save-Settings }
    })
    $nudWait.Add_ValueChanged({ $script:S.LoginWaitSeconds = [int]$script:NudWait.Value; Save-Settings })
    $cbKey.Add_SelectedIndexChanged({ $script:S.KeyMethod = [string]$script:CbKey.SelectedItem; Save-Settings })
    $chkRem.Add_CheckedChanged({
        $script:S.RememberKey = if ($script:ChkRemember.Checked) { Protect-Text $script:Master } else { '' }
        Save-Settings
    })
    $bShortcut.Add_Click({
        try { New-DesktopShortcut; Show-Info 'Added "Wiz Launcher" to your desktop.' }
        catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
    })
    $bRestore.Add_Click({
        $n = Restore-GameSettings
        if ($n -gt 0) { Show-Info 'Game video settings restored. Close and reopen any game windows to see it.' }
        else { Show-Info 'Nothing to undo; Wiz Launcher has not changed the game settings yet.' }
    })
    $bData.Add_Click({ New-Item -ItemType Directory -Force -Path $DataDir | Out-Null; Start-Process explorer.exe $DataDir })
    $chkUpd.Add_CheckedChanged({ $script:S.CheckGameUpdates = $script:ChkUpdates.Checked; Save-Settings })
    $chkOff.Add_CheckedChanged({ $script:S.OfficialAutoLogin = $script:ChkOfficialLogin.Checked; Save-Settings })
    $bUpdate.Add_Click({
        if ($script:Busy) { return }
        $st = Get-GameUpdateStatus $false
        if ($st.Error) { Show-Error "Could not check for game updates:`n`n$($st.Error)"; return }
        if ($st.UpToDate) { Show-Info "Wizard101 is up to date ($($st.Installed))."; return }
        $from = if ($st.Installed) { $st.Installed } else { 'unknown' }
        if (-not (Ask-YesNo "Wizard101 has an update.`n`nInstalled: $from`nLatest: $($st.Latest)`n`nInstall it now with the official Wizard101 launcher?")) { return }
        $script:Tabs.SelectedIndex = 0
        $script:Busy = $true; Set-LaunchButtons $false
        try {
            Write-Log "Wizard101 update found: installed $from, latest $($st.Latest)."
            $acct = $null
            for ($i = 0; $i -lt $script:Clb.Items.Count; $i++) { if (-not $acct -and $script:Clb.GetItemChecked($i)) { $acct = $script:Accounts[$i] } }
            if (-not $acct -and $script:Accounts.Count -gt 0) { $acct = $script:Accounts[0] }
            if (Invoke-GamePatch $st.Latest $acct) { Write-Log 'Wizard101 is up to date.' }
        } finally { $script:Busy = $false; Set-LaunchButtons $true }
    })

    $script:MainForm = $form; $script:Tabs = $tabs; $script:TabAccounts = $tAcc
    $form.Add_Shown({
        $script:MainForm.Activate()
        if (-not $script:S.ShortcutOffered) {
            $script:S.ShortcutOffered = $true
            Save-Settings
            if (Ask-YesNo 'Add a "Wiz Launcher" shortcut to your desktop?') {
                try { New-DesktopShortcut } catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
            }
        }
        if ($script:Accounts.Count -eq 0) { $script:Tabs.SelectedTab = $script:TabAccounts; Show-Info 'Add your accounts on the Accounts tab to get started.' }
        if ($script:S.CheckGameUpdates -and $script:S.BinPath) {
            $st = Get-GameUpdateStatus $false
            if ($st.Error) { Write-Log "Could not check for game updates ($($st.Error))." }
            elseif ($st.UpToDate) { Write-Log "Wizard101 is up to date ($($st.Installed))." }
            else { Write-Log "Wizard101 update available ($($st.Latest)). It will be installed when you launch." }
        }
    })
    $form.Add_FormClosing({ try { Save-Checked } catch { } })

    return $form
}

function Set-LaunchButtons([bool]$enabled) {
    foreach ($b in $script:LaunchButtons) { $b.Enabled = $enabled }
}

function Save-Checked {
    $list = @()
    for ($i = 0; $i -lt $script:Clb.Items.Count; $i++) { if ($script:Clb.GetItemChecked($i)) { $list += $script:Accounts[$i].Label } }
    $script:S.Checked = $list
    Save-Settings
}

function Refresh-Accounts {
    $script:Lb.Items.Clear()
    $script:Clb.Items.Clear()
    foreach ($a in $script:Accounts) {
        [void]$script:Lb.Items.Add(('{0}   ({1})' -f $a.Label, $a.Username))
        [void]$script:Clb.Items.Add($a.Label, ($script:S.Checked -contains $a.Label))
    }
    Update-GridInfo
}

function Refresh-WindowList {
    $script:LbWin.Items.Clear()
    foreach ($h in [WizWin]::GetHandles()) {
        $r = [WizWin]::GetRect($h); $c = [WizWin]::GetClientSize($h)
        [void]$script:LbWin.Items.Add(('{0}  -  game {1}x{2} at ({3}, {4}){5}' -f [WizWin]::GetTitle($h), $c[0], $c[1], $r[0], $r[1], $(if ([WizWin]::IsBorderless($h)) { ', borderless' } else { '' })))
    }
    if ($script:LbWin.Items.Count -eq 0) { [void]$script:LbWin.Items.Add('(no Wizard101 windows open)') }
}

function Update-GridInfo {
    if (-not $script:GridInfo) { return }
    $cells = @(Get-Cells)
    $c = $cells[0]
    $res = Get-BestResolution $c.W $c.H
    $cr = Get-GridSize ([math]::Max($script:Accounts.Count, @([WizWin]::GetHandles()).Count))
    $script:GridInfo.Text = ('Grid {0} x {1}: each cell is {2}x{3}. Auto-resolution will use {4}x{5}.' -f $cr[0], $cr[1], $c.W, $c.H, $res.W, $res.H)
}

# ============================================================ start
try {
    # Hide the console window if one was opened for us
    $con = [WizWin]::GetConsoleWindow()
    if ($con -ne [IntPtr]::Zero) { [WizWin]::ShowWindow($con, 0) | Out-Null }

    Load-Settings
    if (-not (Initialize-Vault)) { return }
    $main = Build-MainForm
    Refresh-Accounts
    Update-GridInfo
    [void]$main.ShowDialog()
} catch {
    Show-Error ("Wiz Launcher hit an error:`n`n{0}`n`nLine {1}" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
}
