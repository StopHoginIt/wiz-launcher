<#
  Wiz Launcher - Wizard101 multi-account launcher for Windows (US servers)
  https://github.com/StopHoginIt/wiz-launcher

  - Launches the accounts you tick and logs each one in by sending keystrokes to
    its own game window (no WizWalker, no memory reading, nothing injected).
  - Keeps the logins in an encrypted vault (AES-256 + HMAC-SHA256, PBKDF2 key
    from your master password).
  - Tiles the windows in a grid, sets each game's own resolution to fit its tile
    (windows are never stretched), optional borderless windows, save/restore layout.
  - Keeps itself up to date: checks GitHub for a newer Wiz Launcher when it opens.
  - Checks for Wizard101 updates before launching. If one is out, it opens
    KingsIsle's own launcher, logs in there, waits for the patch, then carries on.

  The only game files it changes are the video settings in Bin\config.xml and
  Bin\preferences.xml (resolution, windowed mode, window position) - the same
  things you can set in the game's Options. The originals are backed up first.

  Your data (vault, settings, backups, log) lives in %APPDATA%\WizLauncher.
  Requires Windows 10/11 (Windows PowerShell 5.1 is built in).
#>
param(
    [switch]$Preview,     # show the window with made-up accounts (no vault, nothing saved)
    [switch]$Restarted    # started by Wiz Launcher itself after an update: wait for the old copy to close
)

$AppVersion = '0.4.0'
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
# GitHub needs TLS 1.2; older .NET Framework versions don't offer it by default.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

# Always run as 64-bit Windows PowerShell 5.1 in a hidden classic console: PowerShell 7 can't
# compile the helpers below, 32-bit PowerShell can't send the login keys, and a Windows Terminal
# window can't be hidden (closing it would close Wiz Launcher).
if (-not $env:WIZ_REHOSTED -and [Environment]::OSVersion.Platform -eq 'Win32NT' -and (
        $PSVersionTable.PSEdition -eq 'Core' -or $env:WT_SESSION -or
        ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess))) {
    # From a 32-bit process the 64-bit System32 is reachable as Sysnative; conhost itself is 64-bit
    # and sees the real System32, so powershell.exe is always given by its System32 path.
    $sys = if (Test-Path -LiteralPath "$env:SystemRoot\Sysnative") { "$env:SystemRoot\Sysnative" } else { "$env:SystemRoot\System32" }
    $ps64 = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $oldWt = $env:WT_SESSION
    $env:WIZ_REHOSTED = '1'
    Remove-Item Env:WT_SESSION -ErrorAction SilentlyContinue
    try {
        Start-Process -FilePath "$sys\conhost.exe" -WindowStyle Hidden -ArgumentList ('"{0}" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{1}"{2}{3}' -f $ps64, $PSCommandPath, $(if ($Preview) { ' -Preview' } else { '' }), $(if ($Restarted) { ' -Restarted' } else { '' }))
    } finally {
        # the new process has its own copy; leave the calling shell as it was
        Remove-Item Env:WIZ_REHOSTED -ErrorAction SilentlyContinue
        if ($oldWt) { $env:WT_SESSION = $oldWt }
    }
    exit
}

# ============================================================ Win32 + network + crypto helpers (C# 5)
# Bump $WizApiVersion whenever the C# below changes: a PowerShell window that already
# loaded an older copy can't load the new one, so it has to be closed first.
$WizApiVersion = 4
$loaded = 'WizWin' -as [type]
if ($loaded -and $loaded::ApiVersion -ne $WizApiVersion) {
    throw 'Wiz Launcher was updated while this PowerShell window was open. Close this window and start Wiz Launcher again.'
}
if (-not $loaded) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public static class WizWin {
    public const int ApiVersion = 4;

    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeoutW(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeoutStr(IntPtr h, uint msg, IntPtr w, string l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeoutBuf(IntPtr h, uint msg, IntPtr w, StringBuilder l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowTextW(IntPtr hWnd, string text);
    [DllImport("user32.dll")] public static extern bool EnableWindow(IntPtr hWnd, bool enable);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong32(IntPtr h, int idx);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern int SetWindowLong32(IntPtr h, int idx, int val);
    [DllImport("user32.dll")] private static extern bool AdjustWindowRectEx(ref RECT r, int style, bool menu, int exStyle);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr dlg, int id);
    [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] private static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] private static extern IntPtr SetFocus(IntPtr h);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint PrivateExtractIconsW(string file, int index, int cx, int cy, IntPtr[] icons, int[] ids, uint n, uint flags);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
    [DllImport("user32.dll")] private static extern bool FlashWindow(IntPtr h, bool invert);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    private const string WizClass = "Wizard Graphical Client";
    private const uint WM_SETTEXT = 0x000C, WM_GETTEXT = 0x000D, WM_GETTEXTLENGTH = 0x000E;
    private const uint WM_KEYDOWN = 0x0100, WM_KEYUP = 0x0101, WM_CHAR = 0x0102, WM_COMMAND = 0x0111;
    private const uint EM_SETPASSWORDCHAR = 0x00CC, EM_GETPASSWORDCHAR = 0x00D2;
    private const int EN_SETFOCUS = 0x0100, EN_KILLFOCUS = 0x0200;
    private const uint SMTO_ABORTIFHUNG = 0x0002;
    private const uint SendTimeoutMs = 3000;
    private const int SW_RESTORE = 9;
    private const int GWL_STYLE = -16, GWL_EXSTYLE = -20;
    private const int WS_CAPTION = 0x00C00000, WS_SYSMENU = 0x00080000, WS_MINIMIZEBOX = 0x00020000;
    private const int WS_OVERLAPPEDWINDOW = 0x00CF0000, WS_VISIBLE = 0x10000000;
    private const int WS_EX_EDGES = 0x00000001 | 0x00000100 | 0x00000200 | 0x00020000;   // DLGMODALFRAME | WINDOWEDGE | CLIENTEDGE | STATICEDGE
    private const uint SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010, SWP_FRAMECHANGED = 0x0020, SWP_SHOWWINDOW = 0x0040;

    // Sends a message but gives up if the target window is hung, so Wiz Launcher never freezes with it.
    private static bool Send(IntPtr h, uint msg, IntPtr w, IntPtr l) {
        IntPtr r;
        return SendMessageTimeoutW(h, msg, w, l, SMTO_ABORTIFHUNG, SendTimeoutMs, out r) != IntPtr.Zero;
    }
    private static bool SendText(IntPtr h, uint msg, string text) {
        IntPtr r;
        return SendMessageTimeoutStr(h, msg, IntPtr.Zero, text, SMTO_ABORTIFHUNG, SendTimeoutMs, out r) != IntPtr.Zero;
    }

    // ---- Wizard101 game windows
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

    public static int GetPid(IntPtr h) {
        uint pid; GetWindowThreadProcessId(h, out pid);
        return (int)pid;
    }

    // Sets another program's window title without hanging if that window is frozen.
    public static bool SetTitle(IntPtr h, string text) { return SendText(h, WM_SETTEXT, text); }

    public static string GetTitle(IntPtr h) {
        StringBuilder sb = new StringBuilder(512);
        GetWindowTextW(h, sb, 512);
        return sb.ToString();
    }

    // Types text as WM_CHAR messages. Returns false if the window stopped responding or closed.
    public static bool TypeText(IntPtr h, string text, int delayMs) {
        foreach (char c in text) {
            if (!Send(h, WM_CHAR, new IntPtr((int)c), IntPtr.Zero)) return false;
            if (delayMs > 0) Thread.Sleep(delayMs);
        }
        return true;
    }

    // A real key press (WM_KEYDOWN + WM_KEYUP). The game ignores Tab and Enter sent as WM_CHAR.
    public static bool KeyPress(IntPtr h, int vk, int scan) {
        int down = 1 | (scan << 16);
        int up = unchecked(down | (1 << 30) | (int)0x80000000);
        if (!Send(h, WM_KEYDOWN, new IntPtr(vk), new IntPtr(down))) return false;
        Thread.Sleep(30);
        return Send(h, WM_KEYUP, new IntPtr(vk), new IntPtr(up));
    }
    public static bool PressTab(IntPtr h) { return KeyPress(h, 0x09, 0x0F); }
    public static bool PressEnter(IntPtr h) { return KeyPress(h, 0x0D, 0x1C); }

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

    // Reads the username box (another program's edit control needs WM_GETTEXT; GetWindowText returns "").
    public static string OfficialUsername(IntPtr dlg) {
        IntPtr u = GetDlgItem(dlg, OfficialUser);
        if (u == IntPtr.Zero) return "";
        IntPtr len;
        if (SendMessageTimeoutW(u, WM_GETTEXTLENGTH, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, SendTimeoutMs, out len) == IntPtr.Zero) return "";
        int n = Math.Min(256, (int)len) + 1;
        StringBuilder sb = new StringBuilder(n);
        IntPtr r;
        SendMessageTimeoutBuf(u, WM_GETTEXT, new IntPtr(n), sb, SMTO_ABORTIFHUNG, SendTimeoutMs, out r);
        return sb.ToString();
    }

    // Masks the password box first (it has no password style of its own) and checks the mask took,
    // then fills both boxes. WM_SETTEXT on a single-line edit sends EN_CHANGE, which enables Login.
    // Returns false (and sends no password) if the boxes aren't what we expect.
    public static bool FillOfficialLogin(IntPtr dlg, string user, string pass) {
        IntPtr u = GetDlgItem(dlg, OfficialUser), p = GetDlgItem(dlg, OfficialPass);
        if (u == IntPtr.Zero || p == IntPtr.Zero) return false;
        StringBuilder cls = new StringBuilder(32);
        GetClassNameW(p, cls, 32);
        if (cls.ToString() != "Edit") return false;
        Send(p, EM_SETPASSWORDCHAR, new IntPtr('*'), IntPtr.Zero);
        IntPtr mask;
        if (SendMessageTimeoutW(p, EM_GETPASSWORDCHAR, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, SendTimeoutMs, out mask) == IntPtr.Zero || mask.ToInt32() != '*') return false;
        return SendText(u, WM_SETTEXT, user) && SendText(p, WM_SETTEXT, pass);
    }

    // Fallback 1: tell the dialog each box got and lost focus (clears the "Password..." placeholder state).
    public static void NotifyOfficialFocus(IntPtr dlg) {
        foreach (int id in new int[] { OfficialUser, OfficialPass }) {
            IntPtr e = GetDlgItem(dlg, id);
            Send(dlg, WM_COMMAND, new IntPtr((EN_SETFOCUS << 16) | id), e);
            Send(dlg, WM_COMMAND, new IntPtr((EN_KILLFOCUS << 16) | id), e);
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
        PostMessageW(dlg, WM_COMMAND, new IntPtr(OfficialButton), GetDlgItem(dlg, OfficialButton));
    }

    // ---- window geometry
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
    // Borderless: title bar, borders and edges are removed and the window is sized to exactly the game resolution.
    public static void Place(IntPtr h, int cx, int cy, int cw, int ch, bool borderless) {
        if (IsIconic(h) || IsZoomed(h)) { ShowWindow(h, SW_RESTORE); Thread.Sleep(150); }
        int style = GetWindowLong32(h, GWL_STYLE);
        int ex = GetWindowLong32(h, GWL_EXSTYLE);
        bool hasCaption = (style & WS_CAPTION) == WS_CAPTION;
        int[] client = GetClientSize(h);
        int newStyle = style, newEx = ex;
        int outW, outH;
        if (borderless) {
            newStyle = (style & ~WS_OVERLAPPEDWINDOW) | WS_VISIBLE;
            newEx = ex & ~WS_EX_EDGES;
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
        if (newEx != ex) SetWindowLong32(h, GWL_EXSTYLE, newEx);
        int x = cx + Math.Max(0, (cw - outW) / 2);
        int y = cy + Math.Max(0, (ch - outH) / 2);
        uint flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW;
        SetWindowPos(h, IntPtr.Zero, x, y, outW, outH, flags);
        // If any frame is left, grow the window so the game picture keeps its exact size (never scaled).
        int[] now = GetClientSize(h);
        int dw = client[0] - now[0], dh = client[1] - now[1];
        if ((dw != 0 || dh != 0) && client[0] > 0 && client[1] > 0) SetWindowPos(h, IntPtr.Zero, x, y, outW + dw, outH + dh, flags);
    }

    // ---- looks: app icon at a given size, Windows 11 title-bar colour, taskbar flash
    public static IntPtr ExtractIcon(string file, int size) {
        IntPtr[] icons = new IntPtr[1]; int[] ids = new int[1];
        try { if (PrivateExtractIconsW(file, 0, size, size, icons, ids, 1, 0) > 0) return icons[0]; } catch { }
        return IntPtr.Zero;
    }

    public static void SetCaptionColor(IntPtr h, int r, int g, int b) {
        try {
            int c = r | (g << 8) | (b << 16);
            DwmSetWindowAttribute(h, 35, ref c, 4);    // DWMWA_CAPTION_COLOR (Windows 11; ignored on Windows 10)
            int t = 0x00FFFFFF;
            DwmSetWindowAttribute(h, 36, ref t, 4);    // DWMWA_TEXT_COLOR
        } catch { }
    }

    public static void Flash(IntPtr h) { try { FlashWindow(h, true); } catch { } }
}

// Asks the Wizard101 patch server which game build is current, the same first
// question KingsIsle's own launcher and the game client ask (MSG_LATEST_FILE_LIST_V2).
// Read-only: no login, nothing is downloaded.
public static class WizPatch {
    private static void Fail() { throw new Exception("Unexpected reply from the patch server."); }

    // Reads exactly n bytes, giving up at the overall deadline (not just per read).
    private static byte[] ReadExact(System.Net.Sockets.NetworkStream s, int n, DateTime end) {
        byte[] b = new byte[n];
        int off = 0;
        while (off < n) {
            int left = (int)(end - DateTime.UtcNow).TotalMilliseconds;
            if (left <= 0) throw new Exception("The patch server did not answer in time.");
            s.ReadTimeout = left;
            int r = s.Read(b, off, n - off);
            if (r <= 0) throw new Exception("The patch server closed the connection.");
            off += r;
        }
        return b;
    }

    private static byte[] ReadFrame(System.Net.Sockets.NetworkStream s, DateTime end) {
        byte[] h = ReadExact(s, 4, end);
        if (BitConverter.ToUInt16(h, 0) != 0xF00D) Fail();
        int len = BitConverter.ToUInt16(h, 2);
        if (len >= 0x8000) len = (int)BitConverter.ToUInt32(ReadExact(s, 4, end), 0);
        if (len < 5 || len > (1 << 20)) Fail();
        return ReadExact(s, len, end);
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

    private static uint U32(byte[] b, ref int o) {
        if (o + 4 > b.Length) Fail();
        uint v = BitConverter.ToUInt32(b, o); o += 4;
        return v;
    }

    private static string ReadStr(byte[] b, ref int o) {
        if (o + 2 > b.Length) Fail();
        int n = BitConverter.ToUInt16(b, o);
        if (o + 2 + n > b.Length) Fail();
        string v = Encoding.ASCII.GetString(b, o + 2, n);
        o += 2 + n;
        return v;
    }

    // Returns { FileListUrl, UrlPrefix, FileListSize, FileListCrc (hex) }
    public static string[] GetLatestFileList(string host, int port, int timeoutMs) {
        DateTime end = DateTime.UtcNow.AddMilliseconds(timeoutMs);
        using (System.Net.Sockets.TcpClient tcp = new System.Net.Sockets.TcpClient()) {
            IAsyncResult ar = tcp.BeginConnect(host, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) throw new Exception("Could not reach the Wizard101 patch server.");
            tcp.EndConnect(ar);
            System.Net.Sockets.NetworkStream s = tcp.GetStream();
            s.WriteTimeout = timeoutMs;
            while (true) {
                byte[] f = ReadFrame(s, end);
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
                    U32(f, ref o); U32(f, ref o);             // type, time
                    uint size = U32(f, ref o);
                    uint crc = U32(f, ref o);
                    string url = ReadStr(f, ref o);
                    string prefix = ReadStr(f, ref o);
                    return new string[] { url, prefix, size.ToString(), crc.ToString("X8") };
                }
            }
        }
    }

    // The same, on a background thread, so the window keeps responding while it waits.
    public static Task<string[]> GetLatestFileListAsync(string host, int port, int timeoutMs) {
        return Task.Factory.StartNew(() => GetLatestFileList(host, port, timeoutMs));
    }
}

public static class WizVault {
    private const int Iterations = 200000;

    // PBKDF2-HMAC-SHA256 written out by hand: same bytes as Rfc2898DeriveBytes(password, salt, iter,
    // SHA256) but works on every .NET Framework 4.5+, not just 4.7.2+.
    private static byte[] Derive(string password, byte[] salt, int iter) {
        byte[] pw = new UTF8Encoding(false).GetBytes(password);
        byte[] output = new byte[64];
        try {
            using (HMACSHA256 hmac = new HMACSHA256(pw)) {
                for (int block = 1; block <= 2; block++) {
                    byte[] input = new byte[salt.Length + 4];
                    Buffer.BlockCopy(salt, 0, input, 0, salt.Length);
                    input[salt.Length] = (byte)(block >> 24); input[salt.Length + 1] = (byte)(block >> 16);
                    input[salt.Length + 2] = (byte)(block >> 8); input[salt.Length + 3] = (byte)block;
                    byte[] u = hmac.ComputeHash(input);
                    byte[] t = (byte[])u.Clone();
                    for (int i = 1; i < iter; i++) {
                        u = hmac.ComputeHash(u);
                        for (int j = 0; j < t.Length; j++) t[j] ^= u[j];
                    }
                    Buffer.BlockCopy(t, 0, output, (block - 1) * 32, 32);
                    Wipe(t); Wipe(u);
                }
            }
            return output;
        } finally { Wipe(pw); }
    }

    // After an unlock (or the first save) the derived keys are kept, so later saves don't
    // repeat the slow key derivation. Each save still uses a fresh random IV.
    private static string cachePassword;
    private static byte[] cacheSalt, cacheEnc, cacheMac;
    private static int cacheIter;
    private static void Remember(string password, byte[] salt, int iter, byte[] enc, byte[] mac) {
        Forget();
        cachePassword = password; cacheSalt = salt; cacheIter = iter;
        cacheEnc = (byte[])enc.Clone(); cacheMac = (byte[])mac.Clone();
    }
    public static void Forget() { Wipe(cacheEnc); Wipe(cacheMac); cachePassword = null; cacheEnc = null; cacheMac = null; cacheSalt = null; }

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

    private static void Wipe(byte[] b) { if (b != null) Array.Clear(b, 0, b.Length); }

    public static string Encrypt(string plain, string password) {
        byte[] salt; int iter;
        byte[] encKey = new byte[32], macKey = new byte[32], p = null;
        if (cachePassword != null && string.Equals(cachePassword, password, StringComparison.Ordinal)) {
            salt = cacheSalt; iter = cacheIter;
            Buffer.BlockCopy(cacheEnc, 0, encKey, 0, 32);
            Buffer.BlockCopy(cacheMac, 0, macKey, 0, 32);
        } else {
            salt = Random(16); iter = Iterations;
            byte[] keys = Derive(password, salt, iter);
            Buffer.BlockCopy(keys, 0, encKey, 0, 32);
            Buffer.BlockCopy(keys, 32, macKey, 0, 32);
            Wipe(keys);
            Remember(password, salt, iter, encKey, macKey);
        }
        byte[] iv = Random(16);
        try {
            byte[] ct;
            using (Aes aes = Aes.Create()) {
                aes.KeySize = 256; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
                aes.Key = encKey; aes.IV = iv;
                using (ICryptoTransform t = aes.CreateEncryptor()) {
                    p = Encoding.UTF8.GetBytes(plain);
                    ct = t.TransformFinalBlock(p, 0, p.Length);
                }
            }
            byte[] mac = Mac(macKey, iv, ct);
            return "WZV1:" + iter + ":" + Convert.ToBase64String(salt) + ":" + Convert.ToBase64String(iv) + ":" +
                   Convert.ToBase64String(ct) + ":" + Convert.ToBase64String(mac);
        } finally { Wipe(encKey); Wipe(macKey); Wipe(p); }
    }

    // True when the file looks like a vault at all (so a failed unlock means a wrong password, not damage).
    public static bool IsWellFormed(string blob) {
        try {
            string[] p = (blob ?? "").Trim().Split(':');
            if (p.Length != 6 || p[0] != "WZV1") return false;
            int iter;
            if (!int.TryParse(p[1], out iter) || iter < 10000 || iter > 10000000) return false;
            return Convert.FromBase64String(p[2]).Length == 16 && Convert.FromBase64String(p[3]).Length == 16 &&
                   Convert.FromBase64String(p[4]).Length > 0 && Convert.FromBase64String(p[5]).Length == 32;
        } catch { return false; }
    }

    // Returns null when the password is wrong or the file is damaged.
    public static string Decrypt(string blob, string password) {
        if (!IsWellFormed(blob)) return null;
        string[] p = blob.Trim().Split(':');
        int iter = int.Parse(p[1]);
        byte[] salt = Convert.FromBase64String(p[2]), iv = Convert.FromBase64String(p[3]);
        byte[] ct = Convert.FromBase64String(p[4]), mac = Convert.FromBase64String(p[5]);
        byte[] keys = Derive(password, salt, iter);
        byte[] encKey = new byte[32], macKey = new byte[32], plain = null;
        try {
            Buffer.BlockCopy(keys, 0, encKey, 0, 32);
            Buffer.BlockCopy(keys, 32, macKey, 0, 32);
            byte[] check = Mac(macKey, iv, ct);
            int diff = 0;
            for (int i = 0; i < mac.Length; i++) diff |= check[i] ^ mac[i];   // constant-time compare
            if (diff != 0) return null;
            using (Aes aes = Aes.Create()) {
                aes.KeySize = 256; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
                aes.Key = encKey; aes.IV = iv;
                using (ICryptoTransform t = aes.CreateDecryptor()) {
                    plain = t.TransformFinalBlock(ct, 0, ct.Length);
                    Remember(password, salt, iter, encKey, macKey);
                    return Encoding.UTF8.GetString(plain);
                }
            }
        } catch (CryptographicException) { return null; }
        finally { Wipe(keys); Wipe(encKey); Wipe(macKey); Wipe(plain); }
    }
}
'@ -ReferencedAssemblies 'System.Core'
}

# ============================================================ paths & constants
$DataDir      = Join-Path $env:APPDATA 'WizLauncher'
$VaultPath    = Join-Path $DataDir 'vault.dat'
$SettingsPath = Join-Path $DataDir 'settings.json'
$BackupDir    = Join-Path $DataDir 'backup'
$LogPath      = Join-Path $DataDir 'launcher.log'
$OldCredDir   = Join-Path $env:APPDATA 'WizMulti'

$LoginServer        = 'login.us.wizard101.com'
$LoginPort          = 12000
$PatchServer        = 'patch.us.wizard101.com'
$PatchPortWeb       = 12500       # wizard101.com installs
$PatchPortSteam     = 12700       # Steam installs (updated by Steam itself)
$PatchCheckMs       = 6000        # give up on the update check after this long
$UpdateCacheSec     = 60
$WindowWaitSec      = 45          # how long to wait for a new game window
$OfficialLoginSec   = 90          # how long to wait for the official launcher's login box
$PatchWaitMin       = 45          # how long to wait for an update to install
$PatchDoneGraceSec  = 60          # after revision.dat changes, wait this long for "Play" before calling it done
$TitlePrefix        = 'Wizard101 - '
$GameSettingFiles   = @('config.xml', 'preferences.xml')
$Layouts            = @('Auto', '2x1', '1x2', '2x2', '3x2', '2x3', '3x3', '4x3', '4x4')
$FallbackResolutions = @('800x600','1024x768','1152x864','1280x720','1280x800','1280x960','1280x1024','1366x768','1440x900','1600x900','1600x1200','1680x1050','1920x1080','2560x1440')
$RememberEntropy    = [Text.Encoding]::UTF8.GetBytes('WizLauncher-remember-v1')
# Where new versions of Wiz Launcher come from: the main branch on GitHub. A new version is
# published by raising $AppVersion (and adding a CHANGELOG.md section) and pushing to main.
# WIZ_UPDATE_URL can point somewhere else for testing (http(s):// or file:///.../).
$AppUpdateUrl       = if ($env:WIZ_UPDATE_URL) { $env:WIZ_UPDATE_URL } else { 'https://raw.githubusercontent.com/StopHoginIt/wiz-launcher/main/' }
$AppUpdatePage      = 'https://github.com/StopHoginIt/wiz-launcher'
$AppUpdateFiles     = @('WizLauncher.ps1', 'Wiz Launcher.bat')
$AppUpdateTimeoutMs = 20000

# ============================================================ files (written safely)
# Writes to a temp file first and swaps it in, keeping the previous copy as .bak,
# so a crash or full disk in the middle of a save can't wipe the file.
function Write-FileAtomic([string]$path, [string]$text) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    $tmp = "$path.tmp"
    [IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding($false)))
    if ([IO.File]::Exists($path)) {
        try { [IO.File]::Replace($tmp, $path, "$path.bak") }
        catch {
            [IO.File]::Copy($path, "$path.bak", $true)
            [IO.File]::Copy($tmp, $path, $true)
            [IO.File]::Delete($tmp)
        }
    } else {
        [IO.File]::Move($tmp, $path)
    }
}

# ============================================================ finding the game
function Test-WizBin([string]$dir) {
    return [bool]($dir -and [IO.File]::Exists((Join-Path $dir 'WizardGraphicalClient.exe')))
}

# Accepts the Bin folder or the Wizard101 folder above it. Returns the Bin folder or ''.
function Resolve-WizBin([string]$dir) {
    if (-not $dir) { return '' }
    $dir = $dir.Trim().Trim('"').TrimEnd('\')
    if (Test-WizBin $dir) { return $dir }
    $bin = Join-Path $dir 'Bin'
    if (Test-WizBin $bin) { return $bin }
    return ''
}

function Find-WizBin {
    $roots = New-Object System.Collections.ArrayList
    if ($env:ProgramData) { [void]$roots.Add((Join-Path $env:ProgramData 'KingsIsle Entertainment\Wizard101')) }
    # Steam: its own folder plus every library listed in libraryfolders.vdf
    $steamDirs = @()
    try { $steamDirs += (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath -replace '/', '\' } catch { }
    if (${env:ProgramFiles(x86)}) { $steamDirs += Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    if ($env:ProgramFiles) { $steamDirs += Join-Path $env:ProgramFiles 'Steam' }
    foreach ($sd in ($steamDirs | Where-Object { $_ } | Select-Object -Unique)) {
        [void]$roots.Add((Join-Path $sd 'steamapps\common\Wizard101'))
        $vdf = Join-Path $sd 'steamapps\libraryfolders.vdf'
        if ([IO.File]::Exists($vdf)) {
            foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
                [void]$roots.Add((Join-Path ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps\common\Wizard101'))
            }
        }
    }
    # Installed programs list
    foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        try {
            Get-ItemProperty -Path $key -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -like '*Wizard101*' -and $_.InstallLocation } |
                ForEach-Object { [void]$roots.Add($_.InstallLocation) }
        } catch { }
    }
    foreach ($r in $roots) { $b = Resolve-WizBin $r; if ($b) { return $b } }
    return ''
}

# Path of a file in the Bin folder, or $null when no Bin folder is set.
function Get-BinFile([string]$name) {
    if (-not $script:S.BinPath) { return $null }
    return Join-Path $script:S.BinPath $name
}
function Get-GameExe { Get-BinFile 'WizardGraphicalClient.exe' }
function Get-GameRoot { if ($script:S.BinPath) { Split-Path -Parent $script:S.BinPath } else { $null } }
function Test-SteamInstall { [bool]((Get-GameRoot) -match '\\steamapps\\') }

# ============================================================ settings
$script:Defaults = [ordered]@{
    BinPath            = ''
    Layout             = 'Auto'
    Monitor            = ''        # device name, '' = main monitor
    Borderless         = $true
    CoverTaskbar       = $true
    PackWindows        = $true     # windows edge to edge, spare space at the screen edges
    AutoResolution     = $true
    ArrangeAfterLaunch = $true
    LoginWaitSeconds   = 6
    KeyDelayMs         = 15
    Checked            = @()
    SavedLayout        = @{}
    RememberKey        = ''
    ShortcutOffered    = $false
    CheckGameUpdates   = $true
    OfficialAutoLogin  = $true
    LaunchOnStart      = $false
    WindowPos          = ''        # "x,y" of the Wiz Launcher window, '' = centered
    CheckAppUpdates    = $true     # look for a newer Wiz Launcher when it opens
    SkippedAppVersion  = ''        # "No" to an update: don't ask again until a newer one
    JustUpdatedFrom    = ''        # set right before an update restart, shown once afterwards
}
$script:S = [ordered]@{}
foreach ($k in $script:Defaults.Keys) { $script:S[$k] = $script:Defaults[$k] }
$script:StartupNotes = New-Object System.Collections.ArrayList   # shown in the log once the window is up

function Import-Settings {
    if ([IO.File]::Exists($SettingsPath)) {
        $j = $null
        try { $j = [IO.File]::ReadAllText($SettingsPath) | ConvertFrom-Json }
        catch {
            try { [IO.File]::Copy($SettingsPath, "$SettingsPath.bad", $true) } catch { }
            [void]$script:StartupNotes.Add('settings.json was damaged, so default settings are being used (the old file is saved as settings.json.bad).')
        }
        if ($j) {
            foreach ($p in $j.PSObject.Properties) {
                $n = $p.Name; $v = $p.Value
                if (-not $script:Defaults.Contains($n)) { continue }
                $def = $script:Defaults[$n]
                if ($n -eq 'SavedLayout') {
                    $h = @{}
                    if ($v) { foreach ($q in $v.PSObject.Properties) { $h[$q.Name] = [string]$q.Value } }
                    $script:S.SavedLayout = $h
                } elseif ($n -eq 'Checked') {
                    $script:S.Checked = @($v | Where-Object { $_ } | ForEach-Object { [string]$_ })
                } elseif ($def -is [bool]) {
                    $script:S[$n] = [bool]$v
                } elseif ($def -is [int]) {
                    $i = 0
                    if ([int]::TryParse([string]$v, [ref]$i)) { $script:S[$n] = $i }
                } else {
                    $script:S[$n] = [string]$v
                }
            }
        }
    }
    # Keep values in range so a hand-edited file can't break anything
    if ($Layouts -notcontains $script:S.Layout) { $script:S.Layout = 'Auto' }
    $script:S.LoginWaitSeconds = [math]::Min(60, [math]::Max(2, [int]$script:S.LoginWaitSeconds))
    $script:S.KeyDelayMs = [math]::Min(200, [math]::Max(0, [int]$script:S.KeyDelayMs))
    $script:S.BinPath = Resolve-WizBin $script:S.BinPath
    if (-not $script:S.BinPath) { $script:S.BinPath = Find-WizBin }
}

function Save-Settings {
    if ($Preview) { return }
    Write-FileAtomic $SettingsPath ($script:S | ConvertTo-Json -Depth 5)
}

# ============================================================ log (window + file, never usernames or passwords)
function Start-LogFile {
    if ($Preview) { return }
    try {
        New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
        if ([IO.File]::Exists($LogPath) -and (New-Object IO.FileInfo($LogPath)).Length -gt 200KB) {
            $keep = [IO.File]::ReadAllLines($LogPath) | Select-Object -Last 1000
            [IO.File]::WriteAllLines($LogPath, [string[]]$keep)
        }
        [IO.File]::AppendAllText($LogPath, ("`r`n===== Wiz Launcher {0} started {1:yyyy-MM-dd HH:mm:ss} =====`r`n" -f $AppVersion, (Get-Date)))
    } catch { }
}

# ============================================================ vault (accounts)
$script:Accounts = New-Object System.Collections.ArrayList
$script:Master = $null

function Save-Vault {
    if ($Preview) { return }
    $list = @($script:Accounts | ForEach-Object { [ordered]@{ Label = $_.Label; Username = $_.Username; Password = $_.Password } })
    $json = if ($list.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject $list -Depth 3 -Compress }
    Write-FileAtomic $VaultPath ([WizVault]::Encrypt($json, $script:Master))
}

# Returns 'ok', 'wrong' (password) or 'damaged' (the file isn't a readable vault)
function Open-Vault([string]$password) {
    $blob = [IO.File]::ReadAllText($VaultPath)
    if (-not [WizVault]::IsWellFormed($blob)) { return 'damaged' }
    $plain = [WizVault]::Decrypt($blob, $password)
    if ($null -eq $plain) { return 'wrong' }
    $script:Accounts.Clear()
    # Windows PowerShell 5.1 outputs a JSON array as a single object: assign first, then loop
    # (wrapping the call in @() would turn several accounts into one).
    $arr = ConvertFrom-Json -InputObject $plain
    foreach ($a in $arr) {
        if ($null -eq $a) { continue }
        [void]$script:Accounts.Add([pscustomobject]@{ Label = [string]$a.Label; Username = [string]$a.Username; Password = [string]$a.Password })
    }
    $script:Master = $password
    return 'ok'
}

# "Unlock automatically": the master password protected by Windows for this Windows user (DPAPI).
function Protect-Text([string]$text) {
    $b = [Text.Encoding]::UTF8.GetBytes($text)
    [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect($b, $RememberEntropy, 'CurrentUser'))
}
function Unprotect-Text([string]$b64) {
    foreach ($ent in @($RememberEntropy, $null)) {     # $null = saved by an older version
        try {
            $b = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($b64), $ent, 'CurrentUser')
            return [Text.Encoding]::UTF8.GetString($b)
        } catch { }
    }
    return $null
}
function Set-RememberKey([bool]$on) {
    $script:S.RememberKey = if ($on -and $script:Master) { Protect-Text $script:Master } else { '' }
    Save-Settings
}

# Bring in logins saved by the older wiz-multi script (Windows-encrypted .xml files)
function Import-OldLogins {
    $n = 0; $files = @()
    if (Test-Path -LiteralPath $OldCredDir) {
        foreach ($f in Get-ChildItem -LiteralPath $OldCredDir -Filter '*.xml' | Sort-Object Name) {
            try {
                $c = Import-Clixml -LiteralPath $f.FullName
                $label = [IO.Path]::GetFileNameWithoutExtension($f.Name)
                $files += $f.FullName
                if ($script:Accounts | Where-Object { $_.Label -eq $label }) { continue }
                [void]$script:Accounts.Add([pscustomobject]@{ Label = $label; Username = $c.UserName.TrimStart('\'); Password = $c.GetNetworkCredential().Password })
                $n++
            } catch { [void]$script:StartupNotes.Add("Could not import the old login file $($f.Name).") }
        }
    }
    return @{ Count = $n; Files = $files }
}

# ============================================================ UI basics
function Initialize-Ui {
    [WizWin]::SetProcessDPIAware() | Out-Null
    [System.Windows.Forms.Application]::EnableVisualStyles()
    # Can only be set before the first window of the process; a second run in the same
    # PowerShell window keeps the first setting.
    try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException') } catch { }
    if ($global:WizThreadHandler) { [System.Windows.Forms.Application]::remove_ThreadException($global:WizThreadHandler) }
    $global:WizThreadHandler = [System.Threading.ThreadExceptionEventHandler]{
        param($s, $e)
        try { Write-Log "Error: $($e.Exception.Message)" } catch { }
        Show-Error "Something went wrong:`n`n$($e.Exception.Message)"
    }
    [System.Windows.Forms.Application]::add_ThreadException($global:WizThreadHandler)
    $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $script:Scale = [math]::Max(1.0, $g.DpiX / 96.0)
    $g.Dispose()
    $script:UiFont   = New-Object System.Drawing.Font('Segoe UI', 9)
    $script:UiBold   = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
    $script:LogFont  = New-Object System.Drawing.Font('Consolas', 9)
    $script:Accent   = [System.Drawing.Color]::FromArgb(91, 63, 168)     # Wizard purple
    $script:AccentDk = [System.Drawing.Color]::FromArgb(48, 32, 110)
    $script:Muted    = [System.Drawing.Color]::FromArgb(96, 96, 104)
    $script:Good     = [System.Drawing.Color]::FromArgb(24, 128, 72)
    $script:Bad      = [System.Drawing.Color]::FromArgb(178, 34, 34)
    $script:Tips     = New-Object System.Windows.Forms.ToolTip
    $script:Tips.AutoPopDelay = 15000; $script:Tips.InitialDelay = 400
    $script:AppIcon  = Get-AppIcon
}
function Px([int]$v) { [int]($v * $script:Scale) }

# The game's own icon (sharp at high DPI), or a drawn star badge when the game isn't found.
function Get-AppIcon {
    $exe = Get-GameExe
    if ($exe -and [IO.File]::Exists($exe)) {
        $h = [WizWin]::ExtractIcon($exe, (Px 32))
        if ($h -ne [IntPtr]::Zero) { return [System.Drawing.Icon]::FromHandle($h) }
        try { return [System.Drawing.Icon]::ExtractAssociatedIcon($exe) } catch { }
    }
    $s = 64
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $rect = New-Object System.Drawing.Rectangle 0, 0, $s, $s
    $bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::FromArgb(120, 84, 210), [System.Drawing.Color]::FromArgb(40, 24, 96), 45.0)
    $g.FillEllipse($bg, 2, 2, $s - 4, $s - 4)
    $pts = New-Object 'System.Drawing.PointF[]' 10
    for ($i = 0; $i -lt 10; $i++) {
        $r = if ($i % 2) { 11 } else { 25 }
        $a = -[math]::PI / 2 + $i * [math]::PI / 5
        $pts[$i] = New-Object System.Drawing.PointF(($s / 2 + $r * [math]::Cos($a)), ($s / 2 + $r * [math]::Sin($a)))
    }
    $g.FillPolygon((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 206, 84))), $pts)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function New-Dialog([string]$title, [int]$w, [int]$h) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Font = $script:UiFont
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterScreen'
    $f.ClientSize = New-Object System.Drawing.Size((Px $w), (Px $h))
    $f.BackColor = [System.Drawing.SystemColors]::Window
    if ($script:AppIcon) { $f.Icon = $script:AppIcon }
    $f.TopMost = $true
    $f.Add_Shown({ if ($this.WindowState -eq 'Minimized') { $this.WindowState = 'Normal' }; $this.Activate() })
    return $f
}

# Labels size themselves to their text (wrapping at $w), so they can never overlap what comes next.
function Add-Label($parent, [string]$text, [int]$x, [int]$y, [int]$w = 300) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $l.MaximumSize = New-Object System.Drawing.Size((Px $w), 0)
    $l.AutoSize = $true
    $l.BackColor = [System.Drawing.Color]::Transparent
    $parent.Controls.Add($l); return $l
}
function Add-Note($parent, [string]$text, [int]$x, [int]$y, [int]$w = 300) {
    $l = Add-Label $parent $text $x $y $w
    $l.ForeColor = $script:Muted
    return $l
}
# Logical y just below a control, for stacking rows
function Below($ctl, [int]$gap = 8) { [int]($ctl.Bottom / $script:Scale) + $gap }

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
    $b.UseVisualStyleBackColor = $true
    $parent.Controls.Add($b); return $b
}
# The one main action on a screen: filled purple button.
function Set-PrimaryButton($b) {
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.BackColor = $script:Accent
    $b.ForeColor = [System.Drawing.Color]::White
    $b.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($script:Accent, 0.25)
    $b.FlatAppearance.MouseDownBackColor = [System.Windows.Forms.ControlPaint]::Dark($script:Accent, 0.1)
    $b.Font = $script:UiBold
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
}
function Add-Check($parent, [string]$text, [int]$x, [int]$y, [bool]$checked) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text; $c.Checked = $checked
    $c.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $c.AutoSize = $true
    $c.BackColor = [System.Drawing.Color]::Transparent
    $parent.Controls.Add($c); return $c
}
function Add-Group($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h) {
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $text
    $g.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $g.Size = New-Object System.Drawing.Size((Px $w), (Px $h))
    $parent.Controls.Add($g); return $g
}
function Add-Combo($parent, [int]$x, [int]$y, [int]$w, [object[]]$items) {
    $c = New-Object System.Windows.Forms.ComboBox
    $c.DropDownStyle = 'DropDownList'
    $c.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $c.Width = Px $w
    if ($items) { $c.Items.AddRange($items) }
    $parent.Controls.Add($c); return $c
}
function Set-Tip($ctl, [string]$text) { $script:Tips.SetToolTip($ctl, $text) }

function Show-Info([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Information') }
function Show-Error([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Error') }
function Confirm-YesNo([string]$text, [bool]$defaultNo = $false) {
    $def = if ($defaultNo) { 'Button2' } else { 'Button1' }
    ([System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'YesNo', 'Question', $def)) -eq 'Yes'
}

# Master password dialog.
#   create : new password + confirm (+ "unlock automatically")
#   unlock : password (+ "unlock automatically", "Forgot it?")
#   change : current + new + confirm
# Returns @{ Password; Current; Remember; Forgot } or $null when cancelled.
function Show-MasterDialog([string]$mode, [string]$message, [bool]$rememberDefault = $false) {
    $title = switch ($mode) { 'create' { 'Create master password' } 'change' { 'Change master password' } default { 'Unlock Wiz Launcher' } }
    $f = New-Dialog $title 400 100
    $msg = Add-Label $f $message 16 14 368
    $y = Below $msg 12
    $pCur = $null; $p2 = $null
    if ($mode -eq 'change') {
        Add-Label $f 'Current password:' 16 ($y + 3) 130 | Out-Null
        $pCur = Add-TextBox $f 150 $y 234 $true
        $y += 34
    }
    $first = if ($mode -eq 'unlock') { 'Master password:' } else { 'New password:' }
    Add-Label $f $first 16 ($y + 3) 130 | Out-Null
    $p1 = Add-TextBox $f 150 $y 234 $true
    $y += 34
    if ($mode -ne 'unlock') {
        Add-Label $f 'Confirm:' 16 ($y + 3) 130 | Out-Null
        $p2 = Add-TextBox $f 150 $y 234 $true
        $y += 34
    }
    $rem = Add-Check $f 'Unlock automatically on this PC (no prompt)' 16 $y $rememberDefault
    Set-Tip $rem 'Windows keeps the master password for your Windows account, so anyone using this Windows login can open Wiz Launcher.'
    $y += 38
    $ok = Add-Button $f 'OK' 196 $y 90
    $cancel = Add-Button $f 'Cancel' 294 $y 90
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    if ($mode -eq 'unlock') {
        $forgot = Add-Button $f 'Forgot it?' 16 $y 100
        $forgot.DialogResult = 'Retry'
    }
    $f.ClientSize = New-Object System.Drawing.Size((Px 400), (Px ($y + 44)))
    $f.Add_Shown({ $this.Activate(); if ($pCur) { $pCur.Focus() } else { $p1.Focus() } }.GetNewClosure())
    while ($true) {
        $r = $f.ShowDialog()
        if ($r -eq 'Retry') { return @{ Forgot = $true } }
        if ($r -ne 'OK') { return $null }
        if ($mode -eq 'change' -and -not $pCur.Text) { Show-Error 'Enter your current master password.'; continue }
        if (-not $p1.Text) { Show-Error 'Enter a password.'; continue }
        if ($mode -ne 'unlock') {
            if ($p1.Text.Length -lt 8) { Show-Error 'Use at least 8 characters for the master password.'; continue }
            if ($p1.Text -cne $p2.Text) { Show-Error 'The passwords do not match (capital letters count).'; $p2.Clear(); continue }
        }
        $cur = if ($pCur) { $pCur.Text } else { $null }
        return @{ Password = $p1.Text; Current = $cur; Remember = $rem.Checked; Forgot = $false }
    }
}

# Add / edit an account. Returns an account object or $null.
function Show-AccountDialog($acct) {
    $f = New-Dialog ($(if ($acct) { 'Edit account' } else { 'Add account' })) 420 100
    Add-Label $f 'Nickname:' 16 17 150 | Out-Null
    $tl = Add-TextBox $f 170 14 234
    $tl.MaxLength = 40
    $n1 = Add-Note $f 'Shown in the game window''s title. Use a nickname, not your username: nicknames aren''t encrypted.' 170 42 234
    $y = Below $n1 10
    Add-Label $f 'Wizard101 username:' 16 ($y + 3) 150 | Out-Null
    $tu = Add-TextBox $f 170 $y 234
    $y += 34
    Add-Label $f 'Password:' 16 ($y + 3) 150 | Out-Null
    $tp = Add-TextBox $f 170 $y 234 $true
    $y += 28
    $show = Add-Check $f 'Show password' 170 $y $false
    $show.Add_CheckedChanged({ $tp.UseSystemPasswordChar = -not $show.Checked }.GetNewClosure())
    $y += 26
    $hint = if ($acct) { 'Leave the password empty to keep the saved one. You can paste with Ctrl+V.' } else { 'Tip: you can paste with Ctrl+V (for example from your password manager).' }
    $n2 = Add-Note $f $hint 16 $y 388
    $y = Below $n2 14
    $ok = Add-Button $f 'Save' 222 $y 88
    $cancel = Add-Button $f 'Cancel' 316 $y 88
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    $f.ClientSize = New-Object System.Drawing.Size((Px 420), (Px ($y + 44)))
    if ($acct) { $tl.Text = $acct.Label; $tu.Text = $acct.Username }
    else { $tl.Text = 'Account {0}' -f ($script:Accounts.Count + 1) }
    while ($true) {
        if ($f.ShowDialog() -ne 'OK') { return $null }
        $label = $tl.Text.Trim(); $user = $tu.Text.Trim()
        $pass = if (-not $tp.Text -and $acct) { $acct.Password } else { $tp.Text }
        if (-not $label) { Show-Error 'Give the account a nickname.'; continue }
        if (-not $user -or -not $pass) { Show-Error 'Username and password are both needed.'; continue }
        $dupe = $script:Accounts | Where-Object { $_.Label -eq $label -and $_ -ne $acct }
        if ($dupe) { Show-Error "There is already an account called '$label'."; continue }
        return [pscustomobject]@{ Label = $label; Username = $user; Password = $pass }
    }
}

# ============================================================ unlock / first run
function New-Vault([string]$message) {
    $r = Show-MasterDialog 'create' $message
    if (-not $r) { return $false }
    $script:Master = $r.Password
    $script:Accounts.Clear()
    $imp = Import-OldLogins
    Save-Vault
    Set-RememberKey $r.Remember
    if ($imp.Count -gt 0) {
        [void]$script:StartupNotes.Add("Imported $($imp.Count) login(s) saved by the old wiz-multi script.")
        if (Confirm-YesNo "Imported $($imp.Count) login(s) from the old wiz-multi script.`n`nDelete the old files now? They are a second copy of those passwords, and your logins are now in the encrypted vault." $true) {
            foreach ($file in $imp.Files) { try { Remove-Item -LiteralPath $file -Force } catch { } }
        }
    }
    return $true
}

# Renames vault.dat out of the way (never deletes it) so the user can start over.
function Move-VaultAside([string]$why, [bool]$keepRemember = $false) {
    $dest = '{0}.{1}-{2:yyyyMMdd-HHmmss}' -f $VaultPath, $why, (Get-Date)
    [IO.File]::Move($VaultPath, $dest)
    [WizVault]::Forget()
    if (-not $keepRemember) { $script:S.RememberKey = ''; Save-Settings }
    return (Split-Path -Leaf $dest)
}

function Initialize-Vault {
    if ($Preview) {
        foreach ($n in 'Main', 'Alt 1', 'Alt 2', 'Alt 3') { [void]$script:Accounts.Add([pscustomobject]@{ Label = $n; Username = 'demo'; Password = 'demo' }) }
        $script:S.Checked = @('Main', 'Alt 1', 'Alt 2', 'Alt 3')
        return $true
    }
    if (-not [IO.File]::Exists($VaultPath)) {
        return (New-Vault 'Choose a master password. It protects your saved Wizard101 logins. If you forget it they can''t be recovered and you''ll need to add your accounts again.')
    }

    # A damaged vault (half-written, emptied by another program): offer the backup copy, or start over.
    if (-not [WizVault]::IsWellFormed([IO.File]::ReadAllText($VaultPath))) {
        $bak = "$VaultPath.bak"
        if ([IO.File]::Exists($bak) -and [WizVault]::IsWellFormed([IO.File]::ReadAllText($bak))) {
            $when = (Get-Item -LiteralPath $bak).LastWriteTime
            if (Confirm-YesNo ("Your saved accounts file (vault.dat) is damaged.`n`nUse the backup copy from {0:g}? Changes made after that will be missing." -f $when)) {
                Move-VaultAside 'damaged' $true | Out-Null
                [IO.File]::Copy($bak, $VaultPath)
            } else { return $false }
        } else {
            if (-not (Confirm-YesNo "Your saved accounts file (vault.dat) is damaged and there is no backup.`n`nStart over with a new master password? The damaged file is kept in the data folder." $true)) { return $false }
            $kept = Move-VaultAside 'damaged'
            return (New-Vault "Choose a new master password. (The damaged file was kept as $kept.)")
        }
    }

    if ($script:S.RememberKey) {
        $pw = Unprotect-Text $script:S.RememberKey
        if ($pw -and (Open-Vault $pw) -eq 'ok') {
            Set-RememberKey $true      # re-save in the current format
            return $true
        }
    }
    $msg = 'Enter your master password.'
    while ($true) {
        $r = Show-MasterDialog 'unlock' $msg
        if (-not $r) { return $false }
        if ($r.Forgot) {
            if (Confirm-YesNo "Your saved logins can't be opened without the master password - nobody can recover it.`n`nStart over with a new master password? You'll add your accounts again. The old file is kept in the data folder." $true) {
                $kept = Move-VaultAside 'forgotten'
                return (New-Vault "Choose a new master password. (Your old accounts file was kept as $kept.)")
            }
            continue
        }
        $res = Open-Vault $r.Password
        if ($res -eq 'ok') { Set-RememberKey $r.Remember; return $true }
        $msg = 'That password is not right. Try again (capital letters count).'
    }
}

# ============================================================ game video settings (auto-resolution)
function Get-GameResolutions {
    $list = @()
    $cap = Get-BinFile 'Capabilities.log'
    if ($cap -and [IO.File]::Exists($cap)) {
        $inList = $false
        foreach ($line in [IO.File]::ReadAllLines($cap)) {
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

# Largest game resolution that fits a grid cell. Fits = $false when even the smallest is too big.
function Get-BestResolution([int]$cw, [int]$ch) {
    if (-not $script:S.Borderless) { $cw -= (Px 16); $ch -= (Px 39) }
    $all = @(Get-GameResolutions)
    $fit = $all | Where-Object { $_.W -le $cw -and $_.H -le $ch } |
        Sort-Object -Property @{ Expression = { $_.W * $_.H } } -Descending | Select-Object -First 1
    if ($fit) { return [pscustomobject]@{ W = $fit.W; H = $fit.H; Fits = $true } }
    $small = $all | Sort-Object -Property @{ Expression = { $_.W * $_.H } } | Select-Object -First 1
    return [pscustomobject]@{ W = $small.W; H = $small.H; Fits = $false }
}

function Backup-GameSettings {
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    foreach ($n in $GameSettingFiles) {
        $src = Get-BinFile $n
        $dst = Join-Path $BackupDir $n
        if ($src -and [IO.File]::Exists($src) -and -not [IO.File]::Exists($dst)) { [IO.File]::Copy($src, $dst) }
    }
}

# Writes resolution, windowed mode and window position into config.xml / preferences.xml.
# Keeps each file's encoding and swaps the new file in whole. Returns the names of settings
# that weren't found (so the log can say so instead of claiming success).
function Set-GameVideo([int]$w, [int]$h, [int]$x, [int]$y) {
    Backup-GameSettings
    $missing = @()
    foreach ($n in $GameSettingFiles) {
        $path = Get-BinFile $n
        if (-not $path -or -not [IO.File]::Exists($path)) { continue }
        $bytes = [IO.File]::ReadAllBytes($path)
        $enc = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { New-Object System.Text.UTF8Encoding($true) }
               elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { New-Object System.Text.UnicodeEncoding($false, $true) }
               else { New-Object System.Text.UTF8Encoding($false) }
        $t = [IO.File]::ReadAllText($path)
        $edits = @(
            @('Resolution',   '(<Resolution TYPE="STR">)[^<]*(</Resolution>)', "${w}x${h}"),
            @('IsFullscreen', '(<IsFullscreen TYPE="INT">)-?\d+(</IsFullscreen>)', '0')
        )
        if ($n -eq 'config.xml') {
            $edits += ,@('WindowedX', '(<WindowedX TYPE="INT">)-?\d+(</WindowedX>)', [string]$x)
            $edits += ,@('WindowedY', '(<WindowedY TYPE="INT">)-?\d+(</WindowedY>)', [string]$y)
        }
        foreach ($e in $edits) {
            if (-not [regex]::IsMatch($t, $e[1])) { if ($n -eq 'config.xml') { $missing += $e[0] }; continue }
            $t = [regex]::Replace($t, $e[1], ('${1}' + $e[2] + '${2}'))
        }
        $tmp = "$path.wiztmp"
        [IO.File]::WriteAllText($tmp, $t, $enc)
        try { [IO.File]::Replace($tmp, $path, $null) } catch { [IO.File]::Copy($tmp, $path, $true); [IO.File]::Delete($tmp) }
    }
    return $missing
}

function Restore-GameSettings {
    $done = 0
    foreach ($n in $GameSettingFiles) {
        $src = Join-Path $BackupDir $n
        $dst = Get-BinFile $n
        if ($dst -and [IO.File]::Exists($src)) { [IO.File]::Copy($src, $dst, $true); $done++ }
    }
    return $done
}

# ============================================================ grid / windows
function Get-TargetScreen {
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { if ($s.DeviceName -eq $script:S.Monitor) { return $s } }
    return [System.Windows.Forms.Screen]::PrimaryScreen
}

function Get-GridSize([int]$count) {
    if ($script:S.Layout -match '^([1-9])x([1-9])$') { return @([int]$Matches[1], [int]$Matches[2]) }
    $n = [math]::Max(1, $count)
    $cols = [int][math]::Ceiling([math]::Sqrt($n))
    $rows = [int][math]::Ceiling($n / $cols)
    return @($cols, $rows)
}

# How many tiles the grid needs: every saved account keeps its own tile (the order on the
# Accounts tab), and windows that aren't accounts (Quick Launch) need room too.
function Get-GridCount([int]$extra = 0) {
    $open = @([WizWin]::GetHandles()).Count
    return [math]::Max($script:Accounts.Count, $open + $extra)
}

# The grid tiles. X/Y/W/H is the whole tile (used to choose the game resolution); PX/PY/PW/PH is
# where the window goes. The game only runs at fixed resolutions, so a window is usually a bit
# smaller than its tile. With "keep windows together" the windows sit edge to edge and all the
# spare space goes to the screen edges; otherwise each window is centered in its own tile.
function Get-Cells([int]$count = -1) {
    if ($count -lt 0) { $count = Get-GridCount }
    $scr = Get-TargetScreen
    $area = if ($script:S.CoverTaskbar) { $scr.Bounds } else { $scr.WorkingArea }
    $cr = Get-GridSize $count
    $cols = $cr[0]; $rows = $cr[1]
    $w = [int][math]::Floor($area.Width / $cols)
    $h = [int][math]::Floor($area.Height / $rows)
    $slotW = $w; $slotH = $h; $ox = $area.X; $oy = $area.Y
    if ($script:S.PackWindows) {
        $res = Get-BestResolution $w $h
        if ($res.Fits) {
            $slotW = $res.W; $slotH = $res.H
            if (-not $script:S.Borderless) { $slotW += (Px 16); $slotH += (Px 39) }
            $slotW = [math]::Min($slotW, $w); $slotH = [math]::Min($slotH, $h)
            $ox = $area.X + [int](($area.Width - $cols * $slotW) / 2)
            $oy = $area.Y + [int](($area.Height - $rows * $slotH) / 2)
        }
    }
    $cells = @()
    for ($r = 0; $r -lt $rows; $r++) {
        for ($c = 0; $c -lt $cols; $c++) {
            $cells += [pscustomobject]@{
                X = $area.X + $c * $w; Y = $area.Y + $r * $h; W = $w; H = $h
                PX = $ox + $c * $slotW; PY = $oy + $r * $slotH; PW = $slotW; PH = $slotH
            }
        }
    }
    return $cells
}

function Get-LabelFromTitle([string]$title) {
    if ($title -and $title.StartsWith($TitlePrefix)) { return $title.Substring($TitlePrefix.Length) }
    return $null
}
function Set-WindowLabel([IntPtr]$h, [string]$label) { [WizWin]::SetTitle($h, $TitlePrefix + $label) | Out-Null }
function Get-AccountIndex([string]$label) {
    for ($i = 0; $i -lt $script:Accounts.Count; $i++) { if ($script:Accounts[$i].Label -eq $label) { return $i } }
    return -1
}
function Get-OpenLabels { @([WizWin]::GetHandles() | ForEach-Object { Get-LabelFromTitle ([WizWin]::GetTitle($_)) } | Where-Object { $_ }) }

function Get-FreeSlot($taken, [int]$cellCount) {
    for ($s = 0; $s -lt $cellCount; $s++) { if (-not $taken.ContainsKey($s)) { return $s } }
    return -1
}

# Every open game window paired with a grid cell: accounts keep their own cell, other windows
# take free cells, and if there are more windows than cells the extras share cells (none are skipped).
function Get-WindowSlots([int]$count = -1) {
    $handles = @([WizWin]::GetHandles())
    $cells = @(Get-Cells $count)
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
    $pairs = New-Object System.Collections.ArrayList
    foreach ($k in $taken.Keys) { [void]$pairs.Add(@{ Handle = $taken[$k]; Cell = $cells[$k] }) }
    $k = 0
    foreach ($h in $rest) {
        $slot = Get-FreeSlot $taken $cells.Count
        if ($slot -lt 0) { $slot = $k % $cells.Count; $k++ } else { $taken[$slot] = $h }
        [void]$pairs.Add(@{ Handle = $h; Cell = $cells[$slot] })
    }
    return @{ Cells = $cells; Pairs = $pairs; Taken = $taken }
}

function Invoke-Arrange([int]$count = -1) {
    $m = Get-WindowSlots $count
    foreach ($p in $m.Pairs) {
        $c = $p.Cell
        [WizWin]::Place($p.Handle, $c.PX, $c.PY, $c.PW, $c.PH, [bool]$script:S.Borderless)
    }
    if ($m.Pairs.Count -gt $m.Cells.Count) { Write-Log "There are $($m.Pairs.Count) game windows but only $($m.Cells.Count) tiles, so some share a tile. Pick a bigger grid on the Windows tab." }
    return $m.Pairs.Count
}

function Save-WindowLayout {
    $saved = @{}
    $n = 0; $skipped = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-LabelFromTitle ([WizWin]::GetTitle($h))
        if (-not $label -or [WizWin]::IsIconic($h)) { $skipped++; continue }
        $r = [WizWin]::GetRect($h)
        $saved[$label] = @($r[0], $r[1], $r[2], $r[3], [int][WizWin]::IsBorderless($h)) -join ','
        $n++
    }
    $script:S.SavedLayout = $saved
    Save-Settings
    return @{ Saved = $n; Skipped = $skipped }
}

function Restore-WindowLayout {
    $n = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-LabelFromTitle ([WizWin]::GetTitle($h))
        if (-not $label -or -not $script:S.SavedLayout.ContainsKey($label)) { continue }
        $p = $script:S.SavedLayout[$label] -split ','
        if ($p.Count -lt 5) { continue }
        $rc = New-Object System.Drawing.Rectangle([int]$p[0], [int]$p[1], [int]$p[2], [int]$p[3])
        # Skip positions that are no longer on any monitor (unplugged screen): borderless windows would be lost.
        if (-not ([System.Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.IntersectsWith($rc) })) { continue }
        [WizWin]::Place($h, $rc.X, $rc.Y, $rc.Width, $rc.Height, ($p[4] -eq '1'))
        $n++
    }
    return $n
}

# ============================================================ game updates
# Wiz Launcher starts WizardGraphicalClient.exe directly, which skips KingsIsle's patcher.
# Before launching it asks the patch server for the current build and compares it with
# Bin\revision.dat. If the game is behind, it opens KingsIsle's own launcher to patch,
# waits until revision.dat has the new build, closes that launcher and carries on.
$script:UpdateCache = $null

function Get-RevisionNumber([string]$text) {
    if ($text -match 'r(\d+)') { return [int64]$Matches[1] }
    return $null
}

function Get-InstalledGameRevision {
    $f = Get-BinFile 'revision.dat'
    if (-not $f) { return $null }
    try { return ([IO.File]::ReadAllText($f)).Trim() } catch { return $null }   # missing, or being rewritten by the patcher
}

# $true = up to date (or newer), $false = behind, $null = can't tell
function Test-RevisionCurrent([string]$installed, [string]$latest) {
    $i = Get-RevisionNumber $installed; $l = Get-RevisionNumber $latest
    if ($null -eq $i -or $null -eq $l) { return $null }
    return ($i -ge $l)
}

function Get-FriendlyNetError($ex) {
    while ($ex.InnerException) { $ex = $ex.InnerException }
    $m = $ex.Message
    if ($m -match 'reach|refused|timed out|did not answer|No such host|host is known|actively|network|transport') { return "couldn't reach the Wizard101 update server - are you online?" }
    return $m
}

# Returns @{ Installed; Latest; UpToDate; Error; Unknown }
function Get-GameUpdateStatus([bool]$useCache = $true) {
    if (-not $script:S.BinPath) {
        return @{ Installed = $null; Latest = $null; UpToDate = $true; Unknown = $true; Error = 'Wizard101 was not found - set the game folder on the Settings tab' }
    }
    $inst = Get-InstalledGameRevision
    $latest = $null
    if ($useCache -and $script:UpdateCache -and ((Get-Date) - $script:UpdateCache.Time).TotalSeconds -lt $UpdateCacheSec) {
        $latest = $script:UpdateCache.Latest
    } else {
        $port = if (Test-SteamInstall) { $PatchPortSteam } else { $PatchPortWeb }
        try {
            $task = [WizPatch]::GetLatestFileListAsync($PatchServer, $port, $PatchCheckMs)
            while (-not $task.IsCompleted) { Wait-UI 50 }
            if ($task.IsFaulted) { throw $task.Exception }
            $r = $task.Result
            $latest = if ($r[0] -match '/V_(r\d+[^/]*)/') { $Matches[1] } elseif ($r[1] -match '/V_(r\d+[^/]*)/') { $Matches[1] } else { $null }
            if (-not $latest) { throw 'The update server gave an answer Wiz Launcher does not understand.' }
        } catch [System.OperationCanceledException] { throw }
        catch {
            return @{ Installed = $inst; Latest = $null; UpToDate = $true; Unknown = $true; Error = (Get-FriendlyNetError $_.Exception) }
        }
        $script:UpdateCache = @{ Latest = $latest; Time = Get-Date }
    }
    $cur = Test-RevisionCurrent $inst $latest
    if ($null -eq $cur) { return @{ Installed = $inst; Latest = $latest; UpToDate = $true; Unknown = $true; Error = $null } }
    return @{ Installed = $inst; Latest = $latest; UpToDate = [bool]$cur; Unknown = $false; Error = $null }
}

# KingsIsle's launcher processes for THIS install only (processes whose path can't be read are included).
function Get-OfficialLauncherProcesses {
    $root = Get-GameRoot
    if ($root) { $root = $root.TrimEnd('\') + '\' }
    @(Get-Process -Name 'WizardLauncher', 'Wizard101' -ErrorAction SilentlyContinue |
        Where-Object { -not $root -or -not $_.Path -or $_.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) })
}

function Get-OfficialDialog {
    $pids = [int[]]@(Get-OfficialLauncherProcesses | Where-Object { $_.ProcessName -eq 'WizardLauncher' } | ForEach-Object { $_.Id })
    if ($pids.Count -eq 0) { return [IntPtr]::Zero }
    return [WizWin]::FindOfficialDialog($pids)
}

# Fills the official launcher's login with $acct and presses Login. Returns $true if it pressed Login.
function Invoke-OfficialLogin($acct) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $dlg = [IntPtr]::Zero
    while ($sw.Elapsed.TotalSeconds -lt $OfficialLoginSec) {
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
        if (-not [WizWin]::FillOfficialLogin($dlg, $acct.Username, $acct.Password)) {
            Write-Log 'The official launcher''s login box looks different than expected, so Wiz Launcher did not fill it in. Log in there yourself.'
            return $false
        }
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
    foreach ($p in Get-OfficialLauncherProcesses) { try { [void]$p.CloseMainWindow() } catch { } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-OfficialLauncherProcesses).Count -gt 0 -and $sw.Elapsed.TotalSeconds -lt 8) {
        [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 250
    }
    foreach ($p in Get-OfficialLauncherProcesses) {
        try { $p.Kill() } catch { Write-Log "Could not close the official launcher: $($_.Exception.Message)" }
    }
}

# Opens KingsIsle's launcher, logs in with $acct (if given) and waits until the game files
# are at $latest. Returns $true when launching should go ahead.
function Invoke-GamePatch([string]$latest, $acct) {
    if ($Preview) { Write-Log 'Preview mode: updating is turned off.'; return $false }
    if (Test-SteamInstall) {
        Write-Log "Steam hasn't installed the Wizard101 update ($latest) yet."
        return (Confirm-YesNo "Wizard101 has an update that Steam hasn't installed yet.`n`nLet Steam update the game first (choose No), or launch anyway (Yes)?" $true)
    }
    $exe = Join-Path (Get-GameRoot) 'Wizard101.exe'
    if (-not [IO.File]::Exists($exe)) { Write-Log "Could not find Wizard101.exe to install the update."; return $false }

    # The update can't install while the game is running.
    while (@([WizWin]::GetHandles()).Count -gt 0) {
        Write-Log 'An update is ready, but Wizard101 windows are open.'
        $r = [System.Windows.Forms.MessageBox]::Show("Wizard101 needs an update, and it can't install while the game is running.`n`nClose all Wizard101 windows, then click Retry to update and carry on launching.", 'Wiz Launcher', 'RetryCancel', 'Information')
        if ($r -ne 'Retry') { return $false }
    }

    $target = Get-RevisionNumber $latest
    if ((Get-OfficialLauncherProcesses).Count -eq 0) {
        Write-Log 'Opening the official Wizard101 launcher to install the update...'
        try { Start-Process -FilePath $exe -WorkingDirectory (Get-GameRoot) | Out-Null }
        catch { Write-Log "Could not open the official launcher: $($_.Exception.Message)"; return $false }
    } else {
        Write-Log 'The official Wizard101 launcher is already open; waiting for it to finish the update...'
    }
    $loggedIn = $false
    if ($acct -and $script:S.OfficialAutoLogin) { $loggedIn = Invoke-OfficialLogin $acct }
    if (-not $loggedIn) { Write-Log 'Log in there with any account. Wiz Launcher carries on by itself when the update is done.' }

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lastNote = 0; $goneSince = $null; $revAt = $null; $nagged = $false
    while ($sw.Elapsed.TotalMinutes -lt $PatchWaitMin) {
        Wait-UI 2000
        $dlg = Get-OfficialDialog
        # Done when revision.dat has the new build and the official launcher offers "Play"
        # (or a minute after revision.dat changed, in case the button reads differently).
        $rev = Get-RevisionNumber (Get-InstalledGameRevision)
        if ($null -ne $rev -and $rev -ge $target) {
            if ($null -eq $revAt) { $revAt = $sw.Elapsed.TotalSeconds }
            $play = ($dlg -ne [IntPtr]::Zero) -and ([WizWin]::OfficialButtonText($dlg) -match 'play') -and [WizWin]::OfficialButtonEnabled($dlg)
            if ($play -or ($sw.Elapsed.TotalSeconds - $revAt) -ge $PatchDoneGraceSec -or (Get-OfficialLauncherProcesses).Count -eq 0) {
                # Which account the official launcher is logged in as (the username box isn't secret)
                $who = $null
                if ($dlg -ne [IntPtr]::Zero) {
                    $u = [WizWin]::OfficialUsername($dlg)
                    if ($u) { $who = $script:Accounts | Where-Object { $_.Username -eq $u } | Select-Object -First 1 }
                }
                if (-not $who -and $loggedIn) { $who = $acct }
                Write-Log "Update installed ($latest). Closing the official launcher..."
                Close-OfficialLauncher
                $script:UpdateCache = $null
                # After patching the official launcher starts the game logged in. If that happens,
                # label the window so launching treats that account as already open.
                $sw2 = [Diagnostics.Stopwatch]::StartNew()
                while ($sw2.Elapsed.TotalSeconds -lt 15) {
                    $h = @([WizWin]::GetHandles() | Where-Object { -not (Get-LabelFromTitle ([WizWin]::GetTitle($_))) }) | Select-Object -First 1
                    if ($h) {
                        if ($who) { Set-WindowLabel $h $who.Label; Write-Log "The official launcher opened the game for $($who.Label); keeping that window." }
                        else { Write-Log 'The official launcher opened a game window; it was left as it is.' }
                        break
                    }
                    Wait-UI 500
                }
                return $true
            }
            continue
        }
        # Back at the login box (wrong password, or it restarted after updating itself)?
        if (-not $nagged -and $dlg -ne [IntPtr]::Zero -and [WizWin]::OfficialLoginReady($dlg) -and [WizWin]::OfficialButtonEnabled($dlg) -and $sw.Elapsed.TotalSeconds -gt 20) {
            Write-Log 'The official launcher is showing its login box. Log in there, or close it to cancel.'
            $nagged = $true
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
            if ($lastNote -gt 0) { Write-Log 'Still installing the update... (press Stop or close the official launcher to cancel)' }
        }
    }
    Write-Log "Gave up waiting for the update after $PatchWaitMin minutes."
    return $false
}

# Called before launching. Returns $true to go ahead.
# $acct = the account to log in to the official launcher with if an update is needed
function Confirm-GameUpToDate($acct) {
    if (-not $script:S.CheckGameUpdates -or -not $script:S.BinPath) { return $true }
    Write-Log 'Checking for Wizard101 updates...'
    $st = Get-GameUpdateStatus
    Update-HeaderStatus $st
    if ($st.Error) { Write-Log "Could not check for game updates: $($st.Error.TrimEnd('?','.')). Launching anyway."; return $true }
    if ($st.Unknown) { Write-Log "Couldn't tell which Wizard101 version is installed. Launching anyway."; return $true }
    if ($st.UpToDate) { return $true }
    $from = if ($st.Installed) { $st.Installed } else { 'unknown' }
    Write-Log "A Wizard101 update is available (installed $from, latest $($st.Latest))."
    return (Invoke-GamePatch $st.Latest $acct)
}

# ============================================================ busy state, log
$script:Busy = $false
$script:CancelRequested = $false
$script:CloseAfterBusy = $false

# Waits while keeping the window responsive. Throws OperationCanceledException after Stop.
function Wait-UI([int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        [System.Windows.Forms.Application]::DoEvents()
        if ($script:CancelRequested) { throw (New-Object System.OperationCanceledException 'Stopped.') }
        Start-Sleep -Milliseconds 25
    } while ($sw.ElapsedMilliseconds -lt $ms)
}

# Log line in the window, the status bar and launcher.log. Only nicknames are ever logged,
# never usernames or passwords.
function Write-Log([string]$text) {
    $stamp = Get-Date -Format 'HH:mm:ss'
    if (-not $Preview) { try { [IO.File]::AppendAllText($LogPath, "[$stamp] $text`r`n") } catch { } }
    $rb = $script:LogBox
    if (-not $rb -or $rb.IsDisposed) { return }
    $col = if ($text -match '^(Error|Could not|Couldn''t)|did not|didn''t|greyed out|stopped|Stopped|failed|not found|damaged') { $script:Bad }
           elseif ($text -match '^(Done|All |Finished)|up to date|login sent|installed|Logged in') { $script:Good }
           else { [System.Drawing.SystemColors]::WindowText }
    $rb.SelectionStart = $rb.TextLength; $rb.SelectionLength = 0
    $rb.SelectionColor = $script:Muted
    $rb.AppendText("$stamp  ")
    $rb.SelectionColor = $col
    $rb.AppendText($text + "`n")
    $rb.ScrollToCaret()
    if ($script:StatusLabel) { $script:StatusLabel.Text = $text }
}

# Locks everything that could change accounts, layout or settings while a launch or update runs.
# The big Launch button turns into Stop.
function Set-UiBusy([bool]$busy, [bool]$canStop = $true) {
    $script:Busy = $busy
    if (-not $script:MainForm) { return }
    foreach ($t in @($script:TabAccounts, $script:TabWindows, $script:TabSettings)) { $t.Enabled = -not $busy }
    foreach ($c in $script:LaunchControls) { $c.Enabled = -not $busy }
    $go = $script:BtnGo
    if ($busy) {
        $go.Text = if ($canStop) { 'Stop' } else { 'Checking...' }
        $go.BackColor = $script:Bad
        $go.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($script:Bad, 0.2)
        $go.Enabled = $canStop
    } else {
        $go.Text = 'Launch + log in'
        $go.BackColor = $script:Accent
        $go.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($script:Accent, 0.25)
        $go.Enabled = $true
        $script:MainForm.Text = "Wiz Launcher $AppVersion"
    }
    $script:StatusBar.Visible = $busy
    $script:MainForm.Cursor = if ($busy) { [System.Windows.Forms.Cursors]::AppStarting } else { [System.Windows.Forms.Cursors]::Default }
}

function Set-Progress([string]$text) {
    if ($script:MainForm) { $script:MainForm.Text = "Wiz Launcher - $text" }
}

# Runs a long job with the UI locked; Stop / closing the window cancels it cleanly.
function Invoke-Busy([scriptblock]$job, [bool]$canStop = $true) {
    if ($script:Busy) { return }
    $script:CancelRequested = $false
    Set-UiBusy $true $canStop
    try { & $job }
    catch [System.OperationCanceledException] { Write-Log 'Stopped. Windows that were already started stay open.' }
    catch { Write-Log "Error: $($_.Exception.Message)" }
    finally {
        $script:CancelRequested = $false
        Set-UiBusy $false
        Update-AccountStatus
        if ($script:CloseAfterBusy) { $script:MainForm.BeginInvoke([Action]{ $script:MainForm.Close() }) | Out-Null }
    }
}

# ============================================================ launching
# Starts one game client. $acct = account to log in, or $null for Quick Launch. $cell = its grid tile.
function Start-WizInstance($acct, $cell) {
    $exe = Get-GameExe
    if (-not $exe -or -not [IO.File]::Exists($exe)) { throw 'Wizard101 was not found. Set the game folder on the Settings tab.' }
    $name = if ($acct) { $acct.Label } else { 'Quick Launch' }

    if ($script:S.AutoResolution) {
        $res = Get-BestResolution $cell.W $cell.H
        $wx = $cell.PX + [math]::Max(0, [int](($cell.PW - $res.W) / 2))
        $wy = $cell.PY + [math]::Max(0, [int](($cell.PH - $res.H) / 2))
        try {
            $missing = @(Set-GameVideo $res.W $res.H $wx $wy)
            if ($missing.Count -gt 0) { Write-Log "$name - game resolution set to $($res.W)x$($res.H) (config.xml has no $($missing -join '/') setting yet)" }
            else { Write-Log "$name - game resolution set to $($res.W)x$($res.H)" }
            if (-not $res.Fits) { Write-Log "$name - even the smallest game resolution is bigger than its tile, so windows will overlap. Pick a smaller grid." }
        } catch { Write-Log "$name - could not set the resolution: $($_.Exception.Message)" }
    }

    $before = @([WizWin]::GetHandles())
    $proc = Start-Process -FilePath $exe -ArgumentList @('-L', $LoginServer, "$LoginPort") -WorkingDirectory $script:S.BinPath -PassThru

    # Find THIS client's window: same process id. If the process handed off to another one and
    # exited, fall back to "a new game window that wasn't there before".
    $hwnd = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $hwnd -and $sw.Elapsed.TotalSeconds -lt $WindowWaitSec) {
        Wait-UI 400
        $new = @([WizWin]::GetHandles() | Where-Object { $before -notcontains $_ })
        $hwnd = $new | Where-Object { [WizWin]::GetPid($_) -eq $proc.Id } | Select-Object -First 1
        if (-not $hwnd -and $proc.HasExited) { $hwnd = $new | Select-Object -First 1 }
    }
    if (-not $hwnd) { throw "$name - the game didn't open within $WindowWaitSec seconds. Try launching that account again." }

    if ($acct) {
        Write-Log "$name - waiting $($script:S.LoginWaitSeconds) s for the login screen (don't click that game window yet)..."
        [WizWin]::EnableWindow($hwnd, $false) | Out-Null
        try {
            Wait-UI ([int]$script:S.LoginWaitSeconds * 1000)
            if (-not [WizWin]::IsWindow($hwnd)) { throw "$name - the game window closed before the login could be typed." }
            $delay = [int]$script:S.KeyDelayMs
            $ok = [WizWin]::TypeText($hwnd, $acct.Username, $delay)
            if ($ok) { Wait-UI 300; $ok = [WizWin]::PressTab($hwnd) }
            if ($ok) { Wait-UI 500; $ok = [WizWin]::TypeText($hwnd, $acct.Password, $delay) }
            if ($ok) { Wait-UI 300; $ok = [WizWin]::PressEnter($hwnd) }
            if (-not $ok) { throw "$name - the game window stopped responding while the login was typed." }
        } finally {
            if ([WizWin]::IsWindow($hwnd)) { [WizWin]::EnableWindow($hwnd, $true) | Out-Null }
        }
        Set-WindowLabel $hwnd $acct.Label
        Write-Log "$name - login sent."
    }
    if ($script:S.ArrangeAfterLaunch -and [WizWin]::IsWindow($hwnd)) {
        [WizWin]::Place($hwnd, $cell.PX, $cell.PY, $cell.PW, $cell.PH, [bool]$script:S.Borderless)
    }
}

# $accounts = accounts to launch; $quick = one Quick Launch window instead
function Invoke-Launch([object[]]$accounts, [bool]$quick) {
    if ($Preview) { Write-Log 'Preview mode: launching is turned off.'; return }
    if (-not $script:S.BinPath) {
        Write-Log 'Wizard101 was not found. Set the game folder on the Settings tab.'
        $script:Tabs.SelectedTab = $script:TabSettings
        Show-Info "Wiz Launcher can't find Wizard101.`n`nOn the Settings tab, click Auto-detect, or click Browse and pick your Wizard101 folder."
        return
    }
    if (-not $quick -and $accounts.Count -eq 0) { Write-Log 'Tick at least one account first.'; return }
    Invoke-Busy {
        $todo = @($accounts | Where-Object { (Get-OpenLabels) -notcontains $_.Label })
        foreach ($a in $accounts) { if ($todo -notcontains $a) { Write-Log "$($a.Label) - already open, skipped." } }
        if (-not $quick -and $todo.Count -eq 0) {
            if ($script:S.ArrangeAfterLaunch) { $n = Invoke-Arrange; Write-Log "All selected accounts are already open. Arranged $n window(s)." }
            else { Write-Log 'All selected accounts are already open.' }
            return
        }
        $patchAcct = if ($todo.Count -gt 0) { $todo[0] } elseif ($script:Accounts.Count -gt 0) { $script:Accounts[0] } else { $null }
        if (-not (Confirm-GameUpToDate $patchAcct)) { Write-Log 'Launch stopped.'; return }
        # The update may have left a logged-in window behind (labeled); don't launch that account twice.
        $todo = @($todo | Where-Object { (Get-OpenLabels) -notcontains $_.Label })

        # One grid for the whole batch, sized for what will be open at the end.
        $extra = if ($quick) { 1 } else { @($todo | Where-Object { (Get-AccountIndex $_.Label) -lt 0 }).Count }
        $count = Get-GridCount $extra
        $cells = @(Get-Cells $count)
        $started = 0; $failed = @()

        if ($quick) {
            $slot = Get-FreeSlot (Get-WindowSlots $count).Taken $cells.Count
            if ($slot -lt 0) { $slot = 0 }
            Set-Progress 'Quick Launch'
            Write-Log 'Quick Launch - starting Wizard101...'
            try { Start-WizInstance $null $cells[$slot]; $started++ }
            catch [System.OperationCanceledException] { throw }
            catch { Write-Log "Error: $($_.Exception.Message)"; $failed += 'Quick Launch' }
        } else {
            $i = 0
            foreach ($a in $todo) {
                $i++
                Set-Progress "launching $i of $($todo.Count)"
                Write-Log "Launching $($a.Label) ($i of $($todo.Count))..."
                $slot = (Get-AccountIndex $a.Label) % $cells.Count
                try { Start-WizInstance $a $cells[$slot]; $started++ }
                catch [System.OperationCanceledException] { throw }
                catch { Write-Log "Error: $($_.Exception.Message)"; $failed += $a.Label }
                Update-AccountStatus
                if ($i -lt $todo.Count) { Wait-UI 1500 }
            }
        }
        if ($script:S.ArrangeAfterLaunch -and $started -gt 0) {
            Set-Progress 'arranging windows'
            Wait-UI 3000
            [void](Invoke-Arrange $count)
        }
        $total = if ($quick) { 1 } else { $todo.Count }
        if ($failed.Count -eq 0) {
            if ($quick) { Write-Log 'Done: Quick Launch window is open.' }
            else { Write-Log ("All {0} account(s) launched{1}." -f $started, $(if ($script:S.ArrangeAfterLaunch) { ' and arranged' } else { '' })) }
        } else {
            Write-Log ("Finished: {0} of {1} launched. Didn't start: {2} - see the messages above." -f $started, $total, ($failed -join ', '))
        }
        [WizWin]::Flash($script:MainForm.Handle)
    }
}

# ============================================================ Wiz Launcher updates
# Downloads a text file from the update source. Runs in the background (the window keeps
# responding), stops with Stop, and gives up after $AppUpdateTimeoutMs.
function Get-UpdateText([string]$name) {
    $base = New-Object System.Uri($AppUpdateUrl)
    $uri = New-Object System.Uri($base, [Uri]::EscapeDataString($name))
    if ($uri.Scheme -like 'http*') { $uri = New-Object System.Uri(($uri.AbsoluteUri + '?nocache=' + [DateTime]::UtcNow.Ticks)) }
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers['User-Agent'] = "WizLauncher/$AppVersion"
    $task = $null
    try {
        $task = $wc.DownloadStringTaskAsync($uri)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {
            if ($sw.ElapsedMilliseconds -gt $AppUpdateTimeoutMs) { throw 'GitHub did not answer in time.' }
            Wait-UI 50
        }
        if ($task.IsFaulted) { throw $task.Exception }
        return $task.Result
    } finally {
        if ($task -and -not $task.IsCompleted) { try { $wc.CancelAsync() } catch { } }
        $wc.Dispose()
    }
}

function Get-FriendlyWebError($ex) {
    while ($ex.InnerException) { $ex = $ex.InnerException }
    if ($ex -is [System.Net.WebException] -and $ex.Response -and [int]$ex.Response.StatusCode -eq 404) {
        return "the update wasn't found on GitHub (the repository may still be private)"
    }
    if ($ex -is [System.Net.WebException] -or $ex.Message -match 'did not answer|resolve|connect|timed out') { return "couldn't reach GitHub - are you online?" }
    return $ex.Message
}

function Get-ScriptVersion([string]$text) {
    if ($text -match "(?m)^\`$AppVersion\s*=\s*'(\d+(\.\d+){1,3})'") { return $Matches[1] }
    return $null
}

# The "What's new" part of CHANGELOG.md for one version (plain text, shortened).
function Get-ChangelogSection([string]$changelog, [string]$version) {
    $lines = $changelog -split "`r?`n"
    $out = New-Object System.Collections.ArrayList
    $in = $false
    foreach ($l in $lines) {
        if ($l -match '^## ') { if ($in) { break }; $in = ($l -match ('^## ' + [regex]::Escape($version) + '\b')); continue }
        if ($in -and $l.Trim()) { [void]$out.Add(($l -replace '\*\*', '' -replace '`', '')) }
    }
    $text = ($out -join "`n").Trim()
    if ($text.Length -gt 1200) { $text = $text.Substring(0, 1200).TrimEnd() + "`n..." }
    return $text
}

# Returns @{ Version; Newer; Script; Notes; Error }
function Find-AppUpdate {
    try {
        $text = Get-UpdateText 'WizLauncher.ps1'
        $v = Get-ScriptVersion $text
        if (-not $v) { throw "the file on GitHub doesn't look like Wiz Launcher" }
        $newer = ([version]$v) -gt ([version]$AppVersion)
        $notes = ''
        if ($newer) { try { $notes = Get-ChangelogSection (Get-UpdateText 'CHANGELOG.md') $v } catch [System.OperationCanceledException] { throw } catch { } }
        return @{ Version = $v; Newer = $newer; Script = $text; Notes = $notes; Error = $null }
    } catch [System.OperationCanceledException] { throw }
    catch { return @{ Version = $null; Newer = $false; Script = $null; Notes = ''; Error = (Get-FriendlyWebError $_.Exception) } }
}

# A downloaded script is only used if it arrived whole: right version, plain ASCII, parses
# without errors and has the main parts of the app.
function Test-UpdateScript([string]$text, [string]$version) {
    if (-not $text -or $text.Length -lt 20000) { return $false }
    if ((Get-ScriptVersion $text) -ne $version) { return $false }
    if ($text -match '[^\x00-\x7F]') { return $false }
    if ($text -notmatch 'function New-MainForm' -or $text -notmatch "Add-Type -TypeDefinition @'") { return $false }
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
    return ($errors.Count -eq 0)
}

# Replaces a file in Wiz Launcher's folder by writing a temp file next to it and swapping it in.
function Set-AppFile([string]$path, [string]$text) {
    $text = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"      # Windows line endings
    $tmp = "$path.new"
    [IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding($false)))
    if ([IO.File]::Exists($path)) {
        try { [IO.File]::Replace($tmp, $path, $null) } catch { [IO.File]::Copy($tmp, $path, $true); [IO.File]::Delete($tmp) }
    } else { [IO.File]::Move($tmp, $path) }
}

# Downloads, checks and installs the new version, keeping the current one in
# %APPDATA%\WizLauncher\update\previous. Accounts and settings aren't touched.
function Install-AppUpdate($u) {
    $dir = Split-Path -Parent $ScriptPath
    if (-not (Test-UpdateScript $u.Script $u.Version)) { throw 'The download looks incomplete, so nothing was changed. Try again later.' }
    Write-Log 'Downloading the rest of the update...'
    $bat = Get-UpdateText 'Wiz Launcher.bat'
    if ($bat -notmatch 'WizLauncher\.ps1' -or $bat.Length -gt 20000) { throw 'The downloaded Wiz Launcher.bat looks wrong, so nothing was changed.' }
    $prev = Join-Path $DataDir 'update\previous'
    New-Item -ItemType Directory -Force -Path $prev | Out-Null
    foreach ($n in $AppUpdateFiles) {
        $f = Join-Path $dir $n
        if ([IO.File]::Exists($f)) { [IO.File]::Copy($f, (Join-Path $prev $n), $true) }
    }
    [IO.File]::WriteAllText((Join-Path $prev 'version.txt'), $AppVersion)
    try {
        Set-AppFile $ScriptPath $u.Script
        Set-AppFile (Join-Path $dir 'Wiz Launcher.bat') $bat
    } catch [System.UnauthorizedAccessException] {
        throw "Wiz Launcher isn't allowed to change files in its folder ($dir). Move the folder somewhere you own (for example Documents), or download the new version from $AppUpdatePage."
    }
}

# Starts the new version and closes this one. The new copy waits for this one to exit.
function Restart-WizLauncher {
    $ps64 = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $cmd = '"{0}" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{1}" -Restarted{2}' -f $ps64, $ScriptPath, $(if ($Preview) { ' -Preview' } else { '' })
    Start-Process -FilePath "$env:SystemRoot\System32\conhost.exe" -WindowStyle Hidden -ArgumentList $cmd | Out-Null
    $script:CloseAfterBusy = $true
}

# The whole check-ask-install-restart flow. $quiet: at startup (respects "skip this version",
# says nothing when up to date). Runs inside Invoke-Busy.
function Invoke-AppUpdate([bool]$quiet) {
    Write-Log 'Checking for a new version of Wiz Launcher...'
    $u = Find-AppUpdate
    if ($u.Error) {
        $why = $u.Error.TrimEnd('.') + $(if ($u.Error -match '\?$') { '' } else { '.' })
        Write-Log "Couldn't check for Wiz Launcher updates: $why"
        if (-not $quiet) { Show-Info "Couldn't check for Wiz Launcher updates:`n`n$why" }
        return
    }
    if (-not $u.Newer) {
        Write-Log "Wiz Launcher is up to date ($AppVersion)."
        if (-not $quiet) { Show-Info "Wiz Launcher is up to date (version $AppVersion)." }
        return
    }
    Write-Log "Wiz Launcher $($u.Version) is available (you have $AppVersion)."
    $script:AppUpdateState = "Wiz Launcher $($u.Version) available"
    Update-HeaderStatus $null
    if ($quiet -and $script:S.SkippedAppVersion -eq $u.Version) { return }
    $notes = if ($u.Notes) { "`n`nWhat's new:`n$($u.Notes)" } else { '' }
    $msg = "Wiz Launcher $($u.Version) is available (you have $AppVersion).$notes`n`nUpdate now? Your accounts and settings are kept, and Wiz Launcher restarts by itself."
    if (-not (Confirm-YesNo $msg)) {
        $script:S.SkippedAppVersion = $u.Version; Save-Settings
        Write-Log 'Update skipped. You can update any time with Settings > Check for Wiz Launcher update.'
        return
    }
    Install-AppUpdate $u
    $script:S.JustUpdatedFrom = $AppVersion
    $script:S.SkippedAppVersion = ''
    Save-Settings
    Write-Log "Updated to $($u.Version). Restarting Wiz Launcher..."
    Restart-WizLauncher
}

# ============================================================ desktop shortcut
function New-DesktopShortcut {
    $dir = Split-Path -Parent $ScriptPath
    $gameExe = Get-GameExe
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Wiz Launcher.lnk'))
    # conhost + hidden keeps the console window out of the way (Windows Terminal ignores "hidden")
    $lnk.TargetPath = "$env:SystemRoot\System32\conhost.exe"
    $lnk.Arguments = '"' + "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" + '" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $ScriptPath + '"'
    $lnk.WorkingDirectory = $dir
    $lnk.WindowStyle = 7
    if ($gameExe -and [IO.File]::Exists($gameExe)) { $lnk.IconLocation = "$gameExe,0" }
    $lnk.Description = 'Wizard101 multi-account launcher'
    $lnk.Save()
}

# ============================================================ main window
function New-MainForm {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Wiz Launcher $AppVersion"
    $form.Font = $script:UiFont
    $form.StartPosition = 'CenterScreen'
    $form.ClientSize = New-Object System.Drawing.Size((Px 600), (Px 584))
    $form.FormBorderStyle = 'FixedSingle'
    $form.MaximizeBox = $false
    $form.BackColor = [System.Drawing.SystemColors]::Window
    if ($script:AppIcon) { $form.Icon = $script:AppIcon }
    $script:MainForm = $form

    # ---------------- header band, tabs, status bar
    $hdr = New-Object System.Windows.Forms.Panel
    $hdr.Dock = 'Top'; $hdr.Height = Px 64
    $hdr.BackColor = $script:AccentDk
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.SizeMode = 'Zoom'
    $pic.Location = New-Object System.Drawing.Point((Px 16), (Px 12))
    $pic.Size = New-Object System.Drawing.Size((Px 40), (Px 40))
    if ($script:AppIcon) { $pic.Image = $script:AppIcon.ToBitmap() }
    $ttl = New-Object System.Windows.Forms.Label
    $ttl.Text = 'Wiz Launcher'; $ttl.AutoSize = $true
    $ttl.ForeColor = [System.Drawing.Color]::White
    $ttl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    $ttl.Location = New-Object System.Drawing.Point((Px 64), (Px 7))
    $sub = New-Object System.Windows.Forms.Label
    $sub.AutoSize = $true
    $sub.ForeColor = [System.Drawing.Color]::FromArgb(205, 195, 240)
    $sub.Location = New-Object System.Drawing.Point((Px 66), (Px 38))
    $hdr.Controls.AddRange(@($pic, $ttl, $sub))
    $script:HeaderSub = $sub

    $ss = New-Object System.Windows.Forms.StatusStrip
    $ss.SizingGrip = $false
    $stLbl = New-Object System.Windows.Forms.ToolStripStatusLabel
    $stLbl.Spring = $true; $stLbl.TextAlign = 'MiddleLeft'; $stLbl.Text = 'Ready'
    $stBar = New-Object System.Windows.Forms.ToolStripProgressBar
    $stBar.Style = 'Marquee'; $stBar.MarqueeAnimationSpeed = 30; $stBar.Visible = $false
    $stBar.Size = New-Object System.Drawing.Size((Px 120), (Px 16))
    [void]$ss.Items.Add($stLbl); [void]$ss.Items.Add($stBar)
    $script:StatusLabel = $stLbl; $script:StatusBar = $stBar

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'
    $tabs.Padding = New-Object System.Drawing.Point((Px 14), (Px 5))
    $tLaunch = New-Object System.Windows.Forms.TabPage 'Launch'
    $tAcc    = New-Object System.Windows.Forms.TabPage 'Accounts'
    $tWin    = New-Object System.Windows.Forms.TabPage 'Windows'
    $tSet    = New-Object System.Windows.Forms.TabPage 'Settings'
    foreach ($tp in @($tLaunch, $tAcc, $tWin, $tSet)) { $tp.UseVisualStyleBackColor = $true }
    $tabs.TabPages.AddRange(@($tLaunch, $tAcc, $tWin, $tSet))
    $form.Controls.Add($tabs); $form.Controls.Add($ss); $form.Controls.Add($hdr)
    $tabs.BringToFront()
    $script:Tabs = $tabs; $script:TabLaunch = $tLaunch; $script:TabAccounts = $tAcc; $script:TabWindows = $tWin; $script:TabSettings = $tSet

    # ---------------- Launch tab
    Add-Label $tLaunch 'Accounts to launch' 14 12 200 | Out-Null
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true
    $lv.HeaderStyle = 'Nonclickable'; $lv.MultiSelect = $false; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point((Px 14), (Px 34))
    $lv.Size = New-Object System.Drawing.Size((Px 300), (Px 200))
    [void]$lv.Columns.Add('Account', (Px 176))
    [void]$lv.Columns.Add('Status', (Px 100))
    $il = New-Object System.Windows.Forms.ImageList
    $il.ImageSize = New-Object System.Drawing.Size(1, (Px 24))      # roomier rows
    $lv.SmallImageList = $il
    $tLaunch.Controls.Add($lv)
    $script:Lv = $lv
    $empty = New-Object System.Windows.Forms.Label
    $empty.Text = "No accounts yet.`nAdd them on the Accounts tab."
    $empty.TextAlign = 'MiddleCenter'; $empty.ForeColor = $script:Muted; $empty.BackColor = [System.Drawing.SystemColors]::Window
    $empty.Location = New-Object System.Drawing.Point((Px 16), (Px 70))
    $empty.Size = New-Object System.Drawing.Size((Px 296), (Px 80))
    $empty.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLaunch.Controls.Add($empty); $empty.BringToFront()
    $script:EmptyLabel = $empty

    $bAll  = Add-Button $tLaunch 'Select all' 14 242 146
    $bNone = Add-Button $tLaunch 'Select none' 168 242 146

    $bGo = Add-Button $tLaunch 'Launch + log in' 330 34 248 50
    Set-PrimaryButton $bGo
    $script:BtnGo = $bGo
    $bQuick = Add-Button $tLaunch 'Quick Launch (no login)' 330 92 248 32
    $bArr = Add-Button $tLaunch 'Arrange windows' 330 132 248 32
    Add-Note $tLaunch 'Double-click an account to launch just that one.' 330 176 248 | Out-Null
    Set-Tip $bGo 'Starts every ticked account and logs it in. Checks for a Wizard101 update first.'
    Set-Tip $bQuick 'Opens one game window at the login screen, for you to type in yourself.'
    Set-Tip $bArr 'Puts every open game window back into its tile.'

    Add-Label $tLaunch 'Activity' 14 284 200 | Out-Null
    $log = New-Object System.Windows.Forms.RichTextBox
    $log.ReadOnly = $true; $log.DetectUrls = $false
    $log.BackColor = [System.Drawing.SystemColors]::Window
    $log.BorderStyle = 'FixedSingle'
    $log.Font = $script:LogFont
    $log.ScrollBars = 'Vertical'
    $log.Location = New-Object System.Drawing.Point((Px 14), (Px 304))
    $log.Size = New-Object System.Drawing.Size((Px 564), (Px 138))
    $tLaunch.Controls.Add($log)
    $script:LogBox = $log
    $script:LaunchControls = @($lv, $bAll, $bNone, $bQuick, $bArr)

    $empty.Add_Click({ $script:Tabs.SelectedTab = $script:TabAccounts })
    $bAll.Add_Click({ Set-AllChecked $true })
    $bNone.Add_Click({ Set-AllChecked $false })
    # Ticks are saved as soon as they change, so they survive editing the account list.
    $lv.Add_ItemChecked({
        if ($script:Populating) { return }
        $script:S.Checked = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index].Label } })
        Save-Settings
    })
    # A double-click launches that one account (and must not flip its tick).
    $lv.Add_MouseDown({ $script:DoubleClicking = ($_.Clicks -gt 1) })
    $lv.Add_ItemCheck({ if ($script:DoubleClicking) { $_.NewValue = $_.CurrentValue } })
    $lv.Add_MouseDoubleClick({
        $hit = $script:Lv.HitTest($_.Location)
        $script:PendingLaunch = if ($hit.Item) { $script:Accounts[$hit.Item.Index] } else { $null }
        # Run the launch after the list has finished handling the double-click (so the tick stays put).
        $script:MainForm.BeginInvoke([Action]{
            $script:DoubleClicking = $false
            $a = $script:PendingLaunch; $script:PendingLaunch = $null
            if ($a) { Invoke-Launch @($a) $false }
        }) | Out-Null
    })
    $bGo.Add_Click({
        if ($script:Busy) {
            if (-not $script:CancelRequested) { $script:CancelRequested = $true; Write-Log 'Stopping...' }
            return
        }
        $sel = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } })
        Invoke-Launch $sel $false
    })
    $bQuick.Add_Click({ Invoke-Launch @() $true })
    $bArr.Add_Click({ $n = Invoke-Arrange; Write-Log "Arranged $n window(s)."; Update-AccountStatus })

    # ---------------- Accounts tab
    $lb = New-Object System.Windows.Forms.ListView
    $lb.View = 'Details'; $lb.FullRowSelect = $true; $lb.MultiSelect = $false; $lb.HideSelection = $false
    $lb.HeaderStyle = 'Nonclickable'
    $lb.Location = New-Object System.Drawing.Point((Px 14), (Px 14))
    $lb.Size = New-Object System.Drawing.Size((Px 340), (Px 300))
    [void]$lb.Columns.Add('Nickname', (Px 150))
    [void]$lb.Columns.Add('Wizard101 username', (Px 166))
    $il2 = New-Object System.Windows.Forms.ImageList
    $il2.ImageSize = New-Object System.Drawing.Size(1, (Px 24))
    $lb.SmallImageList = $il2
    $tAcc.Controls.Add($lb)
    $script:Lb = $lb
    $bAdd  = Add-Button $tAcc 'Add account...' 368 14 210
    $bEdit = Add-Button $tAcc 'Edit...' 368 50 210
    $bDel  = Add-Button $tAcc 'Delete' 368 86 210
    $bUp   = Add-Button $tAcc 'Move up' 368 134 210
    $bDown = Add-Button $tAcc 'Move down' 368 170 210
    $bPw   = Add-Button $tAcc 'Change master password...' 368 286 210
    Set-PrimaryButton $bAdd
    $script:AccButtons = @{ Edit = $bEdit; Del = $bDel; Up = $bUp; Down = $bDown }
    $n1 = Add-Note $tAcc 'The order here is the order of the tiles in the grid (left to right, top to bottom).' 14 326 564
    Add-Note $tAcc 'Usernames and passwords are encrypted with your master password (AES-256). Nicknames are not.' 14 (Below $n1 4) 564 | Out-Null

    $bAdd.Add_Click({
        $a = Show-AccountDialog $null
        if ($a) { [void]$script:Accounts.Add($a); Save-Vault; Update-AccountList; Select-Account ($script:Accounts.Count - 1) }
    })
    $editAction = {
        $i = Get-SelectedAccount
        if ($i -lt 0) { return }
        $old = $script:Accounts[$i]
        $a = Show-AccountDialog $old
        if ($a) {
            $script:Accounts[$i] = $a
            if ($old.Label -ne $a.Label) { Rename-AccountRefs $old.Label $a.Label }
            Save-Vault; Update-AccountList; Select-Account $i
        }
    }
    $bEdit.Add_Click($editAction)
    $lb.Add_DoubleClick($editAction)
    $lb.Add_SelectedIndexChanged({ Update-AccountButtons })
    $lb.Add_KeyDown({ if ($_.KeyCode -eq 'Delete') { $script:AccButtons.Del.PerformClick() } })
    $bDel.Add_Click({
        $i = Get-SelectedAccount
        if ($i -lt 0) { return }
        $label = $script:Accounts[$i].Label
        if (Confirm-YesNo "Remove '$label' from Wiz Launcher?`n`nThis only deletes the saved login here; your Wizard101 account isn't affected." $true) {
            $script:Accounts.RemoveAt($i)
            $script:S.Checked = @($script:S.Checked | Where-Object { $_ -ne $label })
            if ($script:S.SavedLayout.ContainsKey($label)) { $script:S.SavedLayout.Remove($label) }
            Save-Settings; Save-Vault; Update-AccountList
            if ($script:Accounts.Count -gt 0) { Select-Account ([math]::Min($i, $script:Accounts.Count - 1)) }
        }
    })
    $bUp.Add_Click({ Move-Account -1 })
    $bDown.Add_Click({ Move-Account 1 })
    $bPw.Add_Click({
        $r = Show-MasterDialog 'change' 'Enter your current master password, then choose a new one.' ([bool]$script:S.RememberKey)
        if (-not $r -or $r.Forgot) { return }
        if ($r.Current -cne $script:Master) { Show-Error 'That is not the current master password.'; return }
        $script:Master = $r.Password
        [WizVault]::Forget()
        Save-Vault
        Set-RememberKey $r.Remember
        $script:Syncing = $true; $script:ChkRemember.Checked = [bool]$script:S.RememberKey; $script:Syncing = $false
        Show-Info 'Master password changed. Use the new one next time you unlock Wiz Launcher.'
    })

    # ---------------- Windows tab
    $gGrid = Add-Group $tWin 'Grid' 14 8 564 220
    Add-Label $gGrid 'Layout:' 14 29 60 | Out-Null
    $cbLayout = Add-Combo $gGrid 76 26 110 $Layouts
    $cbLayout.SelectedItem = $script:S.Layout
    Add-Label $gGrid 'Monitor:' 210 29 60 | Out-Null
    $cbMon = Add-Combo $gGrid 274 26 274 $null
    $screens = [System.Windows.Forms.Screen]::AllScreens
    $selMon = 0
    for ($i = 0; $i -lt $screens.Count; $i++) {
        $s = $screens[$i]
        [void]$cbMon.Items.Add(('{0}: {1}x{2}{3}' -f ($i + 1), $s.Bounds.Width, $s.Bounds.Height, $(if ($s.Primary) { ' (main)' } else { '' })))
        if ($s.Primary -and -not $script:S.Monitor) { $selMon = $i }
    }
    for ($i = 0; $i -lt $screens.Count; $i++) { if ($screens[$i].DeviceName -eq $script:S.Monitor) { $selMon = $i } }
    if ($selMon -eq 0 -and $script:S.Monitor) { for ($i = 0; $i -lt $screens.Count; $i++) { if ($screens[$i].Primary) { $selMon = $i } } }
    $cbMon.SelectedIndex = $selMon
    $script:CbLayout = $cbLayout; $script:CbMon = $cbMon; $script:Screens = $screens

    $chkBorder = Add-Check $gGrid 'Borderless windows (no title bars)' 14 62 $script:S.Borderless
    $chkTask   = Add-Check $gGrid 'Use the whole screen, including the taskbar area' 14 86 $script:S.CoverTaskbar
    $chkRes    = Add-Check $gGrid 'Auto-resolution: set each game''s resolution to fit its tile' 14 110 $script:S.AutoResolution
    $chkArr    = Add-Check $gGrid 'Arrange windows automatically after launching' 14 134 $script:S.ArrangeAfterLaunch
    $chkPack   = Add-Check $gGrid 'Keep windows together (spare space goes to the screen edges)' 14 158 $script:S.PackWindows
    $script:ChkBorder = $chkBorder; $script:ChkTask = $chkTask; $script:ChkRes = $chkRes; $script:ChkArr = $chkArr; $script:ChkPack = $chkPack
    Set-Tip $chkPack 'The game only runs at fixed resolutions, so windows are usually a little smaller than their tile. This puts them edge to edge instead of leaving gaps between them.'
    Set-Tip $cbLayout 'Auto makes a tile for every saved account. Pick a fixed grid (for example 2x1) if you usually launch fewer.'
    Set-Tip $chkRes 'Applies when a window is launched. Already-open windows are only moved, never stretched, so the mouse stays lined up.'
    $info = Add-Note $gGrid '' 14 188 536
    $script:GridInfo = $info

    $bArr2 = Add-Button $tWin 'Arrange windows' 14 238 180 30
    $bSave = Add-Button $tWin 'Save layout' 206 238 180 30
    $bRest = Add-Button $tWin 'Restore layout' 398 238 180 30
    Set-Tip $bSave 'Remembers where each labeled game window is, if you prefer to place them yourself.'
    Add-Label $tWin 'Open game windows' 14 280 200 | Out-Null
    $lbWin = New-Object System.Windows.Forms.ListBox
    $lbWin.IntegralHeight = $false
    $lbWin.Location = New-Object System.Drawing.Point((Px 14), (Px 302))
    $lbWin.Size = New-Object System.Drawing.Size((Px 448), (Px 138))
    $tWin.Controls.Add($lbWin)
    $script:LbWin = $lbWin
    $bRef = Add-Button $tWin 'Refresh' 474 302 104 30

    $applyWin = {
        $script:S.Layout = [string]$script:CbLayout.SelectedItem
        $script:S.Monitor = $script:Screens[$script:CbMon.SelectedIndex].DeviceName
        $script:S.Borderless = $script:ChkBorder.Checked
        $script:S.CoverTaskbar = $script:ChkTask.Checked
        $script:S.AutoResolution = $script:ChkRes.Checked
        $script:S.ArrangeAfterLaunch = $script:ChkArr.Checked
        $script:S.PackWindows = $script:ChkPack.Checked
        Save-Settings
        Update-GridInfo
    }
    $cbLayout.Add_SelectedIndexChanged($applyWin)
    $cbMon.Add_SelectedIndexChanged($applyWin)
    foreach ($c in @($chkBorder, $chkTask, $chkRes, $chkArr, $chkPack)) { $c.Add_CheckedChanged($applyWin) }

    $bArr2.Add_Click({ $n = Invoke-Arrange; Update-WindowList; Write-Log "Arranged $n window(s)." })
    $bSave.Add_Click({
        $r = Save-WindowLayout
        if ($r.Saved -eq 0) { Show-Info "No windows were saved. Wiz Launcher recognises the windows it launched (their title shows the account's nickname), so launch them from here first." }
        else { Show-Info ("Saved the position of {0} window(s).{1}" -f $r.Saved, $(if ($r.Skipped) { " $($r.Skipped) unlabeled or minimized window(s) were skipped." } else { '' })) }
    })
    $bRest.Add_Click({
        $n = Restore-WindowLayout; Update-WindowList
        if ($n -eq 0) { Show-Info 'No windows were moved. Save a layout first, with the windows Wiz Launcher launched.' } else { Show-Info "Restored $n window(s)." }
    })
    $bRef.Add_Click({ Update-WindowList })
    $tabs.Add_SelectedIndexChanged({ if ($this.SelectedTab -eq $script:TabWindows) { Update-WindowList; Update-GridInfo } })

    # ---------------- Settings tab
    $gBin = Add-Group $tSet 'Wizard101 game folder' 14 8 564 88
    $tbBin = Add-TextBox $gBin 14 26 320
    $tbBin.Text = $script:S.BinPath
    $script:TbBin = $tbBin
    $bBrowse = Add-Button $gBin 'Browse...' 342 24 98 26
    $bDetect = Add-Button $gBin 'Auto-detect' 448 24 102 26
    $binState = Add-Label $gBin '' 14 58 536
    $script:BinState = $binState

    $gLog = Add-Group $tSet 'Logging in' 14 104 564 86
    Add-Label $gLog 'Wait before typing the login (seconds):' 14 29 280 | Out-Null
    $nudWait = New-Object System.Windows.Forms.NumericUpDown
    $nudWait.Location = New-Object System.Drawing.Point((Px 300), (Px 26))
    $nudWait.Width = Px 64
    $nudWait.Minimum = 2; $nudWait.Maximum = 60
    $nudWait.Value = [int]$script:S.LoginWaitSeconds
    $gLog.Controls.Add($nudWait)
    $script:NudWait = $nudWait
    Set-Tip $nudWait 'Raise this if the login gets typed before the login screen has finished loading.'
    $chkRem = Add-Check $gLog 'Unlock automatically on this PC (skip the master password prompt)' 14 56 ([bool]$script:S.RememberKey)
    $script:ChkRemember = $chkRem
    Set-Tip $chkRem 'Windows keeps the master password for your Windows account, so anyone using this Windows login can open Wiz Launcher.'

    $gUpd = Add-Group $tSet 'Updates' 14 198 564 136
    $chkUpd = Add-Check $gUpd 'Check for Wizard101 updates before launching' 14 24 ([bool]$script:S.CheckGameUpdates)
    $chkOff = Add-Check $gUpd 'When updating Wizard101, log in to KingsIsle''s launcher for me' 14 48 ([bool]$script:S.OfficialAutoLogin)
    $chkApp = Add-Check $gUpd 'Check for new versions of Wiz Launcher when it opens' 14 72 ([bool]$script:S.CheckAppUpdates)
    Set-Tip $chkUpd 'Updates are always installed by KingsIsle''s own launcher. Wiz Launcher only checks the version and fills in the login.'
    Set-Tip $chkOff 'Uses the first account being launched.'
    Set-Tip $chkApp 'New versions come from GitHub. Wiz Launcher asks before updating, and your accounts and settings are kept.'
    $bUpdate = Add-Button $gUpd 'Check for game update' 14 98 220 28
    $bAppUpd = Add-Button $gUpd 'Check for Wiz Launcher update' 242 98 230 28
    $script:ChkUpdates = $chkUpd; $script:ChkOfficialLogin = $chkOff; $script:ChkAppUpdates = $chkApp

    $gTools = Add-Group $tSet 'Startup and tools' 14 342 564 92
    $chkStart = Add-Check $gTools 'Launch the ticked accounts as soon as Wiz Launcher opens' 14 24 ([bool]$script:S.LaunchOnStart)
    $script:ChkStart = $chkStart
    $bShortcut = Add-Button $gTools 'Create desktop shortcut' 14 52 172 30
    $bData     = Add-Button $gTools 'Open data folder' 196 52 172 30
    $bRestore  = Add-Button $gTools 'Undo game video changes' 378 52 172 30
    Set-Tip $bRestore 'Puts back the game''s settings files exactly as they were before Wiz Launcher first changed them.'
    Set-Tip $bData 'Your vault, settings, log and backups. Settings are saved automatically.'

    $updateBinState = {
        if (Test-WizBin $script:S.BinPath) { $script:BinState.Text = 'Wizard101 found.'; $script:BinState.ForeColor = $script:Good }
        else { $script:BinState.Text = "Wizard101 isn't in this folder. Pick the Wizard101 folder (or its Bin folder), or click Auto-detect."; $script:BinState.ForeColor = $script:Bad }
    }
    $script:UpdateBinState = $updateBinState
    & $updateBinState
    $bBrowse.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Pick your Wizard101 folder (or the Bin folder inside it)'
        if ($d.ShowDialog() -eq 'OK') { $script:TbBin.Text = $d.SelectedPath }
    })
    $bDetect.Add_Click({
        $f = Find-WizBin
        if ($f) { $script:TbBin.Text = $f } else { Show-Error "Could not find Wizard101 automatically. Click Browse and pick the folder you installed it in." }
    })
    $tbBin.Add_TextChanged({
        $b = Resolve-WizBin $script:TbBin.Text
        if ($b) { $script:S.BinPath = $b; Save-Settings; $script:UpdateCache = $null }
        elseif (-not (Test-WizBin $script:S.BinPath)) { $script:S.BinPath = '' }
        & $script:UpdateBinState
        if ($b -and $b -ne $script:TbBin.Text) { $script:TbBin.Text = $b }
    })
    $nudWait.Add_ValueChanged({ $script:S.LoginWaitSeconds = [int]$script:NudWait.Value; Save-Settings })
    $chkRem.Add_CheckedChanged({ if (-not $script:Syncing) { Set-RememberKey $script:ChkRemember.Checked } })
    $chkUpd.Add_CheckedChanged({ $script:S.CheckGameUpdates = $script:ChkUpdates.Checked; Save-Settings })
    $chkOff.Add_CheckedChanged({ $script:S.OfficialAutoLogin = $script:ChkOfficialLogin.Checked; Save-Settings })
    $chkStart.Add_CheckedChanged({ $script:S.LaunchOnStart = $script:ChkStart.Checked; Save-Settings })
    $chkApp.Add_CheckedChanged({ $script:S.CheckAppUpdates = $script:ChkAppUpdates.Checked; Save-Settings })
    $bAppUpd.Add_Click({
        $script:Tabs.SelectedTab = $script:TabLaunch
        Invoke-Busy { Invoke-AppUpdate $false }
    })
    $bShortcut.Add_Click({
        try { New-DesktopShortcut; Show-Info 'Added "Wiz Launcher" to your desktop.' }
        catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
    })
    $bData.Add_Click({ New-Item -ItemType Directory -Force -Path $DataDir | Out-Null; Start-Process explorer.exe $DataDir })
    $bRestore.Add_Click({
        if (@([WizWin]::GetHandles()).Count -gt 0) { Show-Info 'Close all Wizard101 windows first - the game saves its settings when it closes and would undo this.'; return }
        try { $n = Restore-GameSettings } catch { Show-Error "Could not restore the game settings: $($_.Exception.Message)"; return }
        if ($n -eq 0) { Show-Info 'Nothing to undo: Wiz Launcher has not changed the game settings yet.'; return }
        if ($script:S.AutoResolution -and (Confirm-YesNo "Game video settings restored.`n`nAuto-resolution is still on, so the next launch would change them again. Turn Auto-resolution off?")) {
            $script:ChkRes.Checked = $false
        } else { Show-Info 'Game video settings restored.' }
    })
    $bUpdate.Add_Click({
        $script:Tabs.SelectedTab = $script:TabLaunch
        Invoke-Busy {
            Write-Log 'Checking for Wizard101 updates...'
            $st = Get-GameUpdateStatus $false
            Update-HeaderStatus $st
            if ($st.Error) { Write-Log "Could not check for game updates: $($st.Error)"; return }
            if ($st.Unknown) { Write-Log "Couldn't tell which Wizard101 version is installed (latest is $($st.Latest))."; return }
            if ($st.UpToDate) { Write-Log "Wizard101 is up to date ($($st.Installed))."; return }
            $from = if ($st.Installed) { $st.Installed } else { 'unknown' }
            Write-Log "A Wizard101 update is available (installed $from, latest $($st.Latest))."
            if (-not (Confirm-YesNo "Wizard101 has an update.`n`nInstalled: $from`nLatest: $($st.Latest)`n`nInstall it now with the official Wizard101 launcher?")) { return }
            $acct = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } }) | Select-Object -First 1
            if (-not $acct -and $script:Accounts.Count -gt 0) { $acct = $script:Accounts[0] }
            if (Invoke-GamePatch $st.Latest $acct) { Write-Log 'Wizard101 is up to date.'; Update-HeaderStatus (Get-GameUpdateStatus) }
        }
    })

    # ---------------- startup and closing
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 3000
    $timer.Add_Tick({ if (-not $script:MainForm.IsDisposed -and $script:MainForm.Visible) { Update-AccountStatus } })
    $script:StatusTimer = $timer

    $form.Add_Shown({
        $f = $script:MainForm
        # The .bat and the shortcut start PowerShell minimized (to hide the console), and Windows
        # hands that "minimized" on to the first window shown, so put the main window back.
        if ($f.WindowState -eq 'Minimized') { $f.WindowState = 'Normal' }
        [WizWin]::SetCaptionColor($f.Handle, $script:AccentDk.R, $script:AccentDk.G, $script:AccentDk.B)
        Restore-MainWindowPosition
        $f.Activate()
        Write-Log "Wiz Launcher $AppVersion ready."
        foreach ($n in $script:StartupNotes) { Write-Log $n }
        if ($script:S.JustUpdatedFrom) {
            Write-Log "Wiz Launcher was updated from $($script:S.JustUpdatedFrom) to $AppVersion. See CHANGELOG.md for what's new."
            $script:S.JustUpdatedFrom = ''; Save-Settings
        }
        if ($Preview) { Write-Log 'Preview mode: made-up accounts, nothing is saved and launching is turned off.'; $script:HeaderSub.Text = 'Preview - made-up accounts'; return }
        if (-not $script:S.ShortcutOffered) {
            $script:S.ShortcutOffered = $true
            Save-Settings
            if (Confirm-YesNo 'Add a "Wiz Launcher" shortcut to your desktop?') {
                try { New-DesktopShortcut } catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
            }
        }
        $script:StatusTimer.Start()
        if (-not $script:S.BinPath) {
            Write-Log "Wizard101 wasn't found. Set the game folder on the Settings tab."
            $script:Tabs.SelectedTab = $script:TabSettings
            return
        }
        if ($script:Accounts.Count -eq 0) { $script:Tabs.SelectedTab = $script:TabAccounts; Write-Log 'Add your accounts on the Accounts tab to get started.' }
        if ($script:S.CheckGameUpdates) {
            Invoke-Busy {
                Write-Log 'Checking for Wizard101 updates...'
                $st = Get-GameUpdateStatus $false
                Update-HeaderStatus $st
                if ($st.Error) { Write-Log "Could not check for game updates: $($st.Error)" }
                elseif ($st.Unknown) { Write-Log "Couldn't tell which Wizard101 version is installed." }
                elseif ($st.UpToDate) { Write-Log "Wizard101 is up to date ($($st.Installed))." }
                else { Write-Log "A Wizard101 update is available ($($st.Latest)). It will be installed when you launch." }
            } $false
        }
        if ($script:CloseAfterBusy) { return }
        if ($script:S.CheckAppUpdates) { Invoke-Busy { Invoke-AppUpdate $true } }
        if ($script:CloseAfterBusy) { return }
        if ($script:S.LaunchOnStart) {
            $sel = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } })
            if ($sel.Count -gt 0) { Write-Log 'Launching the ticked accounts (you can turn this off on the Settings tab)...'; Invoke-Launch $sel $false }
        }
    })
    $form.Add_FormClosing({
        if ($script:Busy) {
            $_.Cancel = $true
            if (-not $script:CloseAfterBusy -and (Confirm-YesNo 'Wiz Launcher is still working (launching or installing an update). Stop and close?' $true)) {
                $script:CloseAfterBusy = $true
                $script:CancelRequested = $true
            }
            return
        }
        try { $script:StatusTimer.Stop() } catch { }
        try { Save-MainWindowPosition } catch { }
    })

    return $form
}

# ============================================================ main window helpers
function Set-AllChecked([bool]$on) {
    $script:Populating = $true
    foreach ($it in $script:Lv.Items) { $it.Checked = $on }
    $script:Populating = $false
    $script:S.Checked = if ($on) { @($script:Accounts | ForEach-Object { $_.Label }) } else { @() }
    Save-Settings
}

function Get-SelectedAccount {
    if ($script:Lb.SelectedIndices.Count -eq 0) { return -1 }
    return [int]$script:Lb.SelectedIndices[0]
}
function Select-Account([int]$i) {
    if ($i -lt 0 -or $i -ge $script:Lb.Items.Count) { return }
    $script:Lb.Items[$i].Selected = $true
    $script:Lb.Items[$i].Focused = $true
    $script:Lb.EnsureVisible($i)
    Update-AccountButtons
}
function Update-AccountButtons {
    $i = Get-SelectedAccount; $n = $script:Accounts.Count
    $script:AccButtons.Edit.Enabled = ($i -ge 0)
    $script:AccButtons.Del.Enabled = ($i -ge 0)
    $script:AccButtons.Up.Enabled = ($i -gt 0)
    $script:AccButtons.Down.Enabled = ($i -ge 0 -and $i -lt $n - 1)
}
function Move-Account([int]$delta) {
    $i = Get-SelectedAccount; $j = $i + $delta
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $script:Accounts.Count) { return }
    $t = $script:Accounts[$i]; $script:Accounts[$i] = $script:Accounts[$j]; $script:Accounts[$j] = $t
    Save-Vault; Update-AccountList; Select-Account $j
}
# A renamed account keeps its tick, its saved window position and its open window.
function Rename-AccountRefs([string]$old, [string]$new) {
    $script:S.Checked = @($script:S.Checked | ForEach-Object { if ($_ -eq $old) { $new } else { $_ } })
    if ($script:S.SavedLayout.ContainsKey($old)) { $v = $script:S.SavedLayout[$old]; $script:S.SavedLayout.Remove($old); $script:S.SavedLayout[$new] = $v }
    foreach ($h in [WizWin]::GetHandles()) { if ((Get-LabelFromTitle ([WizWin]::GetTitle($h))) -eq $old) { Set-WindowLabel $h $new } }
    Save-Settings
}

function Update-AccountList {
    $script:Populating = $true
    $script:Lv.BeginUpdate(); $script:Lb.BeginUpdate()
    $script:Lv.Items.Clear(); $script:Lb.Items.Clear()
    foreach ($a in $script:Accounts) {
        $it = New-Object System.Windows.Forms.ListViewItem($a.Label)
        $it.UseItemStyleForSubItems = $false
        [void]$it.SubItems.Add('')
        $it.Checked = ($script:S.Checked -contains $a.Label)
        [void]$script:Lv.Items.Add($it)
        $it2 = New-Object System.Windows.Forms.ListViewItem($a.Label)
        [void]$it2.SubItems.Add($a.Username)
        [void]$script:Lb.Items.Add($it2)
    }
    $script:Lv.EndUpdate(); $script:Lb.EndUpdate()
    $script:Populating = $false
    $script:EmptyLabel.Visible = ($script:Accounts.Count -eq 0)
    Update-AccountButtons
    Update-AccountStatus
    Update-GridInfo
}

# "Running" next to accounts whose game window is open, plus the header line.
function Update-AccountStatus {
    if (-not $script:Lv -or $script:Lv.IsDisposed) { return }
    $open = Get-OpenLabels
    $running = 0
    foreach ($it in $script:Lv.Items) {
        $isOpen = $open -contains $script:Accounts[$it.Index].Label
        if ($isOpen) { $running++ }
        $txt = if ($isOpen) { 'Running' } else { '' }
        if ($it.SubItems[1].Text -ne $txt) { $it.SubItems[1].Text = $txt; $it.SubItems[1].ForeColor = $script:Good }
    }
    $script:RunningCount = $running
    Update-HeaderStatus $null
}

# Header subtitle: accounts, running windows and the game version state.
function Update-HeaderStatus($st) {
    if ($Preview -or -not $script:HeaderSub) { return }
    if ($st) {
        $script:GameState = if (-not $script:S.BinPath) { "Wizard101 not found" }
            elseif ($st.Error) { 'update check unavailable' }
            elseif ($st.Unknown) { 'game version unknown' }
            elseif ($st.UpToDate) { "Wizard101 up to date ($(Get-RevisionNumber $st.Installed))" }
            else { 'Wizard101 update available' }
    }
    $parts = @(('{0} account{1}' -f $script:Accounts.Count, $(if ($script:Accounts.Count -eq 1) { '' } else { 's' })))
    if ($script:RunningCount) { $parts += "$($script:RunningCount) running" }
    if ($script:GameState) { $parts += $script:GameState }
    if ($script:AppUpdateState) { $parts += $script:AppUpdateState }
    $script:HeaderSub.Text = $parts -join '   |   '
}

function Update-WindowList {
    $script:LbWin.Items.Clear()
    foreach ($h in [WizWin]::GetHandles()) {
        $r = [WizWin]::GetRect($h); $c = [WizWin]::GetClientSize($h)
        $title = [WizWin]::GetTitle($h)
        if (-not (Get-LabelFromTitle $title)) { $title = "$title (not launched by Wiz Launcher)" }
        [void]$script:LbWin.Items.Add(('{0}  -  game {1}x{2} at ({3}, {4}){5}' -f $title, $c[0], $c[1], $r[0], $r[1], $(if ([WizWin]::IsBorderless($h)) { ', borderless' } else { '' })))
    }
    if ($script:LbWin.Items.Count -eq 0) { [void]$script:LbWin.Items.Add('(no Wizard101 windows open)') }
}

function Update-GridInfo {
    if (-not $script:GridInfo) { return }
    $count = Get-GridCount
    $cells = @(Get-Cells $count)
    $c = $cells[0]
    $res = Get-BestResolution $c.W $c.H
    $cr = Get-GridSize $count
    $txt = 'Grid {0} x {1}: each tile is {2}x{3}. Auto-resolution will use {4}x{5}.' -f $cr[0], $cr[1], $c.W, $c.H, $res.W, $res.H
    if (-not $res.Fits) { $txt += ' Even that is too big for the tile, so windows will overlap - pick a smaller grid.' }
    elseif ($script:S.PackWindows -and ($c.W -gt $res.W -or $c.H -gt $res.H)) { $txt += ' Windows sit edge to edge; the spare space is at the screen edges.' }
    $script:GridInfo.Text = $txt
    $script:GridInfo.ForeColor = if ($res.Fits) { $script:Muted } else { $script:Bad }
}

function Save-MainWindowPosition {
    $f = $script:MainForm
    if ($f.WindowState -eq 'Normal') { $script:S.WindowPos = '{0},{1}' -f $f.Left, $f.Top; Save-Settings }
}
function Restore-MainWindowPosition {
    if ($script:S.WindowPos -notmatch '^(-?\d+),(-?\d+)$') { return }
    $pt = New-Object System.Drawing.Point([int]$Matches[1], [int]$Matches[2])
    $rc = New-Object System.Drawing.Rectangle($pt, $script:MainForm.Size)
    if ([System.Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.IntersectsWith($rc) }) { $script:MainForm.Location = $pt }
}

# ============================================================ start
try {
    # Hide the console window if one was opened for us
    $con = [WizWin]::GetConsoleWindow()
    if ($con -ne [IntPtr]::Zero) { [WizWin]::ShowWindow($con, 0) | Out-Null }

    # Only one copy at a time: two copies would overwrite each other's accounts and race for game windows.
    if (-not $Preview) {
        $script:Mutex = New-Object System.Threading.Mutex($false, 'Local\WizLauncher-single-instance')
        $owned = $false
        $waitMs = if ($Restarted) { 30000 } else { 0 }    # after an update the old copy is still closing
        try { $owned = $script:Mutex.WaitOne($waitMs) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { Show-Info 'Wiz Launcher is already open - look for it on the taskbar.'; return }
    }

    Import-Settings
    Start-LogFile
    Initialize-Ui
    if (-not (Initialize-Vault)) { return }
    $main = New-MainForm
    Update-AccountList
    [void]$main.ShowDialog()
} catch {
    Show-Error ("Wiz Launcher hit an error:`n`n{0}`n`nLine {1}" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
} finally {
    if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch { } }
}
