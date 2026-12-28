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

$AppVersion = '0.6.0'
$ErrorActionPreference = 'Stop'
$ScriptPath = $PSCommandPath
trap {
    Add-Type -AssemblyName System.Windows.Forms
    $more = ''
    $watched = $false
    try { ([System.Threading.EventWaitHandle]::OpenExisting('Local\WizLauncher-update-started')).Dispose(); $watched = $true } catch { }
    if ($Restarted -and $watched -and -not $script:UpdateSignalled) { $more = "`n`nThis version was just installed by an update. When you close this message, Wiz Launcher goes back to the previous version." }
    elseif ($env:APPDATA -and (Test-Path -LiteralPath "$env:APPDATA\WizLauncher\update\previous\WizLauncher.ps1")) { $more = "`n`nThe version you had before the last update is saved in %APPDATA%\WizLauncher\update\previous - copy its two files into the Wiz Launcher folder to go back." }
    [void][System.Windows.Forms.MessageBox]::Show(("Wiz Launcher could not start:`n`n{0}`n`nLine {1}{2}" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber, $more), 'Wiz Launcher', 'OK', 'Error')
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
$WizApiVersion = 7
$loaded = 'WizWin' -as [type]
if ($loaded -and $loaded::ApiVersion -ne $WizApiVersion) {
    throw 'Wiz Launcher was updated while this PowerShell window was open. Close this window and start Wiz Launcher again.'
}
if (-not $loaded) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public static class WizWin {
    public const int ApiVersion = 7;

    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeoutW(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeoutStr(IntPtr h, uint msg, IntPtr w, string l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeoutBuf(IntPtr h, uint msg, IntPtr w, StringBuilder l, uint flags, uint timeout, out IntPtr result);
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
    [DllImport("shell32.dll")] private static extern IntPtr SHAppBarMessage(uint msg, ref APPBARDATA data);

    [StructLayout(LayoutKind.Sequential)]
    private struct APPBARDATA { public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge; public RECT rc; public IntPtr lParam; }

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

    // Asks a window to close, the same as clicking its X. Doesn't wait and never forces it.
    public static void CloseWindow(IntPtr h) { PostMessageW(h, 0x0010, IntPtr.Zero, IntPtr.Zero); }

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

    // ---- Windows' own "automatically hide the taskbar" setting
    // The state is a set of flags: 1 = auto-hide, 2 = always on top.
    public static int GetTaskbarState() {
        APPBARDATA d = new APPBARDATA(); d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        return (int)SHAppBarMessage(4, ref d).ToInt64();         // ABM_GETSTATE
    }
    public static void SetTaskbarState(int state) {
        APPBARDATA d = new APPBARDATA(); d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        d.lParam = new IntPtr(state);
        SHAppBarMessage(10, ref d);                              // ABM_SETSTATE
    }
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
                    // a vault saved with fewer iterations gets fresh keys (current count) on its next save
                    if (iter >= Iterations) Remember(password, salt, iter, encKey, macKey); else Forget();
                    return Encoding.UTF8.GetString(plain);
                }
            }
        } catch (CryptographicException) { return null; }
        finally { Wipe(keys); Wipe(encKey); Wipe(macKey); Wipe(plain); }
    }
}

// Downloads for the Wiz Launcher update check. Runs on a background thread, because even the
// start of a web request (DNS, proxy detection, connecting) can take a long time and would
// freeze the window. Refuses anything bigger than maxBytes.
public static class WizNet {
    public static Task<string> DownloadAsync(string url, string accept, string userAgent, int timeoutMs, int maxBytes) {
        return Task.Factory.StartNew(() => Download(url, accept, userAgent, timeoutMs, maxBytes));
    }
    public static string Download(string url, string accept, string userAgent, int timeoutMs, int maxBytes) {
        WebRequest req = WebRequest.Create(url);
        req.Timeout = timeoutMs;
        HttpWebRequest h = req as HttpWebRequest;
        if (h != null) {
            h.ReadWriteTimeout = timeoutMs;
            h.UserAgent = userAgent;
            if (!string.IsNullOrEmpty(accept)) h.Accept = accept;
            h.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        }
        WebResponse resp;
        try { resp = req.GetResponse(); }
        catch (WebException e) {
            // close the error response (it would hold one of the few connections per server) but keep its code
            HttpWebResponse r = e.Response as HttpWebResponse;
            if (r == null) throw;
            int code = (int)r.StatusCode;
            r.Close();
            WebException x = new WebException("The server answered with error " + code + ".", e, WebExceptionStatus.ProtocolError, null);
            x.Data["Code"] = code;
            throw x;
        }
        using (resp)
        using (Stream s = resp.GetResponseStream())
        using (MemoryStream ms = new MemoryStream()) {
            byte[] buf = new byte[16384];
            int n;
            while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                ms.Write(buf, 0, n);
                if (ms.Length > maxBytes) throw new IOException("The download is much bigger than expected.");
            }
            string text = new UTF8Encoding(false).GetString(ms.ToArray());
            return text.Length > 0 && text[0] == '\uFEFF' ? text.Substring(1) : text;
        }
    }
}

// The small progress strip shown above the games while accounts launch. It never takes the
// keyboard focus, so it can't get in the way of a game (or of the login being typed).
public class WizStrip : System.Windows.Forms.Form {
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override System.Windows.Forms.CreateParams CreateParams {
        get {
            System.Windows.Forms.CreateParams p = base.CreateParams;
            p.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008;     // NOACTIVATE | TOOLWINDOW | TOPMOST
            return p;
        }
    }
}
'@ -ReferencedAssemblies 'System.Core', 'System.Windows.Forms', 'System.Drawing' -IgnoreWarnings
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
$Layouts            = @('Auto', '2x1', '1x2', '3x1', '1x3', '2x2', '3x2', '2x3', '4x2', '3x3', '4x3', '4x4')
$FallbackResolutions = @('800x600','1024x768','1152x864','1280x720','1280x800','1280x960','1280x1024','1366x768','1440x900','1600x900','1600x1200','1680x1050','1920x1080','2560x1440')
$RememberEntropy    = [Text.Encoding]::UTF8.GetBytes('WizLauncher-remember-v1')
# Where new versions of Wiz Launcher come from: the main branch on GitHub. A new version is
# published by raising $AppVersion (and adding a CHANGELOG.md section) and pushing to main.
# All files of one update are taken from the same commit, so they always belong together.
$AppUpdateRepo      = 'StopHoginIt/wiz-launcher'
$AppUpdatePage      = "https://github.com/$AppUpdateRepo"
$AppUpdateTimeoutMs = 20000       # "Check for Wiz Launcher update" button
$AppUpdateQuietMs   = 10000       # the check when Wiz Launcher opens
$AppUpdateMaxBytes  = 2097152     # nothing Wiz Launcher downloads is anywhere near this big
$AppEndMarker       = '# end of WizLauncher.ps1'    # last line of the script: proves a download is complete
$UpdateStartedEvent = 'Local\WizLauncher-update-started'   # a freshly updated copy sets this once it has started
# For testing only: WIZ_UPDATE_URL can point at another copy (https://, file:///, or http:// on this PC).
$AppUpdateTestUrl = $null
if ($env:WIZ_UPDATE_URL) {
    $t = [string]$env:WIZ_UPDATE_URL
    if (-not $t.EndsWith('/')) { $t += '/' }
    $tu = $null
    if ([Uri]::TryCreate($t, 'Absolute', [ref]$tu) -and ($tu.Scheme -eq 'https' -or $tu.Scheme -eq 'file' -or ($tu.Scheme -eq 'http' -and $tu.IsLoopback))) { $AppUpdateTestUrl = $t }
}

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
            # A failed swap can leave the old file under its .bak name only.
            if ([IO.File]::Exists($path)) {
                [IO.File]::Copy($path, "$path.bak", $true)
                [IO.File]::Copy($tmp, $path, $true)
                [IO.File]::Delete($tmp)
            } else { [IO.File]::Move($tmp, $path) }
        }
    } else {
        [IO.File]::Move($tmp, $path)
    }
}

# ============================================================ finding the game
# Join-Path stops with an error when the drive doesn't exist (an unplugged disk, an old Steam
# library), so game paths are put together with this instead. '' = not a usable path.
function Join-GamePath([string]$dir, [string]$name) {
    if (-not $dir) { return '' }
    try { return [IO.Path]::Combine($dir, $name) } catch { return '' }
}
function Test-WizBin([string]$dir) {
    return [bool]($dir -and [IO.File]::Exists((Join-GamePath $dir 'WizardGraphicalClient.exe')))
}

# Accepts the Bin folder or the Wizard101 folder above it. Returns the Bin folder or ''.
function Resolve-WizBin([string]$dir) {
    if (-not $dir) { return '' }
    $dir = $dir.Trim().Trim('"').TrimEnd('\')
    if (Test-WizBin $dir) { return $dir }
    $bin = Join-GamePath $dir 'Bin'
    if (Test-WizBin $bin) { return $bin }
    return ''
}

function Find-WizBin {
    $roots = New-Object System.Collections.ArrayList
    if ($env:ProgramData) { [void]$roots.Add((Join-GamePath $env:ProgramData 'KingsIsle Entertainment\Wizard101')) }
    # Steam: its own folder plus every library listed in libraryfolders.vdf
    $steamDirs = @()
    try { $steamDirs += (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath -replace '/', '\' } catch { }
    if (${env:ProgramFiles(x86)}) { $steamDirs += Join-GamePath ${env:ProgramFiles(x86)} 'Steam' }
    if ($env:ProgramFiles) { $steamDirs += Join-GamePath $env:ProgramFiles 'Steam' }
    foreach ($sd in ($steamDirs | Where-Object { $_ } | Select-Object -Unique)) {
        [void]$roots.Add((Join-GamePath $sd 'steamapps\common\Wizard101'))
        $vdf = Join-GamePath $sd 'steamapps\libraryfolders.vdf'
        if ([IO.File]::Exists($vdf)) {
            foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
                [void]$roots.Add((Join-GamePath ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps\common\Wizard101'))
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
    return Join-GamePath $script:S.BinPath $name
}
function Get-GameExe { Get-BinFile 'WizardGraphicalClient.exe' }
function Get-GameRoot { if ($script:S.BinPath) { [IO.Path]::GetDirectoryName($script:S.BinPath) } else { $null } }
function Test-SteamInstall { [bool]((Get-GameRoot) -match '\\steamapps\\') }

# ============================================================ settings
$script:Defaults = [ordered]@{
    BinPath            = ''
    LastBinPath        = ''        # the game folder from last time, when it can't be found now (unplugged drive)
    Layout             = 'Auto'
    Monitor            = ''        # device name, '' = main monitor
    Borderless         = $true
    CoverTaskbar       = $true
    HideTaskbar        = $false    # turn on Windows' own taskbar auto-hide while the game is open
    TaskbarBefore      = ''        # the taskbar state to put back; '' = Wiz Launcher hasn't changed it
    PackWindows        = $true     # windows edge to edge, spare space at the screen edges
    AutoResolution     = $true
    ArrangeAfterLaunch = $true
    LoginWaitSeconds   = 6
    KeyDelayMs         = 15
    Checked            = @()
    SavedLayout        = @{}
    Placed             = @{}       # accounts dragged to their own place, see Set-AccountPlace
    RememberKey        = ''
    ShortcutOffered    = $false
    CheckGameUpdates   = $true
    OfficialAutoLogin  = $true
    LaunchOnStart      = $false
    WindowPos          = ''        # "x,y" of the Wiz Launcher window, '' = centered
    CheckAppUpdates    = $true     # look for a newer Wiz Launcher when it opens
    SkippedAppVersion  = ''        # "No" to an update: don't ask again until a newer one
    JustUpdatedFrom    = ''        # set right before an update restart, shown once afterwards
    UpdateFailed       = ''        # a new version that didn't start, so the previous one was put back
}
$script:S = [ordered]@{}
foreach ($k in $script:Defaults.Keys) { $script:S[$k] = $script:Defaults[$k] }
$script:StartupNotes = New-Object System.Collections.ArrayList   # shown in the log once the window is up

# Reads a settings file. Returns $null when it's missing, damaged or stays locked by another program.
function Read-SettingsFile([string]$path) {
    for ($try = 1; $try -le 4; $try++) {
        if (-not [IO.File]::Exists($path)) { return $null }
        try { $text = [IO.File]::ReadAllText($path) }
        catch { Start-Sleep -Milliseconds 150; continue }
        try { $j = ConvertFrom-Json -InputObject $text } catch { return $null }
        if ($j -is [System.Management.Automation.PSCustomObject]) { return $j }
        return $null
    }
    return $null
}

function Import-Settings {
    $bak = "$SettingsPath.bak"
    if ([IO.File]::Exists($SettingsPath) -or [IO.File]::Exists($bak)) {
        $j = Read-SettingsFile $SettingsPath
        if (-not $j) {
            $had = [IO.File]::Exists($SettingsPath)
            if ($had -and -not $Preview) { try { [IO.File]::Copy($SettingsPath, "$SettingsPath.bad", $true) } catch { } }
            $j = Read-SettingsFile $bak
            if ($j) {
                # Put the good copy back now: the next save would turn the damaged file into the backup.
                if (-not $Preview) { try { [IO.File]::Copy($bak, $SettingsPath, $true) } catch { } }
                [void]$script:StartupNotes.Add('settings.json was missing or damaged, so the backup copy of your settings is being used.')
            } else {
                [void]$script:StartupNotes.Add('settings.json was damaged, so default settings are being used (the old file is saved as settings.json.bad).')
            }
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
                } elseif ($n -eq 'Placed') {
                    $h = @{}
                    if ($v) { foreach ($q in $v.PSObject.Properties) { if ([string]$q.Value -match '^\d{1,5},\d{1,5},[1-9]\d{0,4},[1-9]\d{0,4},\d{1,5},\d{1,5}$') { $h[$q.Name] = [string]$q.Value } } }
                    $script:S.Placed = $h
                } elseif ($n -eq 'Checked') {
                    $script:S.Checked = @($v | Where-Object { $_ } | ForEach-Object { [string]$_ })
                } elseif ($def -is [bool]) {
                    $script:S[$n] = if ($v -is [string]) { $v -match '^\s*(true|1|yes|on)\s*$' } else { [bool]$v }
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
    # The folder used before comes first, so a game on a drive that was unplugged is found again
    # once the drive is back.
    $saved = $script:S.BinPath
    $last = Resolve-WizBin $script:S.LastBinPath
    if ($last) { $script:S.BinPath = $last; $script:S.LastBinPath = '' }
    else {
        $script:S.BinPath = Resolve-WizBin $saved
        if (-not $script:S.BinPath) {
            if ($saved) {
                if (-not $script:S.LastBinPath) { $script:S.LastBinPath = $saved }
                [void]$script:StartupNotes.Add("Wizard101 isn't at $saved any more. If it's on a drive that isn't connected, connect it and open Wiz Launcher again.")
            }
            $script:S.BinPath = Find-WizBin
        }
    }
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

# $refreshBackup: also replace vault.dat.bak (after a password change or a deleted account,
# the backup would otherwise still open with the old password / still hold the old login).
function Save-Vault([bool]$refreshBackup = $false) {
    if ($Preview) { return }
    $list = @($script:Accounts | ForEach-Object { [ordered]@{ Label = $_.Label; Username = $_.Username; Password = $_.Password } })
    $json = if ($list.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject $list -Depth 3 -Compress }
    Write-FileAtomic $VaultPath ([WizVault]::Encrypt($json, $script:Master))
    if ($refreshBackup) { try { [IO.File]::Copy($VaultPath, "$VaultPath.bak", $true) } catch { } }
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
    # the backup copy would still hold the old key
    if (-not $Preview) {
        try { [IO.File]::Copy($SettingsPath, "$SettingsPath.bak", $true) } catch { }
        if (-not $on) { try { [IO.File]::Delete("$SettingsPath.bad") } catch { } }
    }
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
    $script:Warn     = [System.Drawing.Color]::FromArgb(138, 90, 0)
    $script:Gold     = [System.Drawing.Color]::FromArgb(255, 206, 84)
    $script:Lilac    = [System.Drawing.Color]::FromArgb(239, 234, 249)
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
# A text link that does something in the app
function Add-Link($parent, [string]$text, [int]$x, [int]$y) {
    $l = New-Object System.Windows.Forms.LinkLabel
    $l.Text = $text; $l.AutoSize = $true
    $l.Location = New-Object System.Drawing.Point((Px $x), (Px $y))
    $l.LinkColor = $script:Accent; $l.ActiveLinkColor = $script:AccentDk; $l.VisitedLinkColor = $script:Accent
    $l.BackColor = [System.Drawing.Color]::Transparent
    $parent.Controls.Add($l); return $l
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
# Tooltips don't wrap by themselves, so long ones are broken into lines of about 70 characters.
function Set-Tip($ctl, [string]$text) {
    $lines = New-Object System.Collections.ArrayList
    $line = ''
    foreach ($word in ($text -split ' ')) {
        if ($line -and ($line.Length + 1 + $word.Length) -gt 70) { [void]$lines.Add($line); $line = $word }
        elseif ($line) { $line += ' ' + $word } else { $line = $word }
    }
    if ($line) { [void]$lines.Add($line) }
    $script:Tips.SetToolTip($ctl, ($lines -join "`n"))
}

function Show-Info([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Information') }
function Show-Error([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'OK', 'Error') }
function Confirm-YesNo([string]$text, [bool]$defaultNo = $false) {
    $def = if ($defaultNo) { 'Button2' } else { 'Button1' }
    ([System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'YesNo', 'Question', $def)) -eq 'Yes'
}

function Read-YesNoCancel([string]$text) { [string][System.Windows.Forms.MessageBox]::Show($text, 'Wiz Launcher', 'YesNoCancel', 'Warning') }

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
# $aside: 'damaged' or 'forgotten' = there is an old vault. It's only moved out of the way after the
# new password has been chosen, so Cancel leaves everything as it was.
function New-Vault([string]$message, [string]$aside = '') {
    $r = Show-MasterDialog 'create' $message
    if (-not $r) { return $false }
    if ($aside) {
        $kept = Move-VaultAside $aside
        [void]$script:StartupNotes.Add("Started a new accounts file. The old one was kept in the data folder as $kept.")
    }
    $script:Master = $r.Password
    $script:Accounts.Clear()
    $imp = Import-OldLogins
    Save-Vault $true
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

# vault.dat is gone (deleted, or quarantined by antivirus) but its backup is still there: offer it
# instead of treating this as a first run, which would overwrite the backup.
# Returns $false when Wiz Launcher should close without changing anything.
function Restore-MissingVault {
    $bak = "$VaultPath.bak"
    if (-not [IO.File]::Exists($bak) -or -not [WizVault]::IsWellFormed([IO.File]::ReadAllText($bak))) { return $true }
    $when = (Get-Item -LiteralPath $bak).LastWriteTime
    $a = Read-YesNoCancel ("Your saved accounts file (vault.dat) is missing, but there is a backup copy from {0:g}.`n`nYes: use the backup. Changes made after that will be missing.`nNo: start over with a new master password. The backup is kept in the data folder.`nCancel: close Wiz Launcher without changing anything." -f $when)
    if ($a -eq 'Yes') { [IO.File]::Copy($bak, $VaultPath); return $true }
    if ($a -ne 'No') { return $false }
    [IO.File]::Move($bak, ('{0}.old-{1:yyyyMMdd-HHmmss}' -f $VaultPath, (Get-Date)))
    return $true
}

function Initialize-Vault {
    if ($Preview) {
        foreach ($n in 'Main', 'Alt 1', 'Alt 2', 'Alt 3') { [void]$script:Accounts.Add([pscustomobject]@{ Label = $n; Username = 'demo'; Password = 'demo' }) }
        $script:S.Checked = @('Main', 'Alt 1', 'Alt 2', 'Alt 3')
        return $true
    }
    if (-not [IO.File]::Exists($VaultPath) -and -not (Restore-MissingVault)) { return $false }
    if (-not [IO.File]::Exists($VaultPath)) {
        return (New-Vault 'Choose a master password. It protects your saved Wizard101 logins. If you forget it they can''t be recovered and you''ll need to add your accounts again.')
    }

    # A damaged vault (half-written, emptied by another program): offer the backup copy, or start over.
    if (-not [WizVault]::IsWellFormed([IO.File]::ReadAllText($VaultPath))) {
        $bak = "$VaultPath.bak"
        if ([IO.File]::Exists($bak) -and [WizVault]::IsWellFormed([IO.File]::ReadAllText($bak))) {
            $when = (Get-Item -LiteralPath $bak).LastWriteTime
            if (Confirm-YesNo ("Your saved accounts file (vault.dat) is damaged.`n`nUse the backup copy from {0:g}? Changes made after that will be missing.`n`nChoose No to close Wiz Launcher without changing anything." -f $when)) {
                Move-VaultAside 'damaged' $true | Out-Null
                [IO.File]::Copy($bak, $VaultPath)
            } else { return $false }
        } else {
            if (-not (Confirm-YesNo "Your saved accounts file (vault.dat) is damaged and there is no backup.`n`nStart over with a new master password? The damaged file is kept in the data folder.`n`nChoose No to close Wiz Launcher without changing anything." $true)) { return $false }
            return (New-Vault 'Choose a new master password. The damaged file is kept in the data folder.' 'damaged')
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
                if (New-Vault 'Choose a new master password. Your old accounts file is kept in the data folder. Cancel goes back without changing anything.' 'forgotten') { return $true }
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

# The four values Wiz Launcher sets, with the pattern that finds each one. The window position is
# only in config.xml.
function Get-VideoPatterns([string]$file) {
    $p = [ordered]@{
        Resolution   = '(<Resolution TYPE="STR">)([^<]*)(</Resolution>)'
        IsFullscreen = '(<IsFullscreen TYPE="INT">)(-?\d+)(</IsFullscreen>)'
    }
    if ($file -eq 'config.xml') {
        $p.WindowedX = '(<WindowedX TYPE="INT">)(-?\d+)(</WindowedX>)'
        $p.WindowedY = '(<WindowedY TYPE="INT">)(-?\d+)(</WindowedY>)'
    }
    return $p
}

# Changes those values in one settings file and leaves everything else in it alone. Keeps the
# file's encoding and swaps the new file in whole. Returns the names that aren't in the file.
function Edit-VideoFile([string]$path, $values) {
    $missing = @()
    $bytes = [IO.File]::ReadAllBytes($path)
    $enc = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { New-Object System.Text.UTF8Encoding($true) }
           elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { New-Object System.Text.UnicodeEncoding($false, $true) }
           else { New-Object System.Text.UTF8Encoding($false) }
    $t = [IO.File]::ReadAllText($path)
    $patterns = Get-VideoPatterns (Split-Path -Leaf $path)
    foreach ($k in $patterns.Keys) {
        if (-not $values.Contains($k)) { continue }
        if (-not [regex]::IsMatch($t, $patterns[$k])) { $missing += $k; continue }
        $t = [regex]::Replace($t, $patterns[$k], ('${1}' + ([string]$values[$k]).Replace('$', '$$') + '${3}'))
    }
    $tmp = "$path.wiztmp"
    [IO.File]::WriteAllText($tmp, $t, $enc)
    # ([NullString] because PowerShell turns a plain $null into '', which File.Replace refuses)
    try { [IO.File]::Replace($tmp, $path, [NullString]::Value) } catch { [IO.File]::Copy($tmp, $path, $true); [IO.File]::Delete($tmp) }
    return $missing
}

# Writes resolution, windowed mode and window position into config.xml / preferences.xml.
# Returns the names of settings that weren't found (so the log can say so instead of claiming success).
function Set-GameVideo([int]$w, [int]$h, [int]$x, [int]$y) {
    Backup-GameSettings
    $missing = @()
    foreach ($n in $GameSettingFiles) {
        $path = Get-BinFile $n
        if (-not $path -or -not [IO.File]::Exists($path)) { continue }
        $m = @(Edit-VideoFile $path ([ordered]@{ Resolution = "${w}x${h}"; IsFullscreen = '0'; WindowedX = [string]$x; WindowedY = [string]$y }))
        if ($n -eq 'config.xml') { $missing += $m }
    }
    return $missing
}

# Puts back only the video values from the backup; other game options stay as they are now.
function Restore-GameSettings {
    $done = 0
    foreach ($n in $GameSettingFiles) {
        $src = Join-Path $BackupDir $n
        $dst = Get-BinFile $n
        if (-not $dst -or -not [IO.File]::Exists($src) -or -not [IO.File]::Exists($dst)) { continue }
        $old = [IO.File]::ReadAllText($src)
        $values = [ordered]@{}
        $patterns = Get-VideoPatterns $n
        foreach ($k in $patterns.Keys) {
            $m = [regex]::Match($old, $patterns[$k])
            if ($m.Success) { $values[$k] = $m.Groups[2].Value }
        }
        if ($values.Count -eq 0) { continue }
        [void](Edit-VideoFile $dst $values)
        $done++
    }
    return $done
}

# ============================================================ grid / windows
function Get-TargetScreen {
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { if ($s.DeviceName -eq $script:S.Monitor) { return $s } }
    return [System.Windows.Forms.Screen]::PrimaryScreen
}

# The screen area the grid fills.
function Get-GridArea {
    $scr = Get-TargetScreen
    if ($script:S.CoverTaskbar) { $scr.Bounds } else { $scr.WorkingArea }
}

# Columns x rows. Auto picks, among grids with no empty row or column, one where the windows fit
# their tiles at the biggest game resolution (so a portrait screen gets rows, an ultrawide gets
# columns); if none fits, the most square grid.
function Get-GridSize([int]$count) {
    if ($script:S.Layout -match '^([1-9])x([1-9])$') { return @([int]$Matches[1], [int]$Matches[2]) }
    $n = [math]::Max(1, $count)
    $cols = [int][math]::Ceiling([math]::Sqrt($n))
    $best = @($cols, [int][math]::Ceiling($n / $cols))
    if ($n -eq 1) { return $best }
    $area = Get-GridArea
    $bestArea = -1
    $def = Get-BestResolution ([int][math]::Floor($area.Width / $best[0])) ([int][math]::Floor($area.Height / $best[1]))
    if ($def.Fits) { $bestArea = $def.W * $def.H }       # another grid has to give bigger windows to win
    for ($c = 1; $c -le $n; $c++) {
        $r = [int][math]::Ceiling($n / $c)
        if ($c * $r - $n -ge [math]::Min($c, $r)) { continue }          # an empty row or column
        $res = Get-BestResolution ([int][math]::Floor($area.Width / $c)) ([int][math]::Floor($area.Height / $r))
        if (-not $res.Fits) { continue }
        $a = $res.W * $res.H
        if ($a -gt $bestArea) { $bestArea = $a; $best = @($c, $r) }
    }
    return $best
}

# How many tiles the grid needs: every saved account keeps its own tile (the order on the
# Accounts tab), and windows that aren't accounts (Quick Launch) need room too.
function Get-GridCount([int]$extra = 0) {
    $open = @([WizWin]::GetHandles()).Count
    return [math]::Max($script:Accounts.Count, $open + $extra)
}

# Window positions along one axis. $tile = tile length, $slot = window length (with its frame).
#  - window fits its tile, packed: one block, edge to edge, centered in [$cStart, $cStart+$cLen]
#    (clamped to the area);
#  - window fits, not packed: each window gets its whole tile (Place centers it there);
#  - window bigger than its tile: spread evenly so every window stays on the screen (they overlap).
function Get-AxisSlots([int]$start, [int]$len, [int]$n, [int]$tile, [int]$slot, [bool]$pack, [int]$cStart, [int]$cLen) {
    $pos = New-Object 'int[]' $n
    if ($slot -le $tile) {
        if (-not $pack) { for ($i = 0; $i -lt $n; $i++) { $pos[$i] = $start + $i * $tile }; return @{ Pos = $pos; Size = $tile } }
        $block = $n * $slot
        $o = $cStart + [int][math]::Floor(($cLen - $block) / 2)
        $o = [math]::Max($start, [math]::Min($o, $start + $len - $block))
        for ($i = 0; $i -lt $n; $i++) { $pos[$i] = $o + $i * $slot }
        return @{ Pos = $pos; Size = $slot }
    }
    $step = if ($n -gt 1) { [math]::Max(0, [int][math]::Floor(($len - $slot) / ($n - 1))) } else { 0 }
    $o = if ($n -eq 1) { $start + [math]::Max(0, [int][math]::Floor(($len - $slot) / 2)) } else { $start }
    for ($i = 0; $i -lt $n; $i++) { $pos[$i] = $o + $i * $step }
    return @{ Pos = $pos; Size = $slot }
}

# The grid tiles. X/Y/W/H is the whole tile (used to choose the game resolution); PX/PY/PW/PH is
# where the window goes. The game only runs at fixed resolutions, so a window is usually a bit
# smaller than its tile. With "keep windows together" the windows sit edge to edge and the spare
# space goes to the screen edges; otherwise each window is centered in its own tile.
# $size = @(w, h) of the windows (frame included) when they're already open; otherwise the size
# they will get from auto-resolution.
function Get-Cells([int]$count = -1, $size = $null) {
    if ($count -lt 0) { $count = Get-GridCount }
    $scr = Get-TargetScreen
    $area = Get-GridArea
    $cr = Get-GridSize $count
    $cols = $cr[0]; $rows = $cr[1]
    $w = [int][math]::Floor($area.Width / $cols)
    $h = [int][math]::Floor($area.Height / $rows)
    if ($size) { $slotW = [int]$size[0]; $slotH = [int]$size[1] }
    else {
        $res = Get-BestResolution $w $h
        $slotW = $res.W; $slotH = $res.H
        if (-not $script:S.Borderless) { $slotW += (Px 16); $slotH += (Px 39) }
    }
    $pack = [bool]$script:S.PackWindows
    # Packed windows are centered between the taskbar and the top of the screen when they fit there.
    $work = $scr.WorkingArea
    $xs = Get-AxisSlots $area.X $area.Width $cols $w $slotW $pack $area.X $area.Width
    $ys = Get-AxisSlots $area.Y $area.Height $rows $h $slotH $pack $work.Y $work.Height
    $cells = @()
    for ($r = 0; $r -lt $rows; $r++) {
        for ($c = 0; $c -lt $cols; $c++) {
            $cells += [pscustomobject]@{
                X = $area.X + $c * $w; Y = $area.Y + $r * $h; W = $w; H = $h
                PX = $xs.Pos[$c]; PY = $ys.Pos[$r]; PW = $xs.Size; PH = $ys.Size
                SW = $slotW; SH = $slotH          # the window itself
                Cols = $cols; Rows = $rows; Overlap = ($slotW -gt $w -or $slotH -gt $h)
            }
        }
    }
    return $cells
}

# ---- accounts dragged to their own place in the picture on the Windows tab
# Keeps a window of $w x $h inside the area the grid may use.
function Limit-ToGridArea([int]$x, [int]$y, [int]$w, [int]$h) {
    $a = Get-GridArea
    return @([math]::Max($a.X, [math]::Min($x, $a.X + $a.Width - $w)), [math]::Max($a.Y, [math]::Min($y, $a.Y + $a.Height - $h)))
}
# Where this account's window goes: its own place if it was dragged somewhere, otherwise $cell (its
# tile). $size = the window's real size when it's open. The place is scaled when the screen has
# another size than when it was chosen.
function Get-PlacedCell([string]$label, $cell, $size = $null) {
    if (-not $script:S.Placed.ContainsKey($label)) { return $cell }
    $p = @($script:S.Placed[$label] -split ',' | ForEach-Object { [double]$_ })
    $c = $cell.PSObject.Copy()
    if ($size) { $c.SW = [int]$size[0]; $c.SH = [int]$size[1] }
    $b = (Get-TargetScreen).Bounds
    $kx = $b.Width / $p[2]; $ky = $b.Height / $p[3]
    $x = $b.X + $(if ($p[4]) { [int](($p[0] + $p[4]) * $kx) - $c.SW } else { [int]($p[0] * $kx) })
    $y = $b.Y + $(if ($p[5]) { [int](($p[1] + $p[5]) * $ky) - $c.SH } else { [int]($p[1] * $ky) })
    $xy = Limit-ToGridArea $x $y $c.SW $c.SH
    $c.PX = $xy[0]; $c.PY = $xy[1]; $c.PW = 0; $c.PH = 0      # (no size: the window starts exactly there)
    return $c
}
# Saved as "x,y,screen width,screen height,w,h". w and h are the window's size if it was put against
# the right or bottom edge, so it stays against that edge at another game resolution; otherwise 0.
function Set-AccountPlace([string]$label, [int]$x, [int]$y, [int]$w, [int]$h) {
    $b = (Get-TargetScreen).Bounds; $a = Get-GridArea; $wa = (Get-TargetScreen).WorkingArea
    $right = $x -ne $a.X -and @(($a.X + $a.Width), ($wa.X + $wa.Width)) -contains ($x + $w)
    $bottom = $y -ne $a.Y -and @(($a.Y + $a.Height), ($wa.Y + $wa.Height)) -contains ($y + $h)
    $new = @{}
    foreach ($e in $script:S.Placed.GetEnumerator()) { $new[$e.Key] = $e.Value }
    $new[$label] = '{0},{1},{2},{3},{4},{5}' -f ($x - $b.X), ($y - $b.Y), $b.Width, $b.Height, $(if ($right) { $w } else { 0 }), $(if ($bottom) { $h } else { 0 })
    $script:S.Placed = $new
}
function Get-PlacedCount { @($script:Accounts | Where-Object { $script:S.Placed.ContainsKey($_.Label) }).Count }

# Where every open window belongs right now: handle -> "x,y,w,h"
function Get-WindowPlan {
    $plan = @{}
    foreach ($p in (Get-WindowSlots -1 $true).Pairs) { $plan[$p.Handle.ToInt64()] = '{0},{1},{2},{3}' -f $p.Cell.PX, $p.Cell.PY, $p.Cell.PW, $p.Cell.PH }
    return $plan
}
# Moves the open windows of these accounts to where the picture shows them, and any other window that
# got another tile since $before (a Get-WindowPlan). Minimized ones stay minimized.
function Move-PlacedWindows([string[]]$labels, $before) {
    $plan = Get-WindowPlan
    foreach ($k in $plan.Keys) {
        $h = [IntPtr]$k
        if ([WizWin]::IsIconic($h) -or ($plan[$k] -eq $before[$k] -and $labels -notcontains (Get-WindowLabel $h))) { continue }
        $c = @($plan[$k] -split ',')
        [WizWin]::Place($h, [int]$c[0], [int]$c[1], [int]$c[2], [int]$c[3], [bool]$script:S.Borderless)
    }
}

# How much a $w x $h window at $x, $y and the window $o cover each other: 0 to 1, where 1 = the
# smaller one lies completely over or under the other.
function Get-Coverage([int]$x, [int]$y, [int]$w, [int]$h, $o) {
    $cw = [math]::Min($x + $w, $o.X + $o.W) - [math]::Max($x, $o.X)
    $ch = [math]::Min($y + $h, $o.Y + $o.H) - [math]::Max($y, $o.Y)
    if ($cw -le 0 -or $ch -le 0) { return 0 }
    return $cw * $ch / [math]::Min($w * $h, $o.W * $o.H)
}
# The window in a cell as a picture item. $size = its real size when it's open.
function New-PictureItem([string]$label, [string]$name, $c, $size, [bool]$isOpen, [bool]$overlap) {
    $w = $c.SW; $h = $c.SH
    if ($size) { $w = [int]$size[0]; $h = [int]$size[1] }
    [pscustomobject]@{
        Label = $label; Name = $name; Open = $isOpen; Overlap = $overlap; W = $w; H = $h
        X = $c.PX + [math]::Max(0, [int][math]::Floor(($c.PW - $w) / 2)); Y = $c.PY + [math]::Max(0, [int][math]::Floor(($c.PH - $h) / 2))
    }
}
# Marks the tiles that are mostly covered by a window with its own place, so no other window is put there.
function Add-CoveredTiles($taken, $cells, $placed) {
    for ($s = 0; $s -lt $cells.Count; $s++) {
        if ($taken.ContainsKey($s)) { continue }
        $t = New-PictureItem '' '' $cells[$s] $null $false $false
        foreach ($c in $placed) {
            if ((Get-Coverage $t.X $t.Y $t.W $t.H @{ X = $c.PX; Y = $c.PY; W = $c.SW; H = $c.SH }) -ge 0.5) { $taken[$s] = 'covered'; break }
        }
    }
}

# What the picture shows, bottom to top: one window per tile, then the accounts with their own place.
# Open windows are where Arrange puts them, at their real size; the others at the size they will get.
function Get-PictureItems {
    $cells = @(Get-Cells (Get-GridCount))
    $m = Get-WindowSlots -1 $true
    $tiles = @{}; $own = @(); $open = @{}
    foreach ($p in $m.Pairs) {
        $label = Get-WindowLabel $p.Handle
        if (-not $label -or (Get-AccountIndex $label) -lt 0 -or $open.ContainsKey($label)) { continue }
        $open[$label] = $true
        $size = Get-OpenWindowSize @($p.Handle)
        if ($p.Slot -lt 0) { $own += New-PictureItem $label $label $p.Cell $size $true $false }
        elseif (-not $tiles.ContainsKey($p.Slot)) { $tiles[$p.Slot] = New-PictureItem $label "$($p.Slot + 1)  $label" $p.Cell $size $true $p.Cell.Overlap }
    }
    for ($i = 0; $i -lt $script:Accounts.Count; $i++) {
        $label = $script:Accounts[$i].Label
        if ($open.ContainsKey($label)) { continue }
        $slot = $i % $cells.Count
        if ($script:S.Placed.ContainsKey($label)) { $own += New-PictureItem $label $label (Get-PlacedCell $label $cells[$slot]) $null $false $false }
        elseif (-not $tiles.ContainsKey($slot)) { $tiles[$slot] = New-PictureItem $label "$($slot + 1)  $label" $cells[$slot] $null $false $cells[$slot].Overlap }
    }
    $items = @()
    for ($s = 0; $s -lt $cells.Count; $s++) {
        if ($tiles.ContainsKey($s)) { $items += $tiles[$s] }
        elseif (-not $own.Count) { $items += New-PictureItem '' "$($s + 1)" $cells[$s] $null $false $cells[$s].Overlap }
        # (otherwise its account moved away: show the free space)
    }
    # the one dropped last stays on top, like it was while dragging
    $own = @($own | Sort-Object { if ($_.Label -eq $script:LastDropped) { 2 } elseif ($_.Open) { 1 } else { 0 } }, Label)
    return @($items) + @($own)
}

# The nearest line within $tol for a window edge along one axis.
function Get-SnappedAxis([int]$pos, [int]$len, $lines, [int]$tol) {
    $best = $pos; $dist = $tol + 1
    foreach ($l in $lines) {
        foreach ($p in @([int]$l, [int]($l - $len))) {       # its near edge or its far edge on the line
            $d = [math]::Abs($p - $pos)
            if ($d -lt $dist) { $dist = $d; $best = $p }
        }
    }
    return $best
}
function Get-SnappedPlace([int]$x, [int]$y, [int]$w, [int]$h, $others, [int]$tol) {
    $a = Get-GridArea; $wa = (Get-TargetScreen).WorkingArea
    $xl = @($a.X, ($a.X + [int]($a.Width / 2)), ($a.X + $a.Width), $wa.X, ($wa.X + $wa.Width))
    $yl = @($a.Y, ($a.Y + [int]($a.Height / 2)), ($a.Y + $a.Height), $wa.Y, ($wa.Y + $wa.Height))
    foreach ($o in $others) { $xl += $o.X, ($o.X + $o.W); $yl += $o.Y, ($o.Y + $o.H) }
    return @(Limit-ToGridArea (Get-SnappedAxis $x $w $xl $tol) (Get-SnappedAxis $y $h $yl $tol) $w $h)
}
# The account the dragged window is dropped on: it has to cover most of it, so windows can still
# be put close together or overlap a little.
function Get-SwapTarget([int]$x, [int]$y, [int]$w, [int]$h, $others) {
    $best = $null; $most = 0.7
    foreach ($o in $others) {
        if (-not $o.Label) { continue }
        $k = Get-Coverage $x $y $w $h $o
        if ($k -ge $most) { $most = $k; $best = $o }
    }
    return $best
}
# Forgets an account's own place when that is simply its tile.
function Clear-PlaceOnTile([string]$label) {
    $find = { @(Get-PictureItems | Where-Object { $_.Label -eq $label })[0] }
    $now = & $find
    $all = $script:S.Placed
    $script:S.Placed = @{}
    foreach ($e in $all.GetEnumerator()) { if ($e.Key -ne $label) { $script:S.Placed[$e.Key] = $e.Value } }
    $tile = & $find
    if (-not $tile -or $now.X -ne $tile.X -or $now.Y -ne $tile.Y) { $script:S.Placed = $all }
}
# Drops an account's window at $x, $y, or swaps it with the account that is already there.
function Complete-Drop($item, [int]$x, [int]$y, $target) {
    $moved = @($item.Label)
    $before = Get-WindowPlan
    if ($target) {
        # The other account's exact place, except along a screen edge the window was snapped to.
        $a = Get-GridArea
        if ($x -ne $a.X -and $x + $item.W -ne $a.X + $a.Width) { $x = $target.X }
        if ($y -ne $a.Y -and $y + $item.H -ne $a.Y + $a.Height) { $y = $target.Y }
        Set-AccountPlace $target.Label $item.X $item.Y $target.W $target.H
        $moved += $target.Label
    } elseif ($x -eq $item.X -and $y -eq $item.Y) { return }
    Set-AccountPlace $item.Label $x $y $item.W $item.H
    foreach ($l in $moved) { Clear-PlaceOnTile $l }
    $script:LastDropped = $item.Label
    Save-Settings
    Move-PlacedWindows $moved $before
}

function Get-LabelFromTitle([string]$title) {
    if ($title -and $title.StartsWith($TitlePrefix)) { return $title.Substring($TitlePrefix.Length) }
    return $null
}
# Which account a game window belongs to: its title, or (when the title couldn't be set yet, because
# the game was still loading) the process Wiz Launcher started for that account.
$script:PidLabels = @{}
$script:LoginState = @{}       # account -> 'sent' or 'unfinished', for windows opened by this copy
function Get-WindowLabel([IntPtr]$h) {
    $l = Get-LabelFromTitle ([WizWin]::GetTitle($h))
    if ($l) { return $l }
    return $script:PidLabels[[WizWin]::GetPid($h)]
}
function Set-WindowLabel([IntPtr]$h, [string]$label) {
    $script:PidLabels[[WizWin]::GetPid($h)] = $label
    [WizWin]::SetTitle($h, $TitlePrefix + $label) | Out-Null
}
function Get-AccountIndex([string]$label) {
    for ($i = 0; $i -lt $script:Accounts.Count; $i++) { if ($script:Accounts[$i].Label -eq $label) { return $i } }
    return -1
}
function Get-OpenLabels { @([WizWin]::GetHandles() | ForEach-Object { Get-WindowLabel $_ } | Where-Object { $_ }) }

function Get-FreeSlot($taken, [int]$cellCount) {
    for ($s = 0; $s -lt $cellCount; $s++) { if (-not $taken.ContainsKey($s)) { return $s } }
    return -1
}

# Every open game window paired with where it goes: accounts that were dragged somewhere have their
# own place, the others keep their own cell, other windows
# take free cells, and if there are more windows than cells the extras share cells (none are skipped).
function Get-WindowSlots([int]$count = -1, [bool]$measure = $false) {
    $handles = @([WizWin]::GetHandles())
    $size = if ($measure) { Get-OpenWindowSize $handles } else { $null }
    $cells = @(Get-Cells $count $size)
    $taken = @{}
    $rest = @()
    # In account order, then by window handle. (Windows lists windows front to back, so going by that
    # would swap two accounts that share a tile whenever another window was clicked.)
    $order = @($handles | ForEach-Object {
        $i = Get-AccountIndex (Get-WindowLabel $_)
        [pscustomobject]@{ H = $_; I = $i; Sort = $(if ($i -ge 0) { $i } else { [int]::MaxValue }); N = $_.ToInt64() }
    } | Sort-Object Sort, N)
    $pairs = New-Object System.Collections.ArrayList
    $own = @{}
    foreach ($o in $order) {
        if ($o.I -ge 0) {
            $label = $script:Accounts[$o.I].Label
            if ($script:S.Placed.ContainsKey($label) -and -not $own.ContainsKey($label)) {
                $own[$label] = $true
                [void]$pairs.Add(@{ Handle = $o.H; Slot = -1; Cell = (Get-PlacedCell $label $cells[$o.I % $cells.Count] (Get-OpenWindowSize @($o.H))) })
                continue
            }
            $slot = $o.I % $cells.Count
            if (-not $taken.ContainsKey($slot)) { $taken[$slot] = $o.H; continue }
        }
        $rest += $o.H
    }
    $placed = @($pairs | ForEach-Object { $_.Cell })
    foreach ($k in $taken.Keys) { [void]$pairs.Add(@{ Handle = $taken[$k]; Slot = $k; Cell = $cells[$k] }) }
    if ($placed.Count) { Add-CoveredTiles $taken $cells $placed }
    $k = 0
    foreach ($h in $rest) {
        $slot = Get-FreeSlot $taken $cells.Count
        if ($slot -lt 0) { $slot = $k % $cells.Count; $k++ } else { $taken[$slot] = $h }
        [void]$pairs.Add(@{ Handle = $h; Slot = $slot; Cell = $cells[$slot] })
    }
    return @{ Cells = $cells; Pairs = $pairs; Taken = $taken; Tiled = $pairs.Count - $own.Count }
}

# The size (frame included) the open game windows will have once placed: the biggest of them,
# measured, so windows that aren't at the auto-resolution size don't overlap or leave gaps.
function Get-OpenWindowSize($handles) {
    $mw = 0; $mh = 0
    foreach ($h in $handles) {
        if ([WizWin]::IsIconic($h)) { continue }
        $cs = [WizWin]::GetClientSize($h)
        if ($cs[0] -le 0 -or $cs[1] -le 0) { continue }
        if ($script:S.Borderless) { $ww = $cs[0]; $wh = $cs[1] }
        elseif ([WizWin]::IsBorderless($h)) { $ww = $cs[0] + (Px 16); $wh = $cs[1] + (Px 39) }
        else { $r = [WizWin]::GetRect($h); $ww = $r[2]; $wh = $r[3] }
        $mw = [math]::Max($mw, $ww); $mh = [math]::Max($mh, $wh)
    }
    if ($mw -le 0) { return $null }
    return @($mw, $mh)
}

function Invoke-Arrange([int]$count = -1) {
    $m = Get-WindowSlots $count $true
    if ($m.Cells.Count -and $m.Cells[0].Overlap -and $m.Tiled -gt 1) {
        $msg = 'The game windows are bigger than their tiles, so they overlap a little (all stay on the screen).'
        if (-not $script:OverlapNoted) { Write-Log $msg; $script:OverlapNoted = $true }
    }
    foreach ($p in $m.Pairs) {
        $c = $p.Cell
        $unmeasured = $p.Slot -lt 0 -and [WizWin]::IsIconic($p.Handle)
        [WizWin]::Place($p.Handle, $c.PX, $c.PY, $c.PW, $c.PH, [bool]$script:S.Borderless)
        if ($unmeasured) {       # it was minimized: now its size is known, so keep all of it on the screen
            $c = Get-PlacedCell (Get-WindowLabel $p.Handle) $c (Get-OpenWindowSize @($p.Handle))
            [WizWin]::Place($p.Handle, $c.PX, $c.PY, $c.PW, $c.PH, [bool]$script:S.Borderless)
        }
    }
    if ($m.Tiled -gt $m.Cells.Count) { Write-Log "There are $($m.Tiled) game windows but only $($m.Cells.Count) tiles, so some share a tile. Pick a bigger grid on the Windows tab." }
    return $m.Pairs.Count
}

function Save-WindowLayout {
    # Accounts that aren't open keep the position they had.
    $saved = @{}
    foreach ($e in $script:S.SavedLayout.GetEnumerator()) { $saved[$e.Key] = $e.Value }
    $n = 0; $skipped = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-WindowLabel $h
        if (-not $label -or [WizWin]::IsIconic($h)) { $skipped++; continue }
        $r = [WizWin]::GetRect($h)
        $saved[$label] = @($r[0], $r[1], $r[2], $r[3], [int][WizWin]::IsBorderless($h)) -join ','
        $n++
    }
    if ($n -gt 0) { $script:S.SavedLayout = $saved; Save-Settings }
    return @{ Saved = $n; Skipped = $skipped }
}

function Restore-WindowLayout {
    $n = 0
    foreach ($h in [WizWin]::GetHandles()) {
        $label = Get-WindowLabel $h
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

# ============================================================ hide the taskbar while playing
# Uses Windows' own "automatically hide the taskbar" setting, so moving the mouse to the edge of the
# screen still brings it up. The state from before is saved to settings.json first, so it's put back
# the next time Wiz Launcher opens if it couldn't do that itself (a crash, a power cut).
$script:TaskbarDone = $false       # already handled for the games that are open now
# Returns $true when it changed something.
function Start-TaskbarHide {
    if ($Preview -or -not $script:S.HideTaskbar -or $script:TaskbarDone) { return }
    $script:TaskbarDone = $true
    if ($script:S.TaskbarBefore) { return }                    # still hidden from before
    $now = [WizWin]::GetTaskbarState()
    if ($now -band 1) { return }                               # auto-hide is already on: nothing to change or put back
    $script:S.TaskbarBefore = [string]$now
    Save-Settings
    [WizWin]::SetTaskbarState($now -bor 1)
    return $true
}
function Stop-TaskbarHide {
    $script:TaskbarDone = $false
    if ($Preview -or -not $script:S.TaskbarBefore) { return }
    $old = 0
    if (-not [int]::TryParse($script:S.TaskbarBefore, [ref]$old)) { $old = 2 }
    [WizWin]::SetTaskbarState($old)
    $script:S.TaskbarBefore = ''
    Save-Settings
}
# Runs every few seconds: hides the taskbar when a game is open, puts it back when the last one closes.
function Update-TaskbarHide {
    if ($Preview -or $script:Busy) { return }
    if ($script:S.HideTaskbar -and @([WizWin]::GetHandles()).Count -gt 0) { [void](Start-TaskbarHide) }
    elseif ($script:TaskbarDone -or $script:S.TaskbarBefore) { Stop-TaskbarHide }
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
function Invoke-OfficialLogin($acct, [int]$waitSec = $OfficialLoginSec) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $dlg = [IntPtr]::Zero
    while ($sw.Elapsed.TotalSeconds -lt $waitSec) {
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
        return (Confirm-YesNo "Wizard101 has an update that Steam hasn't installed yet.`n`nLaunch anyway?`n`nYes: launch now (the game may refuse to log in until it's updated).`nNo: stop here. Open Steam, let it update Wizard101, then press Launch again." $true)
    }
    $exe = Join-GamePath (Get-GameRoot) 'Wizard101.exe'
    if (-not [IO.File]::Exists($exe)) { Write-Log "Could not find Wizard101.exe to install the update."; return $false }

    # The update can't install while the game is running.
    while (@([WizWin]::GetHandles()).Count -gt 0) {
        Write-Log 'An update is ready, but Wizard101 windows are open.'
        $r = [System.Windows.Forms.MessageBox]::Show("Wizard101 needs an update, and it can't install while the game is running.`n`nClose all Wizard101 windows, then click Retry to update and carry on launching.", 'Wiz Launcher', 'RetryCancel', 'Information')
        if ($r -ne 'Retry') { return $false }
    }

    $target = Get-RevisionNumber $latest
    $wasOpen = (Get-OfficialLauncherProcesses).Count -gt 0
    if (-not $wasOpen) {
        Write-Log 'Opening the official Wizard101 launcher to install the update...'
        try { Start-Process -FilePath $exe -WorkingDirectory (Get-GameRoot) | Out-Null }
        catch { Write-Log "Could not open the official launcher: $($_.Exception.Message)"; return $false }
    } else {
        Write-Log 'The official Wizard101 launcher is already open; waiting for it to finish the update...'
    }
    $loggedIn = $false
    # If it was already open it's usually logged in already, so only look briefly for its login box.
    if ($acct -and $script:S.OfficialAutoLogin) { $loggedIn = Invoke-OfficialLogin $acct $(if ($wasOpen) { 3 } else { $OfficialLoginSec }) }
    if (-not $loggedIn -and -not $wasOpen) { Write-Log 'Log in there with any account. Wiz Launcher carries on by itself when the update is done.' }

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
                    $h = @([WizWin]::GetHandles() | Where-Object { -not (Get-WindowLabel $_) }) | Select-Object -First 1
                    if ($h) {
                        if ($who) { Set-WindowLabel $h $who.Label; $script:LoginState.Remove($who.Label); Write-Log "The official launcher opened the game for $($who.Label); keeping that window." }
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
    if ($st.Error) { Write-Log "Could not check for game updates ($($st.Error.TrimEnd('?','.'))). Launching anyway."; return $true }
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
    # keep the Windows user name out of the log (people paste log lines into bug reports)
    if ($env:USERPROFILE -and $text) { $text = [regex]::Replace($text, [regex]::Escape($env:USERPROFILE) + '(?=\\|$|[^\w])', '%USERPROFILE%', 'IgnoreCase') }
    if (-not $Preview) { try { [IO.File]::AppendAllText($LogPath, "[$stamp] $text`r`n") } catch { } }
    $rb = $script:LogBox
    if (-not $rb -or $rb.IsDisposed) { return }
    $col = if ($text -match '^Stop(ped|ping)') { $script:Warn }
           elseif ($text -match '^(Error|Could not|Couldn''t)|did not|didn''t|greyed out|stopped|failed|not found|damaged') { $script:Bad }
           elseif ($text -match '^(Done|All |Finished)|up to date|login sent|installed|Logged in') { $script:Good }
           else { [System.Drawing.SystemColors]::WindowText }
    $rb.SelectionStart = $rb.TextLength; $rb.SelectionLength = 0
    $rb.SelectionColor = $script:Muted
    $rb.AppendText("$stamp  ")
    $rb.SelectionColor = $col
    $rb.AppendText($text + "`n")
    $rb.ScrollToCaret()
    if ($script:StatusLabel) { $script:StatusLabel.Text = $text }
    if ($script:Busy -and -not $script:Launching) { Set-LaunchPanel 'busy' 'Working...' $text }
}

# Locks everything that could change accounts, layout or settings while a launch or update runs.
# The big Launch button turns into Stop.
function Set-UiBusy([bool]$busy, [bool]$canStop = $true) {
    $script:Busy = $busy
    $script:BusyCanStop = $busy -and $canStop
    if (-not $script:MainForm) { return }
    foreach ($t in @($script:TabAccounts, $script:TabWindows, $script:TabSettings)) { $t.Enabled = -not $busy }
    foreach ($c in $script:LaunchControls) { $c.Enabled = -not $busy }
    $go = $script:BtnGo
    if ($busy -and $canStop) {
        $go.Text = 'Stop'
        $go.ForeColor = [System.Drawing.Color]::White
        $go.BackColor = $script:Bad
        $go.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($script:Bad, 0.2)
        $go.Enabled = $true
    } elseif ($busy) {
        # a routine check: light purple, readable (a disabled flat button would draw grey text)
        $go.Text = 'Checking...'
        $go.ForeColor = [System.Drawing.Color]::White
        $go.BackColor = [System.Windows.Forms.ControlPaint]::Light($script:Accent, 0.45)
        $go.FlatAppearance.MouseOverBackColor = $go.BackColor
        $go.Enabled = $true
    } else {
        Update-GoButton
        if ($script:Panel -and $script:Panel.Kind -eq 'busy') { Reset-LaunchPanel }
        $script:MainForm.Text = "Wiz Launcher $AppVersion"
    }
    $script:StatusBar.Visible = $busy
    if ($script:UpdateLink) { $script:UpdateLink.Enabled = -not $busy }
    $script:MainForm.Cursor = if ($busy) { [System.Windows.Forms.Cursors]::AppStarting } else { [System.Windows.Forms.Cursors]::Default }
}

function Set-Progress([string]$text) {
    if ($script:MainForm) { $script:MainForm.Text = "Wiz Launcher - $text" }
}

# Runs a long job with the UI locked; Stop / closing the window cancels it cleanly.
# Afterwards $script:BusyStopped says whether it was stopped.
function Invoke-Busy([scriptblock]$job, [bool]$canStop = $true, [string]$stoppedText = 'Stopped. Windows that were already started stay open.') {
    if ($script:Busy) { return }
    $script:CancelRequested = $false
    $script:BusyStopped = $false
    Set-UiBusy $true $canStop
    try { & $job | Out-Null }
    catch [System.OperationCanceledException] { $script:BusyStopped = $true; Write-Log $stoppedText; Set-LaunchPanel 'warn' 'Stopped' ($stoppedText -replace '^Stopped\. ', '') }
    catch { Write-Log "Error: $($_.Exception.Message)" }
    finally {
        $script:Launching = $false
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
    $name = if ($acct) { $acct.Label } else { 'Game without login' }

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

    if ($acct) { Set-Stage $acct.Label 'Opening game...' }
    $before = @([WizWin]::GetHandles())
    $proc = Start-Process -FilePath $exe -ArgumentList @('-L', $LoginServer, "$LoginPort") -WorkingDirectory $script:S.BinPath -PassThru

    # Find THIS client's window: same process id. If the process handed off to another one and
    # exited, fall back to "a new game window that wasn't there before".
    if ($acct) { $script:PidLabels[$proc.Id] = $acct.Label; $script:LoginState[$acct.Label] = 'unfinished' }
    else { $script:PidLabels.Remove($proc.Id) }       # (Windows can reuse a process id)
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
        # Linked to its account right away, so pressing Stop now can't lead to a second copy later.
        Set-WindowLabel $hwnd $acct.Label
        Set-Stage $acct.Label 'Waiting for login screen'
        Write-Log "$name - waiting $($script:S.LoginWaitSeconds) s for the login screen (don't click that game window yet)..."
        [WizWin]::EnableWindow($hwnd, $false) | Out-Null
        try {
            Wait-UI ([int]$script:S.LoginWaitSeconds * 1000)
            if (-not [WizWin]::IsWindow($hwnd)) { throw "$name - the game window closed before the login could be typed." }
            Set-Stage $acct.Label 'Typing login...'
            $delay = [int]$script:S.KeyDelayMs
            $ok = [WizWin]::TypeText($hwnd, $acct.Username, $delay)
            if ($ok) { Wait-UI 300; $ok = [WizWin]::PressTab($hwnd) }
            if ($ok) { Wait-UI 500; $ok = [WizWin]::TypeText($hwnd, $acct.Password, $delay) }
            if ($ok) { Wait-UI 300; $ok = [WizWin]::PressEnter($hwnd) }
            if (-not $ok) { throw "$name - the game window stopped responding while the login was typed." }
        } finally {
            if ([WizWin]::IsWindow($hwnd)) { [WizWin]::EnableWindow($hwnd, $true) | Out-Null }
        }
        Set-WindowLabel $hwnd $acct.Label      # again: the game can change its title while it loads
        $script:LoginState[$acct.Label] = 'sent'
        Set-Stage $acct.Label ''
        Write-Log "$name - login sent."
    }
    if ($script:S.ArrangeAfterLaunch -and [WizWin]::IsWindow($hwnd)) {
        [WizWin]::Place($hwnd, $cell.PX, $cell.PY, $cell.PW, $cell.PH, [bool]$script:S.Borderless)
    }
}

# Closes the game windows of these accounts (like clicking their X) and waits until they're gone.
function Close-AccountWindows([object[]]$accounts) {
    foreach ($a in $accounts) {
        Write-Log "$($a.Label) - closing its game window..."
        foreach ($h in @([WizWin]::GetHandles() | Where-Object { (Get-WindowLabel $_) -eq $a.Label })) { [WizWin]::CloseWindow($h) }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ((Get-OpenLabels) -contains $a.Label -and $sw.Elapsed.TotalSeconds -lt 15) { Wait-UI 300 }
        if ((Get-OpenLabels) -contains $a.Label) { Write-Log "$($a.Label) - its window didn't close. Close it yourself, then launch again." }
        else { $script:LoginState.Remove($a.Label) }
    }
}

# Right-click > Restart and log in again
function Restart-Account($acct) {
    if (-not $acct -or $script:Busy) { return }
    if ((Get-OpenLabels) -contains $acct.Label) {
        if (-not (Confirm-YesNo "Close $($acct.Label)'s game window, then start it and log in again?" $true)) { return }
        Invoke-Launch @($acct) $false @($acct)
    } else { Invoke-Launch @($acct) $false }
}

# $accounts = accounts to launch; $quick = one Quick Launch window instead;
# $restart = accounts whose open window is closed first
function Invoke-Launch([object[]]$accounts, [bool]$quick, [object[]]$restart = @()) {
    if ($script:Busy) { return }
    if ($Preview) { Write-Log 'Preview mode: launching is turned off.'; return }
    if (-not $script:S.BinPath) {
        Write-Log 'Wizard101 was not found. Set the game folder on the Settings tab.'
        $script:Tabs.SelectedTab = $script:TabSettings
        Show-Info "Wiz Launcher can't find Wizard101.`n`nOn the Settings tab, click Auto-detect, or click Browse and pick your Wizard101 folder."
        return
    }
    if (-not $quick -and $accounts.Count -eq 0) { Write-Log 'Tick at least one account first.'; return }
    if (-not $quick -and $restart.Count -eq 0) {
        $open = Get-OpenLabels
        $half = @($accounts | Where-Object { $open -contains $_.Label -and $script:LoginState[$_.Label] -eq 'unfinished' })
        if ($half.Count -gt 0 -and (Confirm-YesNo ("The login didn't finish for: {0}.`n`nClose and start again? Choose No if you logged in there yourself." -f (($half | ForEach-Object { $_.Label }) -join ', ')) $true)) { $restart = $half }
    }
    foreach ($k in @($script:Stage.Keys)) { $script:Stage.Remove($k) }
    Invoke-Busy {
        $script:Launching = $true
        Set-LaunchPanel 'busy' 'Getting ready...' 'Checking for a Wizard101 update first.' 0
        if (-not $quick) { Show-Strip }
        if ($restart.Count -gt 0) { Close-AccountWindows $restart }
        if (Start-TaskbarHide) { Wait-UI 500 }         # let Windows work out the new free screen area
        $todo = @($accounts | Where-Object { (Get-OpenLabels) -notcontains $_.Label })
        foreach ($a in $accounts) { if ($todo -notcontains $a) { Write-Log "$($a.Label) - already open, skipped." } }
        if (-not $quick -and $todo.Count -eq 0) {
            if ($script:S.ArrangeAfterLaunch) { $n = Invoke-Arrange; Write-Log "All selected accounts are already open. Arranged $n window(s)." }
            else { Write-Log 'All selected accounts are already open.' }
            Set-LaunchPanel 'good' 'Already open' 'All of these accounts have a game window open.'
            return
        }
        $patchAcct = if ($todo.Count -gt 0) { $todo[0] } elseif ($script:Accounts.Count -gt 0) { $script:Accounts[0] } else { $null }
        if (-not (Confirm-GameUpToDate $patchAcct)) { Write-Log 'Launch stopped.'; Set-LaunchPanel 'warn' 'Not launched' 'Wizard101 needs its update first.'; return }
        # Recount after the update: accounts closed so it could install are launched again, and the
        # window the official launcher may have left logged in (labeled) isn't launched twice.
        $todo = @($accounts | Where-Object { (Get-OpenLabels) -notcontains $_.Label })

        # One grid for the whole batch, sized for what will be open at the end.
        $extra = if ($quick) { 1 } else { @($todo | Where-Object { (Get-AccountIndex $_.Label) -lt 0 }).Count }
        $count = Get-GridCount $extra
        $cells = @(Get-Cells $count)
        $started = 0; $failed = @(); $script:FailedAccounts = @()

        if ($quick) {
            $slot = Get-FreeSlot (Get-WindowSlots $count).Taken $cells.Count
            if ($slot -lt 0) { $slot = 0 }
            Set-Progress 'opening the game'
            Write-Log 'Opening Wizard101 without a login...'
            try { Start-WizInstance $null $cells[$slot]; $started++ }
            catch [System.OperationCanceledException] { throw }
            catch { Write-Log "Error: $($_.Exception.Message)"; $failed += 'the game' }
        } else {
            $i = 0
            foreach ($a in $todo) { Set-Stage $a.Label 'Waiting' }
            foreach ($a in $todo) {
                $i++
                Set-LaunchPanel 'busy' "Logging in $($a.Label) ($i of $($todo.Count))" "Don't click that game window yet." (($i - 1) / $todo.Count)
                Set-Progress "launching $i of $($todo.Count)"
                Write-Log "Launching $($a.Label) ($i of $($todo.Count))..."
                $slot = (Get-AccountIndex $a.Label) % $cells.Count
                try { Start-WizInstance $a (Get-PlacedCell $a.Label $cells[$slot]); $started++ }
                catch [System.OperationCanceledException] { throw }
                catch { Write-Log "Error: $($_.Exception.Message)"; $failed += $a.Label; $script:FailedAccounts += $a; Set-Stage $a.Label 'Failed' }
                Update-AccountStatus
                if ($i -lt $todo.Count) { Wait-UI 1500 }
            }
        }
        if ($script:S.ArrangeAfterLaunch -and $started -gt 0) {
            Set-Progress 'arranging windows'
            Set-LaunchPanel 'busy' 'Arranging windows...' '' 1
            Wait-UI 3000
            [void](Invoke-Arrange $count)
        }
        $total = if ($quick) { 1 } else { $todo.Count }
        if ($failed.Count -eq 0) {
            if ($quick) { Write-Log 'Done: the game window is open. Log in there yourself.' }
            else { Write-Log ("All {0} account(s) launched{1}." -f $started, $(if ($script:S.ArrangeAfterLaunch) { ' and arranged' } else { '' })) }
            $what = if ($quick) { 'Game window open' } else { '{0} account{1} launched{2}' -f $started, $(if ($started -eq 1) { '' } else { 's' }), $(if ($script:S.ArrangeAfterLaunch) { ' and arranged' } else { '' }) }
            Set-LaunchPanel 'good' $what $(if ($quick) { 'Log in there yourself.' } else { 'If a login did not work, right-click the account to restart it and log in again.' })
        } else {
            $script:RetryAccounts = @($script:FailedAccounts)
            Set-LaunchPanel 'bad' ("{0} of {1} launched. Didn't start: {2}" -f $started, $total, ($failed -join ', ')) 'See Activity below for the reason.'
            if ($quick) { $script:Panel.Retry.Visible = $false }
            Write-Log ("Finished: {0} of {1} launched. Didn't start: {2} - see the messages above." -f $started, $total, ($failed -join ', '))
        }
        [WizWin]::Flash($script:MainForm.Handle)
    }
    foreach ($k in @($script:Stage.Keys)) { if ($script:Stage[$k] -ne 'Failed') { $script:Stage.Remove($k) } }
    Update-AccountStatus
}

# ============================================================ Wiz Launcher updates
# Downloads text from a URL in the background (the window keeps responding). Stops with Stop,
# gives up after $timeoutMs.
function Get-UpdateText([string]$url, [string]$accept = '', [int]$timeoutMs = $AppUpdateTimeoutMs) {
    $task = [WizNet]::DownloadAsync($url, $accept, "WizLauncher/$AppVersion", $timeoutMs, $AppUpdateMaxBytes)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $task.IsCompleted) {
        if ($sw.ElapsedMilliseconds -gt ($timeoutMs + 2000)) { throw (New-Object System.TimeoutException 'GitHub did not answer in time.') }
        Wait-UI 50
    }
    if ($task.IsFaulted) { throw $task.Exception.InnerExceptions[0] }
    return $task.Result
}

# Where this update check reads from: the newest commit on main, so every file comes from the
# same commit (GitHub keeps each raw file cached for up to 5 minutes, separately).
function Get-UpdateBase([int]$timeoutMs) {
    if ($AppUpdateTestUrl) { return $AppUpdateTestUrl }
    try {
        $sha = (Get-UpdateText "https://api.github.com/repos/$AppUpdateRepo/commits/main" 'application/vnd.github.sha' ([math]::Min($timeoutMs, 8000))).Trim()
        if ($sha -match '^[0-9a-f]{40}$') { return "https://raw.githubusercontent.com/$AppUpdateRepo/$sha/" }
    } catch [System.OperationCanceledException] { throw }
    catch {
        # offline or GitHub blocked: don't wait a second time for the fallback
        $e = $_.Exception
        if ($e -is [System.TimeoutException] -or ($e -is [System.Net.WebException] -and [string]$e.Status -match 'Timeout|ConnectFailure|NameResolutionFailure|ProxyNameResolutionFailure')) { throw }
    }
    return "https://raw.githubusercontent.com/$AppUpdateRepo/main/"
}
function Get-UpdateFile([string]$base, [string]$name, [int]$timeoutMs) {
    Get-UpdateText ($base + [Uri]::EscapeDataString($name)) '' $timeoutMs
}

# A short reason for the user (no capital at the start, no full stop at the end).
function Get-FriendlyWebError($ex) {
    $we = $null; $e = $ex
    while ($e) { if ($e -is [System.Net.WebException]) { $we = $e; break }; $e = $e.InnerException }
    if ($we) {
        $code = 0
        if ($we.Data -and $we.Data.Contains('Code')) { $code = [int]$we.Data['Code'] }
        elseif ($we.Response) { try { $code = [int]$we.Response.StatusCode } catch { } }
        if ($code -eq 404) { return "new versions of Wiz Launcher aren't on GitHub for everyone yet (the project page isn't public)" }
        if ($code -gt 0) { return "GitHub had a problem (error $code) - try again later" }
        if ([string]$we.Status -eq 'Timeout') { return "GitHub didn't answer in time - are you online" }
        if ([string]$we.Status -match 'TrustFailure|SecureChannelFailure') { return "the secure connection to GitHub failed - check that this PC's date and time are right, or your antivirus' web protection" }
        return "GitHub couldn't be reached - are you online"
    }
    if ($ex -is [System.TimeoutException]) { return "GitHub didn't answer in time - are you online" }
    return ([string]$ex.Message).TrimEnd('.')
}

# The version in a Wiz Launcher script: its one top-level "$AppVersion = 'x.y.z'" line.
function Get-ScriptVersion([string]$text) {
    $m = [regex]::Matches([string]$text, "(?m)^\`$AppVersion\s*=\s*'(\d+(\.\d+){1,3})'\s*$")
    if ($m.Count -eq 1) { return $m[0].Groups[1].Value }
    return $null
}
# '0.4', '0.4.0' and '0.4.0.0' are the same version
function ConvertTo-AppVersion([string]$v) {
    $p = @($v.Split('.'))
    while ($p.Count -lt 4) { $p += '0' }
    return [version]($p -join '.')
}

# The "What's new" part of CHANGELOG.md for one version, as plain text.
function Get-ChangelogSection([string]$changelog, [string]$version) {
    $out = New-Object System.Collections.ArrayList
    $in = $false
    foreach ($l in ($changelog -split "`r?`n")) {
        if ($l -match '^## ') { if ($in) { break }; $in = ($l -match ('^## ' + [regex]::Escape($version) + '(\s|$)')); continue }
        if (-not $in) { continue }
        if (-not $l.Trim()) { if ($out.Count -and $out[$out.Count - 1] -ne '') { [void]$out.Add('') }; continue }
        if ($l -match '^#{3,}\s*(.+)$') { $l = $Matches[1] }
        [void]$out.Add(($l -replace '\*\*', '' -replace '`', '' -replace '\[([^\]]+)\]\([^)]*\)', '$1'))
    }
    $text = ($out -join "`r`n").Trim()
    if ($text.Length -gt 3000) {
        $cut = $text.LastIndexOf("`n", 3000)
        if ($cut -lt 500) { $cut = 3000 }
        $text = $text.Substring(0, $cut).TrimEnd() + "`r`n..."
    }
    return $text
}

# Returns @{ Version; Newer; Script; Bat; Notes; Error }. Everything is downloaded before
# anything is asked, so the files that are installed are the ones that were checked.
function Find-AppUpdate([bool]$quiet) {
    $ms = if ($quiet) { $AppUpdateQuietMs } else { $AppUpdateTimeoutMs }
    try {
        $base = Get-UpdateBase $ms
        $text = Get-UpdateFile $base 'WizLauncher.ps1' $ms
        $v = Get-ScriptVersion $text
        if (-not $v) { throw "the file on GitHub doesn't look like Wiz Launcher" }
        $newer = (ConvertTo-AppVersion $v) -gt (ConvertTo-AppVersion $AppVersion)
        $u = @{ Version = $v; Newer = $newer; Script = $text; Bat = $null; Notes = ''; Error = $null }
        if ($newer -and -not ($quiet -and $script:S.SkippedAppVersion -eq $v)) {
            $u.Bat = Get-UpdateFile $base 'Wiz Launcher.bat' $ms
            try { $u.Notes = Get-ChangelogSection (Get-UpdateFile $base 'CHANGELOG.md' $ms) $v } catch [System.OperationCanceledException] { throw } catch { }
        }
        return $u
    } catch [System.OperationCanceledException] { throw }
    catch { return @{ Version = $null; Newer = $false; Script = $null; Bat = $null; Notes = ''; Error = (Get-FriendlyWebError $_.Exception) } }
}

# A downloaded script is only installed if it arrived whole and will start: right version,
# plain ASCII, complete (ends with $AppEndMarker), parses, has the main parts of the app
# (including the updater, so it can update itself again), and its C# helpers compile with the
# compiler Windows PowerShell uses. Returns '' when it's fine, otherwise the reason.
function Test-UpdateScript([string]$text, [string]$version) {
    if (-not $text -or $text.Length -lt 20000) { return 'the download is incomplete' }
    if ((Get-ScriptVersion $text) -ne $version) { return 'its version number is wrong' }
    if ($text -cmatch '[^\x00-\x7F]') { return 'it contains characters Windows PowerShell may misread' }
    if (-not $text.TrimEnd().EndsWith($AppEndMarker)) { return 'the download is incomplete' }
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
    if ($errors.Count) { return "it has a mistake on line $($errors[0].Extent.StartLineNumber)" }
    $names = @($ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
    foreach ($n in @('New-MainForm', 'Invoke-AppUpdate', 'Install-AppUpdate', 'Test-UpdateScript')) {
        if ($names -notcontains $n) { return "it is missing part of the app ($n)" }
    }
    return (Test-UpdateCSharp $ast)
}

# Compiles the new version's C# block into a throwaway file (nothing is loaded or run).
function Test-UpdateCSharp($ast) {
    $cmd = $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.CommandAst] -and $a.GetCommandName() -eq 'Add-Type' -and $a.Extent.Text -match '-TypeDefinition' }, $true) | Select-Object -First 1
    if (-not $cmd) { return 'it is missing part of the app (helpers)' }
    $src = $null
    $refs = New-Object System.Collections.ArrayList
    $els = $cmd.CommandElements
    for ($i = 0; $i -lt $els.Count; $i++) {
        $e = $els[$i]
        if ($e -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
        $val = if ($e.Argument) { $e.Argument } elseif ($i + 1 -lt $els.Count) { $els[$i + 1] } else { $null }
        if (-not $val) { continue }
        if ($e.ParameterName -eq 'TypeDefinition' -and $val -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $src = $val.Value }
        if ($e.ParameterName -eq 'ReferencedAssemblies') {
            foreach ($sc in $val.FindAll({ param($a) $a -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)) { [void]$refs.Add($sc.Value) }
        }
    }
    if (-not $src) { return 'it is missing part of the app (helpers)' }
    $out = Join-Path ([IO.Path]::GetTempPath()) ('wizlauncher-check-{0}.dll' -f [Guid]::NewGuid().ToString('N'))
    try {
        $provider = New-Object Microsoft.CSharp.CSharpCodeProvider
        $p = New-Object System.CodeDom.Compiler.CompilerParameters
        $p.GenerateInMemory = $false; $p.GenerateExecutable = $false; $p.OutputAssembly = $out
        $all = @('System.dll', 'System.Core.dll', [System.Management.Automation.PSObject].Assembly.Location) + @($refs | ForEach-Object { if ($_ -match '\.dll$') { $_ } else { "$_.dll" } })
        foreach ($r in $all) { if (-not $p.ReferencedAssemblies.Contains($r)) { [void]$p.ReferencedAssemblies.Add($r) } }
        # Without -IgnoreWarnings, Windows PowerShell's Add-Type treats warnings as errors.
        $p.TreatWarningsAsErrors = $cmd.Extent.Text -notmatch '-IgnoreWarnings'
        $res = $provider.CompileAssemblyFromSource($p, $src)
    } catch {
        $script:CSharpCheckSkipped = $true
        return ''      # no compiler to check with here (not Windows PowerShell); Add-Type would tell
    } finally {
        foreach ($f in @($out, [IO.Path]::ChangeExtension($out, 'pdb'))) { try { [IO.File]::Delete($f) } catch { } }
    }
    $script:CSharpCheckSkipped = $false
    $bad = @($res.Errors | Where-Object { -not $_.IsWarning -or $p.TreatWarningsAsErrors })
    if ($bad.Count) { return "its helper code doesn't compile on this PC ($($bad[0].ErrorText))" }
    return ''
}

function Test-UpdateBat([string]$bat) {
    return [bool]($bat -and $bat.Length -lt 20000 -and $bat -cnotmatch '[^\x00-\x7F]' -and
                  $bat -match '(?m)^@echo off' -and $bat -match 'WizLauncher\.ps1')
}

# Writes "<file>.new" with Windows line endings. Nothing is replaced yet.
function Write-AppFileNew([string]$path, [string]$text) {
    $text = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"
    [IO.File]::WriteAllText("$path.new", $text, (New-Object System.Text.UTF8Encoding($false)))
}
# Swaps "<file>.new" in. Retries a few times: antivirus or OneDrive often hold a new file briefly.
function Move-AppFileNew([string]$path) {
    $tmp = "$path.new"
    for ($try = 1; ; $try++) {
        try {
            if (-not [IO.File]::Exists($path)) { [IO.File]::Move($tmp, $path) }
            elseif ($try -lt 4) { [IO.File]::Replace($tmp, $path, [NullString]::Value) }
            else { [IO.File]::Copy($tmp, $path, $true); [IO.File]::Delete($tmp) }    # drives that can't swap files
            return
        } catch {
            if ($try -ge 4 -or (Get-InnerError $_.Exception) -is [System.UnauthorizedAccessException]) { throw }
            Start-Sleep -Milliseconds 500
        }
    }
}
function Get-InnerError($ex) {
    while ($ex.InnerException -and $ex -isnot [System.UnauthorizedAccessException] -and $ex -isnot [System.IO.IOException]) { $ex = $ex.InnerException }
    return $ex
}
function Get-InstallError($ex, [string]$dir, [bool]$nothingChanged, [string]$prev) {
    $e = Get-InnerError $ex
    $what = if ($e -is [System.UnauthorizedAccessException]) {
        "Windows didn't let Wiz Launcher change the files in its folder ($dir). This happens inside Program Files, or when Windows Security's 'Controlled folder access' protects the folder. Move the Wiz Launcher folder somewhere else you own (for example C:\Games\Wiz Launcher) and try again."
    } else {
        "Wiz Launcher couldn't replace its files ($(([string]$e.Message).TrimEnd('.'))). Antivirus or OneDrive may have been using them - try again in a minute."
    }
    $tail = if ($nothingChanged) { ' Nothing was changed.' } else { " Some files may not have been put back: copy the files from $prev into $dir." }
    return ($what + $tail)
}

# Puts one file back as it was before the update. Returns $false if that didn't work.
function Restore-AppFile($t, [string]$saved) {
    try {
        if (-not $t.Had) { [IO.File]::Delete($t.Path); return $true }
        $good = [IO.File]::ReadAllBytes($saved)
        if ([IO.File]::Exists($t.Path) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($t.Path)) -ceq [Convert]::ToBase64String($good)) { return $true }
        [IO.File]::WriteAllBytes($t.Path, $good)
        return $true
    } catch { return $false }
}

# Installs a checked update, keeping the current version in %APPDATA%\WizLauncher\update\previous.
# Both new files are written first and only then swapped in; if a swap fails, the old files are
# put back. Accounts and settings aren't touched.
function Install-AppUpdate($u) {
    if ($Preview) { throw 'Preview mode: updating is turned off.' }
    $why = Test-UpdateScript $u.Script $u.Version
    if ($why) { throw "Version $($u.Version) wasn't installed because $why. Nothing was changed - try again later." }
    if (-not (Test-UpdateBat $u.Bat)) { throw "Version $($u.Version) wasn't installed because its Wiz Launcher.bat looks wrong. Nothing was changed - try again later." }
    $dir = Split-Path -Parent $ScriptPath
    $prev = Join-Path $DataDir 'update\previous'
    $targets = @(
        @{ Path = (Join-Path $dir 'Wiz Launcher.bat'); Name = 'Wiz Launcher.bat'; Text = $u.Bat },
        @{ Path = $ScriptPath; Name = 'WizLauncher.ps1'; Text = $u.Script }      # last: it's the one that matters
    )
    try {
        New-Item -ItemType Directory -Force -Path $prev | Out-Null
        foreach ($t in $targets) { $t.Had = [IO.File]::Exists($t.Path); if ($t.Had) { [IO.File]::Copy($t.Path, (Join-Path $prev $t.Name), $true) } }
        [IO.File]::WriteAllText((Join-Path $prev 'version.txt'), $AppVersion)
    } catch {
        throw "Wiz Launcher couldn't save a copy of the current version in $prev ($(([string](Get-InnerError $_.Exception).Message).TrimEnd('.'))). Nothing was changed."
    }
    try { foreach ($t in $targets) { Write-AppFileNew $t.Path $t.Text } }
    catch {
        foreach ($t in $targets) { try { [IO.File]::Delete("$($t.Path).new") } catch { } }
        throw (Get-InstallError $_.Exception $dir $true $prev)
    }
    try {
        foreach ($t in $targets) { Move-AppFileNew $t.Path }
    } catch {
        $err = $_.Exception
        $restored = $true
        # Check every file, including the one that failed: it may be half-written.
        foreach ($t in $targets) { if (-not (Restore-AppFile $t (Join-Path $prev $t.Name))) { $restored = $false } }
        foreach ($t in $targets) { try { [IO.File]::Delete("$($t.Path).new") } catch { } }
        throw (Get-InstallError $err $dir $restored $prev)
    }
}

# The command line that starts this script in a hidden classic console.
function Get-WizCommandLine([string]$extra = '') {
    '"{0}" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{1}"{2}' -f "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", $ScriptPath, $extra
}

# Starts the new version and closes this one. This copy stays in the background until the new
# one reports that it started (Confirm-UpdateStarted), and puts itself back if it doesn't.
function Restart-WizLauncher([string]$newVersion) {
    $script:UpdateEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, $UpdateStartedEvent)
    [void]$script:UpdateEvent.Reset()
    $script:UpdateNewVersion = $newVersion
    $extra = ' -Restarted' + $(if ($Preview) { ' -Preview' } else { '' })
    $script:UpdateChild = Start-Process -FilePath "$env:SystemRoot\System32\conhost.exe" -WindowStyle Hidden -ArgumentList (Get-WizCommandLine $extra) -PassThru
    $script:CloseAfterBusy = $true
}

# Runs after this copy's window has closed (and the single-instance lock is released).
function Confirm-UpdateStarted {
    $p = $script:UpdateChild; $ev = $script:UpdateEvent
    if (-not $p -or -not $ev) { return }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalMinutes -lt 10) {
        if ($ev.WaitOne(500)) { return }               # the new version is up
        $exited = $true
        try { $exited = $p.HasExited } catch { }
        # The console process can end before the new copy does (Windows can hand the console over),
        # so an ended process alone isn't proof; give the new copy at least 20 seconds to report in.
        if ($exited -and $sw.Elapsed.TotalSeconds -ge 20) { break }
    }
    if ($ev.WaitOne(0)) { return }
    # If any copy of Wiz Launcher holds the single-instance lock, the new version is running
    # (perhaps waiting at a message): leave it alone.
    $free = $false
    $m = New-Object System.Threading.Mutex($false, 'Local\WizLauncher-single-instance')
    try { $free = $m.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $free = $true }
    if (-not $free) { $m.Dispose(); return }
    try { $m.ReleaseMutex() } catch { }
    $m.Dispose()
    # The new version closed without starting: put this version back and start it again.
    $prev = Join-Path $DataDir 'update\previous'
    $dir = Split-Path -Parent $ScriptPath
    try {
        foreach ($t in @(@{ N = 'WizLauncher.ps1'; P = $ScriptPath }, @{ N = 'Wiz Launcher.bat'; P = (Join-Path $dir 'Wiz Launcher.bat') })) {
            $src = Join-Path $prev $t.N
            if ([IO.File]::Exists($src)) { [IO.File]::Copy($src, $t.P, $true) }
        }
        Import-Settings
        $script:S.UpdateFailed = $script:UpdateNewVersion
        $script:S.SkippedAppVersion = $script:UpdateNewVersion
        $script:S.JustUpdatedFrom = ''
        Save-Settings
        Start-Process -FilePath "$env:SystemRoot\System32\conhost.exe" -WindowStyle Hidden -ArgumentList (Get-WizCommandLine ' -Restarted') | Out-Null
    } catch {
        Show-Error "Wiz Launcher $($script:UpdateNewVersion) didn't start, and the previous version couldn't be put back automatically.`n`nCopy the two files from $prev into $dir to go back."
    }
}

# Is an older copy waiting to hear whether this freshly updated copy started?
function Test-UpdateWatched {
    try { ([System.Threading.EventWaitHandle]::OpenExisting($UpdateStartedEvent)).Dispose(); return $true } catch { return $false }
}
# Called by a freshly updated copy once its window is ready: tells the old copy it can exit.
function Send-UpdateStarted {
    if (-not $Restarted) { return }
    $script:UpdateSignalled = $true
    try { $ev = [System.Threading.EventWaitHandle]::OpenExisting($UpdateStartedEvent); [void]$ev.Set(); $ev.Dispose() } catch { }
}

# Update prompt with the release notes. Returns 'update', 'later' or 'skip'.
function Show-UpdateDialog($u) {
    $f = New-Dialog 'Wiz Launcher update' 520 360
    $head = Add-Label $f "Wiz Launcher $($u.Version) is available. You have version $AppVersion." 16 14 488
    $head.Font = $script:UiBold
    $sub = Add-Note $f "Your accounts and settings are kept. Wiz Launcher restarts by itself after updating." 16 (Below $head 4) 488
    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Vertical'; $box.WordWrap = $true
    $box.BackColor = [System.Drawing.SystemColors]::Window
    $box.Text = if ($u.Notes) { "What's new:`r`n`r`n" + $u.Notes } else { "What's new: see $AppUpdatePage" }
    $top = Below $sub 10
    $box.Location = New-Object System.Drawing.Point((Px 16), (Px $top))
    $box.Size = New-Object System.Drawing.Size((Px 488), (Px (302 - $top)))
    $f.Controls.Add($box)
    $bSkip = Add-Button $f 'Skip this version' 16 316 136 30
    $bLater = Add-Button $f 'Not now' 296 316 100 30
    $bGo = Add-Button $f 'Update now' 404 316 100 30
    Set-PrimaryButton $bGo
    Set-Tip $bLater 'Ask again the next time Wiz Launcher opens.'
    Set-Tip $bSkip "Don't ask about version $($u.Version) again. You can still update with Settings > Check for Wiz Launcher update."
    $script:UpdateChoice = 'later'
    $bGo.Add_Click({ $script:UpdateChoice = 'update'; $this.FindForm().Close() })
    $bSkip.Add_Click({ $script:UpdateChoice = 'skip'; $this.FindForm().Close() })
    $bLater.Add_Click({ $this.FindForm().Close() })
    $f.AcceptButton = $bGo; $f.CancelButton = $bLater
    $f.Add_Shown({ $script:UpdateGoButton.Focus() })
    $script:UpdateGoButton = $bGo
    [void]$f.ShowDialog()
    $f.Dispose()
    return $script:UpdateChoice
}

# The whole check-ask-install-restart flow. $quiet: the check when Wiz Launcher opens (respects
# "Skip this version", says nothing when up to date, problems only go to the log).
function Invoke-AppUpdate([bool]$quiet) {
    Write-Log 'Checking for a new version of Wiz Launcher...'
    $u = Find-AppUpdate $quiet
    if ($u.Error) {
        if ($quiet) { Write-Log "Skipped the Wiz Launcher update check: $($u.Error). This doesn't affect launching." }
        else {
            Write-Log "Couldn't check for Wiz Launcher updates: $($u.Error)."
            $why = $u.Error.Substring(0, 1).ToUpper() + $u.Error.Substring(1) + $(if ($u.Error -match 'online$') { '?' } else { '.' })
            Show-Info "Couldn't check for Wiz Launcher updates.`n`n$why`n`nNothing was changed - you can keep using version $AppVersion."
        }
        return
    }
    if (-not $u.Newer) {
        Write-Log "Wiz Launcher is up to date ($AppVersion)."
        if (-not $quiet) { Show-Info "Wiz Launcher is up to date (version $AppVersion)." }
        return
    }
    Write-Log "Wiz Launcher $($u.Version) is available (you have $AppVersion)."
    if ($script:UpdateLink) { $script:UpdateLink.Text = "Update to $($u.Version)"; $script:UpdateLink.Visible = $true }
    if ($quiet -and $script:S.SkippedAppVersion -eq $u.Version) { return }
    if ($Preview) { Show-Info "Wiz Launcher $($u.Version) is available.`n`nPreview mode doesn't install updates."; return }
    $choice = Show-UpdateDialog $u
    if ($choice -eq 'skip') {
        $script:S.SkippedAppVersion = $u.Version; Save-Settings
        Write-Log "Won't ask about $($u.Version) again. You can update any time with Settings > Check for Wiz Launcher update."
        return
    }
    if ($choice -ne 'update') { Write-Log 'Update postponed. Wiz Launcher will ask again next time it opens.'; return }
    Write-Log "Installing Wiz Launcher $($u.Version)..."
    try { Install-AppUpdate $u }
    catch [System.OperationCanceledException] { throw }
    catch {
        $m = $_.Exception.Message
        Write-Log "Error: $m"
        Show-Error "Wiz Launcher couldn't install version $($u.Version).`n`n$m`n`nYour accounts and settings weren't touched. You can keep using version $AppVersion."
        return
    }
    $script:S.JustUpdatedFrom = $AppVersion
    $script:S.SkippedAppVersion = ''
    $script:S.UpdateFailed = ''
    Save-Settings
    Write-Log "Updated to $($u.Version). Restarting Wiz Launcher..."
    Restart-WizLauncher $u.Version
}

# ============================================================ desktop shortcut
function New-DesktopShortcut {
    $dir = Split-Path -Parent $ScriptPath
    $gameExe = Get-GameExe
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Wiz Launcher.lnk'))
    # conhost + hidden keeps the console window out of the way (Windows Terminal ignores "hidden")
    $lnk.TargetPath = "$env:SystemRoot\System32\conhost.exe"
    $lnk.Arguments = Get-WizCommandLine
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
    $form.ClientSize = New-Object System.Drawing.Size((Px 640), (Px 548))
    $form.FormBorderStyle = 'FixedSingle'
    $form.MaximizeBox = $false
    $form.BackColor = [System.Drawing.SystemColors]::Window
    if ($script:AppIcon) { $form.Icon = $script:AppIcon }
    $script:MainForm = $form

    # ---------------- header band, tabs, status bar
    $hdr = New-Object System.Windows.Forms.PictureBox          # (a PictureBox draws without flicker)
    $hdr.Dock = 'Top'; $hdr.Height = Px 58
    $hdr.BackColor = $script:AccentDk
    $hdr.Add_Paint({ Show-Header $_.Graphics $this.ClientRectangle })
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.SizeMode = 'Zoom'; $pic.BackColor = [System.Drawing.Color]::Transparent
    $pic.Location = New-Object System.Drawing.Point((Px 16), (Px 10))
    $pic.Size = New-Object System.Drawing.Size((Px 36), (Px 36))
    if ($script:AppIcon) { $pic.Image = $script:AppIcon.ToBitmap() }
    $ttl = New-Object System.Windows.Forms.Label
    $ttl.Text = 'Wiz Launcher'; $ttl.AutoSize = $true; $ttl.BackColor = [System.Drawing.Color]::Transparent
    $ttl.ForeColor = [System.Drawing.Color]::White
    $ttl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    $ttl.Location = New-Object System.Drawing.Point((Px 60), (Px 4))
    $sub = New-Object System.Windows.Forms.Label
    $sub.AutoSize = $false
    $sub.AutoEllipsis = $true; $sub.BackColor = [System.Drawing.Color]::Transparent
    $sub.Size = New-Object System.Drawing.Size((Px 400), (Px 18))
    $sub.ForeColor = [System.Drawing.Color]::FromArgb(205, 195, 240)
    $sub.Location = New-Object System.Drawing.Point((Px 62), (Px 33))
    $upl = New-Object System.Windows.Forms.LinkLabel           # "Update to x.y.z", only when there is one
    $upl.AutoSize = $false; $upl.TextAlign = 'MiddleRight'; $upl.Visible = $false
    $upl.Size = New-Object System.Drawing.Size((Px 150), (Px 24))
    $upl.Location = New-Object System.Drawing.Point((Px 474), (Px 16))
    $upl.BackColor = [System.Drawing.Color]::Transparent
    $upl.LinkColor = $script:Gold; $upl.VisitedLinkColor = $script:Gold; $upl.ActiveLinkColor = [System.Drawing.Color]::White
    $upl.Add_LinkClicked({ Invoke-Busy { Invoke-AppUpdate $false } $true 'Update check stopped. Nothing was changed.' })
    $hdr.Controls.AddRange(@($pic, $ttl, $sub, $upl))
    $script:HeaderSub = $sub; $script:UpdateLink = $upl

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
    Add-Label $tLaunch 'Accounts to launch' 14 10 160 | Out-Null
    $bAll  = Add-Link $tLaunch 'Tick all' 256 10
    $bNone = Add-Link $tLaunch 'Untick all' 314 10
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true
    $lv.HeaderStyle = 'Nonclickable'; $lv.MultiSelect = $false; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point((Px 14), (Px 32))
    $lv.Size = New-Object System.Drawing.Size((Px 360), (Px 178))
    $lv.AccessibleName = 'Accounts to launch'
    [void]$lv.Columns.Add('Account', (Px 160))
    [void]$lv.Columns.Add('Status', (Px 178))
    $il = New-Object System.Windows.Forms.ImageList
    $il.ImageSize = New-Object System.Drawing.Size(1, (Px 24))      # roomier rows
    $lv.SmallImageList = $il
    $tLaunch.Controls.Add($lv)
    $script:Lv = $lv
    $empty = New-Object System.Windows.Forms.Label
    $empty.Text = "No accounts yet.`nAdd them on the Accounts tab."
    $empty.TextAlign = 'MiddleCenter'; $empty.ForeColor = $script:Muted; $empty.BackColor = [System.Drawing.SystemColors]::Window
    $empty.Location = New-Object System.Drawing.Point((Px 16), (Px 70))
    $empty.Size = New-Object System.Drawing.Size((Px 356), (Px 80))
    $empty.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLaunch.Controls.Add($empty); $empty.BringToFront()
    $script:EmptyLabel = $empty

    $bGo = Add-Button $tLaunch 'Launch' 390 32 228 52
    Set-PrimaryButton $bGo
    $script:BtnGo = $bGo
    $bOne = Add-Button $tLaunch 'Launch &selected only' 390 92 228 32
    $bQuick = Add-Button $tLaunch '&Open game without login' 390 132 228 32
    $bArr = Add-Button $tLaunch '&Arrange windows' 390 172 228 32
    Set-Tip $bGo 'Starts every ticked account and logs it in. Checks for a Wizard101 update first.'
    Set-Tip $bOne 'Launches just the highlighted account, ticked or not. Double-clicking the account or pressing Enter does the same.'
    Set-Tip $bQuick 'Opens one game window at the login screen, for you to type in yourself.'
    Set-Tip $bArr 'Puts every open game window back into its tile.'

    # Progress of a launch (or the result of the last one)
    $pn = New-Object System.Windows.Forms.Panel
    $pn.Location = New-Object System.Drawing.Point((Px 14), (Px 220)); $pn.Size = New-Object System.Drawing.Size((Px 604), (Px 58))
    $pnBar = New-Object System.Windows.Forms.Panel
    $pnBar.Dock = 'Left'; $pnBar.Width = Px 4
    $pnTitle = New-Object System.Windows.Forms.Label
    $pnTitle.Font = $script:UiBold; $pnTitle.AutoEllipsis = $true; $pnTitle.UseMnemonic = $false
    $pnTitle.Location = New-Object System.Drawing.Point((Px 12), (Px 6)); $pnTitle.Size = New-Object System.Drawing.Size((Px 480), (Px 20))
    $pnSub = New-Object System.Windows.Forms.Label
    $pnSub.AutoEllipsis = $true; $pnSub.UseMnemonic = $false
    $pnSub.Location = New-Object System.Drawing.Point((Px 12), (Px 27)); $pnSub.Size = New-Object System.Drawing.Size((Px 580), (Px 18))
    $pnTrack = New-Object System.Windows.Forms.Panel
    $pnTrack.Location = New-Object System.Drawing.Point((Px 14), (Px 48)); $pnTrack.Size = New-Object System.Drawing.Size((Px 578), (Px 5))
    $pnTrack.BackColor = [System.Drawing.Color]::FromArgb(214, 203, 238)
    $pnFill = New-Object System.Windows.Forms.Panel
    $pnFill.Height = $pnTrack.Height; $pnFill.Width = 0; $pnFill.BackColor = $script:Accent
    $pnTrack.Controls.Add($pnFill)
    $pnRetry = Add-Link $pn 'Try again' 520 8
    $pn.Controls.AddRange(@($pnBar, $pnTitle, $pnSub, $pnTrack))
    $tLaunch.Controls.Add($pn)
    $script:Panel = @{ Box = $pn; Bar = $pnBar; Title = $pnTitle; Sub = $pnSub; Track = $pnTrack; Fill = $pnFill; Retry = $pnRetry; Kind = 'idle' }
    $pnRetry.Add_LinkClicked({ $r = @($script:RetryAccounts); if ($r.Count -gt 0) { Invoke-Launch $r $false } })

    Add-Label $tLaunch 'Activity' 14 288 200 | Out-Null
    $lnkLog = Add-Link $tLaunch 'Open full log' 538 288
    $lnkLog.Add_LinkClicked({ if ([IO.File]::Exists($LogPath)) { Start-Process notepad.exe ('"{0}"' -f $LogPath) } else { Show-Info 'There is no log file yet.' } })
    $log = New-Object System.Windows.Forms.RichTextBox
    $log.ReadOnly = $true; $log.DetectUrls = $false; $log.AccessibleName = 'Activity'
    $log.BackColor = [System.Drawing.SystemColors]::Window
    $log.BorderStyle = 'FixedSingle'
    $log.Font = $script:LogFont
    $log.ScrollBars = 'Vertical'
    $log.Location = New-Object System.Drawing.Point((Px 14), (Px 308))
    $log.Size = New-Object System.Drawing.Size((Px 604), (Px 116))
    $tLaunch.Controls.Add($log)
    $script:LogBox = $log
    # (the account list stays readable during a launch; its ticks are locked instead)
    $script:LaunchControls = @($bAll, $bNone, $bOne, $bQuick, $bArr)

    $empty.Add_Click({ $script:Tabs.SelectedTab = $script:TabAccounts })
    $bAll.Add_LinkClicked({ Set-AllChecked $true })
    $bNone.Add_LinkClicked({ Set-AllChecked $false })
    # Ticks are saved as soon as they change, so they survive editing the account list.
    $lv.Add_ItemChecked({
        if ($script:Populating) { return }
        $script:S.Checked = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index].Label } })
        Save-Settings
        Update-GoButton
    })
    # A double-click launches that one account (and must not flip its tick).
    $lv.Add_MouseDown({ $script:DoubleClicking = ($_.Clicks -gt 1) })
    $lv.Add_ItemCheck({ if ($script:DoubleClicking -or $script:Busy) { $_.NewValue = $_.CurrentValue } })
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
    $bOne.Add_Click({
        $a = Get-LaunchSelection
        if ($a) { Invoke-Launch @($a) $false } else { Write-Log 'Click an account in the list first.' }
    })
    $lv.Add_KeyDown({ if ($_.KeyCode -eq 'Return') { $_.Handled = $true; $a = Get-LaunchSelection; if ($a) { Invoke-Launch @($a) $false } } })
    # Right-click (or the menu key) on an account
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $miOne = $menu.Items.Add('Launch this account')
    $miAgain = $menu.Items.Add('Restart and log in again...')
    $script:MenuAgain = $miAgain; $script:MenuOne = $miOne
    $menu.Add_Opening({
        $a = Get-LaunchSelection
        if (-not $a -or $script:Busy) { $_.Cancel = $true; return }
        $isOpen = (Get-OpenLabels) -contains $a.Label
        $script:MenuOne.Enabled = -not $isOpen; $script:MenuAgain.Enabled = $isOpen
    })
    $miOne.Add_Click({ $a = Get-LaunchSelection; if ($a) { Invoke-Launch @($a) $false } })
    $miAgain.Add_Click({ Restart-Account (Get-LaunchSelection) })
    $lv.ContextMenuStrip = $menu
    $bGo.Add_Click({
        if ($script:Busy) {
            Request-Stop
            return
        }
        $sel = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } })
        Invoke-Launch $sel $false
    })
    $bQuick.Add_Click({ Invoke-Launch @() $true })
    $bArr.Add_Click({ $n = Invoke-Arrange; Write-Log $(if ($n) { "Arranged $n window(s)." } else { 'No Wizard101 windows are open.' }); Update-AccountStatus })

    # ---------------- Accounts tab
    $lb = New-Object System.Windows.Forms.ListView
    $lb.View = 'Details'; $lb.FullRowSelect = $true; $lb.MultiSelect = $false; $lb.HideSelection = $false
    $lb.HeaderStyle = 'Nonclickable'
    $lb.Location = New-Object System.Drawing.Point((Px 14), (Px 14))
    $lb.Size = New-Object System.Drawing.Size((Px 376), (Px 300))
    $lb.AccessibleName = 'Saved accounts'
    [void]$lb.Columns.Add('Nickname', (Px 170))
    [void]$lb.Columns.Add('Wizard101 username', (Px 182))
    $il2 = New-Object System.Windows.Forms.ImageList
    $il2.ImageSize = New-Object System.Drawing.Size(1, (Px 24))
    $lb.SmallImageList = $il2
    $tAcc.Controls.Add($lb)
    $script:Lb = $lb
    $bAdd  = Add-Button $tAcc 'Add account...' 404 14 214
    $bEdit = Add-Button $tAcc 'Edit...' 404 50 214
    $bDel  = Add-Button $tAcc 'Delete' 404 86 214
    $bUp   = Add-Button $tAcc 'Move up' 404 134 214
    $bDown = Add-Button $tAcc 'Move down' 404 170 214
    $bPw   = Add-Button $tAcc 'Change master password...' 404 286 214
    Set-PrimaryButton $bAdd
    $script:AccButtons = @{ Edit = $bEdit; Del = $bDel; Up = $bUp; Down = $bDown }
    $n1 = Add-Note $tAcc 'The order here is the order of the tiles in the grid (left to right, top to bottom).' 14 324 604
    Add-Note $tAcc 'Usernames and passwords are encrypted with your master password (AES-256). Nicknames are not.' 14 (Below $n1 4) 604 | Out-Null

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
            foreach ($k in 'SavedLayout', 'Placed') { if ($script:S[$k].ContainsKey($label)) { $script:S[$k].Remove($label) } }
            Save-Settings; Save-Vault $true; Update-AccountList
            if ($script:Accounts.Count -gt 0) { Select-Account ([math]::Min($i, $script:Accounts.Count - 1)) }
        }
    })
    $bUp.Add_Click({ Move-Account -1 })
    $bDown.Add_Click({ Move-Account 1 })
    $bPw.Add_Click({
        $msg = 'Enter your current master password, then choose a new one.'
        while ($true) {
            $r = Show-MasterDialog 'change' $msg ([bool]$script:S.RememberKey)
            if (-not $r -or $r.Forgot) { return }
            if ($r.Current -ceq $script:Master) { break }
            $msg = 'That is not your current master password (capital letters count). Try again.'
        }
        $script:Master = $r.Password
        [WizVault]::Forget()
        Save-Vault $true
        Set-RememberKey $r.Remember
        $script:Syncing = $true; $script:ChkRemember.Checked = [bool]$script:S.RememberKey; $script:Syncing = $false
        Show-Info 'Master password changed. Use the new one next time you unlock Wiz Launcher.'
    })

    # ---------------- Windows tab
    Add-Label $tWin 'Layout:' 14 15 50 | Out-Null
    $cbLayout = Add-Combo $tWin 66 11 100 $Layouts
    $cbLayout.SelectedItem = $script:S.Layout; $cbLayout.AccessibleName = 'Layout'
    Add-Label $tWin 'Monitor:' 186 15 60 | Out-Null
    $cbMon = Add-Combo $tWin 246 11 372 $null
    $cbMon.AccessibleName = 'Monitor'
    $script:CbLayout = $cbLayout; $script:CbMon = $cbMon
    Update-MonitorList

    # A small picture of the monitor with every tile where it will be
    $pv = New-Object System.Windows.Forms.PictureBox
    $pv.Location = New-Object System.Drawing.Point((Px 14), (Px 46)); $pv.Size = New-Object System.Drawing.Size((Px 344), (Px 194))
    $pv.BackColor = $script:Lilac
    $pv.Add_Paint({ Show-GridPreview $_.Graphics })
    $pv.Add_MouseDown({ if ($_.Button -eq 'Left') { Start-PictureDrag $_.X $_.Y } })
    $pv.Add_MouseMove({ Move-PictureDrag $_.X $_.Y ($_.Button -eq 'Left') })
    $pv.Add_MouseUp({ if ($_.Button -eq 'Left') { Stop-PictureDrag $true } })
    $pv.Add_MouseCaptureChanged({ Stop-PictureDrag $false })
    $tWin.Controls.Add($pv)
    $script:GridPreview = $pv
    $info = Add-Note $tWin '' 14 246 344
    $script:GridInfo = $info

    $chkBorder = Add-Check $tWin 'Hide window title bars' 376 48 $script:S.Borderless
    $chkTask   = Add-Check $tWin 'Cover the taskbar' 376 76 $script:S.CoverTaskbar
    $chkHide   = Add-Check $tWin 'Hide the taskbar while playing' 376 104 $script:S.HideTaskbar
    $chkRes    = Add-Check $tWin 'Set game resolution to fit' 376 132 $script:S.AutoResolution
    $chkArr    = Add-Check $tWin 'Arrange after launching' 376 160 $script:S.ArrangeAfterLaunch
    $chkPack   = Add-Check $tWin 'Keep windows edge to edge' 376 188 $script:S.PackWindows
    Add-Note $tWin 'Drag an account in the picture to move it. Drop it on another one to swap them.' 376 216 242 | Out-Null
    $lnkGrid = Add-Link $tWin 'Put everyone back on the grid' 376 254
    $lnkGrid.Visible = $false
    $lnkGrid.Add_LinkClicked({ $script:S.Placed = @{}; Save-Settings; [void](Invoke-Arrange); Update-GridInfo; Write-Log 'Every account is back on its grid tile.' })
    $script:LnkGrid = $lnkGrid
    Set-Tip $lnkGrid 'Forgets the places you dragged accounts to and arranges the open windows on the grid.'
    $script:ChkHide = $chkHide
    $script:ChkBorder = $chkBorder; $script:ChkTask = $chkTask; $script:ChkRes = $chkRes; $script:ChkArr = $chkArr; $script:ChkPack = $chkPack
    Set-Tip $chkBorder 'Removes the title bar and border of each game window, so the tiles fit edge to edge.'
    Set-Tip $chkTask 'The tiles use the whole screen, including the space where the taskbar is.'
    Set-Tip $chkHide 'Turns on Windows'' own taskbar auto-hide while a game is open, on every monitor. Move the mouse to the edge of the screen to see the taskbar. Your setting is put back when the last game closes or when you close Wiz Launcher, so keep Wiz Launcher open while you play.'
    Set-Tip $chkPack 'The game only runs at fixed resolutions, so windows are usually a little smaller than their tile. This puts them edge to edge and leaves the spare space at the screen edges, instead of gaps between them. Press Arrange now to apply it to windows that are already open.'
    Set-Tip $cbLayout 'Auto makes a tile for every saved account. Pick a fixed grid (for example 2x1) if you usually launch fewer.'
    Set-Tip $chkRes 'Sets each game''s resolution to the largest one that fits its tile when it launches. Already-open windows are only moved, never stretched, so the mouse stays lined up.'
    Set-Tip $chkArr 'Tiles the windows when launching finishes.'

    $bArr2 = Add-Button $tWin '&Arrange now' 14 292 192 32
    Set-PrimaryButton $bArr2
    $bSave = Add-Button $tWin '&Save positions' 220 292 192 32
    $bRest = Add-Button $tWin '&Restore positions' 426 292 192 32
    Set-Tip $bSave 'Remembers where each game window that Wiz Launcher opened is, if you prefer to place them yourself.'
    Set-Tip $bRest 'Moves the windows back to the positions you saved.'
    Add-Label $tWin 'Open game windows' 14 334 200 | Out-Null
    $lbWin = New-Object System.Windows.Forms.ListBox
    $lbWin.IntegralHeight = $false; $lbWin.AccessibleName = 'Open game windows'
    $lbWin.Location = New-Object System.Drawing.Point((Px 14), (Px 354))
    $lbWin.Size = New-Object System.Drawing.Size((Px 604), (Px 70))
    $tWin.Controls.Add($lbWin)
    $script:LbWin = $lbWin

    $applyWin = {
        $script:S.Layout = [string]$script:CbLayout.SelectedItem
        $script:S.Borderless = $script:ChkBorder.Checked
        $script:S.CoverTaskbar = $script:ChkTask.Checked
        $script:S.AutoResolution = $script:ChkRes.Checked
        $script:S.ArrangeAfterLaunch = $script:ChkArr.Checked
        $script:S.PackWindows = $script:ChkPack.Checked
        Save-Settings
        Update-GridInfo
    }
    $cbLayout.Add_SelectedIndexChanged($applyWin)
    # Only picking a monitor changes the saved one. While the saved monitor is unplugged the box shows
    # the main screen, but the choice is kept for when it's back.
    $cbMon.Add_SelectedIndexChanged({
        if ($script:FillingMonitors -or $script:CbMon.SelectedIndex -lt 0) { return }
        $script:S.Monitor = $script:Screens[$script:CbMon.SelectedIndex].DeviceName
        Save-Settings
        Update-GridInfo
    })
    $chkHide.Add_CheckedChanged({
        $script:S.HideTaskbar = $script:ChkHide.Checked
        Save-Settings
        $script:TaskbarDone = $false
        Update-TaskbarHide
    })
    foreach ($c in @($chkBorder, $chkTask, $chkRes, $chkArr, $chkPack)) { $c.Add_CheckedChanged($applyWin) }

    $bArr2.Add_Click({ $n = Invoke-Arrange; Update-WindowList; Write-Log $(if ($n) { "Arranged $n window(s)." } else { 'No Wizard101 windows are open.' }) })
    $bSave.Add_Click({
        $r = Save-WindowLayout
        if ($r.Saved -eq 0) { Show-Info "No windows were saved, and any positions you saved before are unchanged. Wiz Launcher recognizes the windows it launched (their title shows the account's nickname), so launch them from here first." }
        else { Show-Info ("Saved the position of {0} window(s).{1}" -f $r.Saved, $(if ($r.Skipped) { " $($r.Skipped) window(s) that Wiz Launcher didn't open, or that were minimized, were skipped." } else { '' })) }
    })
    $bRest.Add_Click({
        $n = Restore-WindowLayout; Update-WindowList
        if ($n -eq 0) { Show-Info 'No windows were moved. Save positions first, with the windows Wiz Launcher launched.' } else { Show-Info "Restored $n window(s)." }
    })
    $tabs.Add_SelectedIndexChanged({ if ($this.SelectedTab -eq $script:TabWindows) { Update-MonitorList; Update-WindowList; Update-GridInfo } })

    # ---------------- Settings tab
    $gBin = Add-Group $tSet 'Wizard101 game folder' 14 6 604 88
    $tbBin = Add-TextBox $gBin 14 25 360
    $tbBin.Text = $script:S.BinPath
    $tbBin.AccessibleName = 'Wizard101 game folder'
    $script:TbBin = $tbBin
    $bBrowse = Add-Button $gBin 'Browse...' 384 23 98 26
    $bDetect = Add-Button $gBin 'Auto-detect' 488 23 102 26
    $binState = Add-Label $gBin '' 14 57 576
    $script:BinState = $binState

    $gLog = Add-Group $tSet 'Logging in' 14 100 604 82
    Add-Label $gLog 'Wait before typing the login (seconds):' 14 29 280 | Out-Null
    $nudWait = New-Object System.Windows.Forms.NumericUpDown
    $nudWait.Location = New-Object System.Drawing.Point((Px 300), (Px 26))
    $nudWait.Width = Px 64
    $nudWait.Minimum = 2; $nudWait.Maximum = 60
    $nudWait.Value = [int]$script:S.LoginWaitSeconds
    $gLog.Controls.Add($nudWait)
    $script:NudWait = $nudWait
    Set-Tip $nudWait 'Raise this if the login gets typed before the login screen has finished loading.'
    $chkRem = Add-Check $gLog 'Unlock automatically on this PC (skip the master password prompt)' 14 54 ([bool]$script:S.RememberKey)
    $script:ChkRemember = $chkRem
    Set-Tip $chkRem 'Windows keeps the master password for your Windows account, so anyone using this Windows login can open Wiz Launcher.'

    $gUpd = Add-Group $tSet 'Updates' 14 188 604 136
    $chkUpd = Add-Check $gUpd 'Check for Wizard101 updates before launching' 14 24 ([bool]$script:S.CheckGameUpdates)
    $chkOff = Add-Check $gUpd 'When updating Wizard101, log in to the official Wizard101 launcher for me' 14 48 ([bool]$script:S.OfficialAutoLogin)
    $chkApp = Add-Check $gUpd 'Check for new versions of Wiz Launcher when it opens' 14 72 ([bool]$script:S.CheckAppUpdates)
    Set-Tip $chkUpd 'Updates are always installed by KingsIsle''s own launcher. Wiz Launcher only checks the version and fills in the login.'
    Set-Tip $chkOff 'Uses the first account being launched.'
    Set-Tip $chkApp 'New versions come from GitHub. Wiz Launcher asks before updating, and your accounts and settings are kept.'
    $bUpdate = Add-Button $gUpd 'Check for Wizard101 update' 14 97 283 30
    $bAppUpd = Add-Button $gUpd 'Check for Wiz Launcher update' 307 97 283 30
    $script:ChkUpdates = $chkUpd; $script:ChkOfficialLogin = $chkOff; $script:ChkAppUpdates = $chkApp

    $gTools = Add-Group $tSet 'Startup and tools' 14 330 604 92
    $chkStart = Add-Check $gTools 'Launch the ticked accounts as soon as Wiz Launcher opens' 14 24 ([bool]$script:S.LaunchOnStart)
    $script:ChkStart = $chkStart
    $bShortcut = Add-Button $gTools 'Create desktop shortcut' 14 52 184 30
    $bData     = Add-Button $gTools 'Open data folder' 210 52 184 30
    $bRestore  = Add-Button $gTools 'Undo game video changes' 406 52 184 30
    Set-Tip $bRestore 'Puts back the resolution, windowed mode and window position the game had before Wiz Launcher first changed them. Other game options stay as they are.'
    Set-Tip $bData 'Your vault, settings, log and backups. Settings are saved automatically.'

    $updateBinState = {
        if (Test-WizBin $script:S.BinPath) { $script:BinState.Text = 'Wizard101 found.'; $script:BinState.ForeColor = $script:Good }
        else { $script:BinState.Text = "Wizard101 wasn't found. Click Auto-detect, or Browse and pick your Wizard101 folder."; $script:BinState.ForeColor = $script:Bad }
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
        if ($f) { $script:TbBin.Text = $f } else { Show-Error "Could not find Wizard101 automatically.`n`nClick Browse and pick the folder you installed it in. The usual place is C:\ProgramData\KingsIsle Entertainment\Wizard101 (a hidden folder - you can paste that path into the box)." }
    })
    $tbBin.Add_TextChanged({
        $b = Resolve-WizBin $script:TbBin.Text
        if ($b) { $script:S.BinPath = $b; $script:S.LastBinPath = ''; Save-Settings; $script:UpdateCache = $null }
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
        Invoke-Busy { Invoke-AppUpdate $false } $true 'Update check stopped. Nothing was changed.'
    })
    $bShortcut.Add_Click({
        try { New-DesktopShortcut; Show-Info 'Added "Wiz Launcher" to your desktop.' }
        catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
    })
    $bData.Add_Click({ New-Item -ItemType Directory -Force -Path $DataDir | Out-Null; Start-Process explorer.exe $DataDir })
    $bRestore.Add_Click({
        if ($Preview) { Show-Info 'Preview mode: nothing is changed.'; return }
        if (@([WizWin]::GetHandles()).Count -gt 0) { Show-Info 'Close all Wizard101 windows first - the game saves its settings when it closes and would undo this.'; return }
        try { $n = Restore-GameSettings } catch { Show-Error "Could not restore the game settings: $($_.Exception.Message)"; return }
        if ($n -eq 0) { Show-Info 'Nothing to undo: Wiz Launcher has not changed the game settings yet.'; return }
        if ($script:S.AutoResolution -and (Confirm-YesNo "Game video settings restored.`n`n'Set game resolution to fit' is still on, so the next launch would change them again. Turn off 'Set game resolution to fit'?")) {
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
            if (-not (Confirm-YesNo "Wizard101 has an update.`n`nInstall it now? Wiz Launcher opens the official Wizard101 launcher to download it (this can take several minutes).")) { return }
            $acct = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } }) | Select-Object -First 1
            if (-not $acct -and $script:Accounts.Count -gt 0) { $acct = $script:Accounts[0] }
            if (Invoke-GamePatch $st.Latest $acct) { Write-Log 'Wizard101 is up to date.'; Update-HeaderStatus (Get-GameUpdateStatus) }
        }
    })

    Reset-LaunchPanel

    # ---------------- startup and closing
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 3000
    $timer.Add_Tick({ if (-not $script:MainForm.IsDisposed -and $script:MainForm.Visible) { Update-AccountStatus; Update-TaskbarHide; if ($script:Tabs.SelectedTab -eq $script:TabWindows) { Update-WindowList } } })
    $script:StatusTimer = $timer

    $form.Add_Shown({
        $f = $script:MainForm
        # The .bat and the shortcut start PowerShell minimized (to hide the console), and Windows
        # hands that "minimized" on to the first window shown, so put the main window back.
        if ($f.WindowState -eq 'Minimized') { $f.WindowState = 'Normal' }
        [WizWin]::SetCaptionColor($f.Handle, $script:AccentDk.R, $script:AccentDk.G, $script:AccentDk.B)
        Restore-MainWindowPosition
        Limit-MainWindowToScreen
        $f.Activate()
        Write-Log "Wiz Launcher $AppVersion ready."
        foreach ($n in $script:StartupNotes) { Write-Log $n }
        if ($script:S.JustUpdatedFrom) {
            Write-Log "Wiz Launcher was updated from $($script:S.JustUpdatedFrom) to $AppVersion."
            $script:S.JustUpdatedFrom = ''; Save-Settings
        }
        if ($script:S.UpdateFailed) {
            $bad = $script:S.UpdateFailed
            $script:S.UpdateFailed = ''; Save-Settings
            Write-Log "Wiz Launcher $bad didn't start on this PC, so version $AppVersion was put back."
            Show-Info "Wiz Launcher $bad didn't start on this PC, so Wiz Launcher went back to version $AppVersion. Nothing else was changed.`n`nIt won't offer $bad again. If a newer version comes out, it will be offered as usual."
        }
        if ($AppUpdateTestUrl) { Write-Log "Testing: updates come from $AppUpdateTestUrl (WIZ_UPDATE_URL)." }
        if ($Preview) { Write-Log 'Preview mode: made-up accounts, nothing is saved and launching is turned off.'; $script:HeaderSub.Text = 'Preview - made-up accounts'; return }
        if (-not $script:S.ShortcutOffered) {
            $script:S.ShortcutOffered = $true
            Save-Settings
            if (Confirm-YesNo 'Add a "Wiz Launcher" shortcut to your desktop?') {
                try { New-DesktopShortcut } catch { Show-Error "Could not create the shortcut: $($_.Exception.Message)" }
            }
        }
        $script:StatusTimer.Start()
        # A game window can be left unclickable if Wiz Launcher was closed by force while it was typing a login.
        foreach ($h in @([WizWin]::GetHandles())) { [void][WizWin]::EnableWindow($h, $true) }
        if (-not $script:S.BinPath) {
            Write-Log "Wizard101 wasn't found. Set the game folder on the Settings tab."
            $script:Tabs.SelectedTab = $script:TabSettings
            # a newer Wiz Launcher may find it
            if ($script:S.CheckAppUpdates) { Invoke-Busy { Invoke-AppUpdate $true } $true 'Update check stopped. Nothing was changed.' }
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
        if ($script:S.CheckAppUpdates) {
            Invoke-Busy { Invoke-AppUpdate $true } $true 'Update check stopped. Nothing was changed.'
            if ($script:BusyStopped) { return }       # Stop also means "don't auto-launch now"
        }
        if ($script:CloseAfterBusy) { return }
        if ($script:S.LaunchOnStart) {
            $sel = @(foreach ($it in $script:Lv.Items) { if ($it.Checked) { $script:Accounts[$it.Index] } })
            if ($sel.Count -gt 0) { Write-Log 'Launching the ticked accounts (you can turn this off on the Settings tab)...'; Invoke-Launch $sel $false }
        }
    })
    # Esc while dragging an account in the picture puts it back
    $form.KeyPreview = $true
    $form.Add_KeyDown({ if ($_.KeyCode -eq 'Escape' -and $script:Drag) { Stop-PictureDrag $false; $_.Handled = $true } })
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
        try { Stop-TaskbarHide } catch { }
        try { if ($script:Strip) { $script:Strip.Form.Dispose() } } catch { }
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
    Update-GoButton
}

function Get-SelectedAccount {
    if ($script:Lb.SelectedIndices.Count -eq 0) { return -1 }
    return [int]$script:Lb.SelectedIndices[0]
}
# The account highlighted on the Launch tab, or $null
function Get-LaunchSelection {
    if ($script:Lv.SelectedIndices.Count -eq 0) { return $null }
    return $script:Accounts[[int]$script:Lv.SelectedIndices[0]]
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
# A renamed account keeps its tick, its place on the screen, its saved window position and its open window.
function Rename-AccountRefs([string]$old, [string]$new) {
    $script:S.Checked = @($script:S.Checked | ForEach-Object { if ($_ -eq $old) { $new } else { $_ } })
    foreach ($k in 'SavedLayout', 'Placed') {
        $h = $script:S[$k]
        if ($h.ContainsKey($old)) { $v = $h[$old]; $h.Remove($old); $h[$new] = $v }
    }
    foreach ($h in [WizWin]::GetHandles()) { if ((Get-WindowLabel $h) -eq $old) { Set-WindowLabel $h $new } }
    $script:Stage.Remove($old)
    if ($script:LoginState.ContainsKey($old)) { $script:LoginState[$new] = $script:LoginState[$old]; $script:LoginState.Remove($old) }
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
    Update-GoButton
    Update-AccountStatus
    Update-GridInfo
}

# What the Status column says about an account whose game window is open. Wiz Launcher can't see
# whether the game accepted a login, so it only says what it did itself.
function Get-StatusText([string]$label) {
    switch ($script:LoginState[$label]) {
        'sent' { 'Login sent' }
        'unfinished' { if ($script:Busy) { 'Logging in...' } else { 'Login not sent' } }
        default { 'Open' }
    }
}
# What a launch is doing with each account right now ('' = nothing). 'Failed' stays until the next launch.
$script:Stage = @{}
function Set-Stage([string]$label, [string]$text) {
    if ($text) { $script:Stage[$label] = $text } else { $script:Stage.Remove($label) }
    Update-AccountStatus
}

# Status of every account (a coloured dot and words), plus the header line.
function Update-AccountStatus {
    if (-not $script:Lv -or $script:Lv.IsDisposed) { return }
    $open = Get-OpenLabels
    $running = 0
    foreach ($it in $script:Lv.Items) {
        $label = $script:Accounts[$it.Index].Label
        $isOpen = $open -contains $label
        if ($isOpen) { $running++ }
        $txt = $script:Stage[$label]
        if ($txt -eq 'Failed' -and $isOpen) { $txt = $null }
        if (-not $txt) { $txt = if ($isOpen) { Get-StatusText $label } else { 'Not running' } }
        $col = switch ($txt) {
            'Not running' { $script:Muted } 'Waiting' { $script:Muted }
            'Login sent' { $script:Good } 'Open' { $script:Good }
            'Failed' { $script:Bad } 'Login not sent' { $script:Bad }
            default { $script:Warn }
        }
        $full = '{0} {1}' -f [string][char]$(if ($txt -eq 'Not running') { 0x25CB } else { 0x25CF }), $txt      # hollow / solid dot
        $cell = $it.SubItems[1]
        if ($cell.Text -ne $full) { $cell.Text = $full; $cell.ForeColor = $col }
    }
    if ($script:RunningCount -ne $running -and $script:GridPreview) { $script:GridPreview.Invalidate() }
    $script:RunningCount = $running
    Update-HeaderStatus $null
}

# The big button says how many accounts it will launch.
function Update-GoButton {
    if (-not $script:BtnGo -or $script:Busy) { return }
    $n = 0
    foreach ($it in $script:Lv.Items) { if ($it.Checked) { $n++ } }
    $go = $script:BtnGo
    if ($n -gt 0) {
        $go.Text = '&Launch {0} account{1}' -f $n, $(if ($n -eq 1) { '' } else { 's' })
        $go.BackColor = $script:Accent; $go.ForeColor = [System.Drawing.Color]::White
        $go.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($script:Accent, 0.25)
    } else {
        $go.Text = if ($script:Accounts.Count) { 'Tick an account to launch' } else { 'Add an account first' }
        $go.BackColor = [System.Drawing.Color]::FromArgb(228, 228, 234); $go.ForeColor = $script:Muted
        $go.FlatAppearance.MouseOverBackColor = $go.BackColor
    }
}

# The progress box on the Launch tab, and the strip above the games while launching.
# $kind: idle, busy, good, warn or bad. $done = 0..1, or -1 for no progress bar.
function Set-LaunchPanel([string]$kind, [string]$title, [string]$sub = '', [double]$done = -1) {
    $p = $script:Panel
    if (-not $p) { return }
    $p.Kind = $kind
    $c = switch ($kind) {
        'good' { @([System.Drawing.Color]::FromArgb(230, 244, 236), [System.Drawing.Color]::FromArgb(20, 108, 60)) }
        'bad'  { @([System.Drawing.Color]::FromArgb(253, 236, 236), $script:Bad) }
        'warn' { @([System.Drawing.Color]::FromArgb(253, 245, 226), $script:Warn) }
        'busy' { @($script:Lilac, $script:AccentDk) }
        default { @([System.Drawing.Color]::FromArgb(245, 245, 248), $script:Muted) }
    }
    $p.Box.BackColor = $c[0]; $p.Title.ForeColor = $c[1]
    $p.Bar.BackColor = if ($kind -eq 'busy') { $script:Accent } else { $c[1] }
    $p.Sub.ForeColor = $script:Muted
    $p.Title.Text = $title; $p.Sub.Text = $sub
    $p.Track.Visible = $done -ge 0
    if ($done -ge 0) { $p.Fill.Width = [int]($p.Track.Width * [math]::Min(1.0, $done)) }
    $p.Retry.Visible = $kind -eq 'bad'
    if ($script:Strip -and $script:Strip.Form.Visible) { Update-Strip $kind $title }
}
function Reset-LaunchPanel { Set-LaunchPanel 'idle' 'Ready to launch' 'Double-click an account to launch just that one. Right-click for more.' }

# With the games tiled over the whole screen, Wiz Launcher itself is often covered. This strip stays
# on top of them, at the top of the games' monitor, with the progress and a Stop button.
function Show-Strip {
    if (-not $script:Panel) { return }
    if (-not $script:Strip) {
        $f = New-Object WizStrip
        $f.FormBorderStyle = 'None'; $f.ShowInTaskbar = $false; $f.StartPosition = 'Manual'; $f.Text = 'Wiz Launcher progress'
        $f.Font = $script:UiFont; $f.BackColor = $script:AccentDk
        $f.ClientSize = New-Object System.Drawing.Size((Px 420), (Px 40))
        $line = New-Object System.Windows.Forms.Panel
        $line.Dock = 'Bottom'; $line.Height = Px 2; $line.BackColor = $script:Gold
        $t = New-Object System.Windows.Forms.Label
        $t.AutoEllipsis = $true; $t.TextAlign = 'MiddleLeft'; $t.ForeColor = [System.Drawing.Color]::White; $t.Font = $script:UiBold; $t.UseMnemonic = $false
        $t.Location = New-Object System.Drawing.Point((Px 12), (Px 6)); $t.Size = New-Object System.Drawing.Size((Px 290), (Px 26))
        $b = Add-Button $f 'Stop' 308 6 102 26
        Set-PrimaryButton $b
        $b.Font = $script:UiFont
        $b.Add_Click({
            if ($script:Busy) { Request-Stop; return }
            $script:Strip.Form.Hide()
            if ($script:MainForm.WindowState -eq 'Minimized') { $script:MainForm.WindowState = 'Normal' }
            $script:MainForm.Activate()
        })
        $f.Controls.AddRange(@($line, $t))
        $tm = New-Object System.Windows.Forms.Timer
        $tm.Interval = 4000
        $tm.Add_Tick({ $script:Strip.Timer.Stop(); $script:Strip.Form.Hide() })
        $script:Strip = @{ Form = $f; Text = $t; Button = $b; Timer = $tm }
    }
    $script:Strip.Timer.Stop()
    $a = (Get-TargetScreen).Bounds
    $f = $script:Strip.Form
    $f.Location = New-Object System.Drawing.Point(($a.X + [int](($a.Width - $f.Width) / 2)), ($a.Y + (Px 6)))
    Update-Strip 'busy' $script:Panel.Title.Text
    if (-not $f.Visible) { $f.Show() }
}
function Update-Strip([string]$kind, [string]$title) {
    $st = $script:Strip
    $st.Text.Text = $title
    $st.Button.Text = if ($kind -eq 'busy') { 'Stop' } else { 'Show details' }
    $st.Button.BackColor = if ($kind -eq 'busy') { $script:Bad } else { $script:Accent }
    $st.Button.FlatAppearance.MouseOverBackColor = [System.Windows.Forms.ControlPaint]::Light($st.Button.BackColor, 0.2)
    if ($kind -eq 'good') { $st.Timer.Start() }                      # goes away by itself
    elseif ($kind -eq 'warn' -or $kind -eq 'idle') { $st.Form.Hide() }
}
function Request-Stop {
    if ($script:Busy -and $script:BusyCanStop -and -not $script:CancelRequested) { $script:CancelRequested = $true; Write-Log 'Stopping...' }
}

# Header band: purple gradient, a few faint stars and a gold line.
function Show-Header($g, $r) {
    if ($r.Width -le 0 -or $r.Height -le 0) { return }
    $b = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $script:AccentDk, $script:Accent, 0.0)
    $g.FillRectangle($b, $r); $b.Dispose()
    $g.SmoothingMode = 'AntiAlias'
    $star = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(110, 176, 156, 236))
    foreach ($s in @(@(420, 14, 5), @(452, 38, 3), @(500, 10, 3), @(560, 44, 4), @(612, 12, 6))) {
        $x = Px $s[0]; $y = Px $s[1]; $d = Px $s[2]; $i = $d * 0.28
        $pts = [System.Drawing.PointF[]]@(
            (New-Object System.Drawing.PointF($x, ($y - $d))), (New-Object System.Drawing.PointF(($x + $i), ($y - $i))),
            (New-Object System.Drawing.PointF(($x + $d), $y)), (New-Object System.Drawing.PointF(($x + $i), ($y + $i))),
            (New-Object System.Drawing.PointF($x, ($y + $d))), (New-Object System.Drawing.PointF(($x - $i), ($y + $i))),
            (New-Object System.Drawing.PointF(($x - $d), $y)), (New-Object System.Drawing.PointF(($x - $i), ($y - $i))))
        $g.FillPolygon($star, $pts)
    }
    $star.Dispose()
    $gold = New-Object System.Drawing.SolidBrush $script:Gold
    $g.FillRectangle($gold, 0, ($r.Height - (Px 2)), $r.Width, (Px 2)); $gold.Dispose()
}

# Header subtitle: accounts, running windows and the game version state.
function Update-HeaderStatus($st) {
    if ($Preview -or -not $script:HeaderSub) { return }
    if ($st) {
        $script:GameState = if (-not $script:S.BinPath) { "Wizard101 not found" }
            elseif ($st.Error) { 'update check unavailable' }
            elseif ($st.Unknown) { 'game version unknown' }
            elseif ($st.UpToDate) { 'Wizard101 up to date' }
            else { 'Wizard101 update available' }
    }
    $parts = @(('{0} account{1}' -f $script:Accounts.Count, $(if ($script:Accounts.Count -eq 1) { '' } else { 's' })))
    if ($script:RunningCount) { $parts += "$($script:RunningCount) open" }
    if ($script:GameState) { $parts += $script:GameState }
    $script:HeaderSub.Text = $parts -join '  |  '
}

# Fills the Monitor box with the screens connected right now and shows the one the grid uses.
function Update-MonitorList {
    $script:FillingMonitors = $true
    try {
        $script:Screens = @([System.Windows.Forms.Screen]::AllScreens)
        $use = (Get-TargetScreen).DeviceName
        $script:CbMon.Items.Clear()
        for ($i = 0; $i -lt $script:Screens.Count; $i++) {
            $s = $script:Screens[$i]
            [void]$script:CbMon.Items.Add(('{0}: {1}x{2}{3}' -f ($i + 1), $s.Bounds.Width, $s.Bounds.Height, $(if ($s.Primary) { ' (main)' } else { '' })))
            if ($s.DeviceName -eq $use) { $script:CbMon.SelectedIndex = $i }
        }
    } finally { $script:FillingMonitors = $false }
}

function Update-WindowList {
    $lines = @(foreach ($h in [WizWin]::GetHandles()) {
        $c = [WizWin]::GetClientSize($h); $l = Get-WindowLabel $h
        if (-not $l) { $l = '{0} (not launched by Wiz Launcher)' -f [WizWin]::GetTitle($h) }
        '{0}  -  {1}' -f $l, $(if ([WizWin]::IsIconic($h)) { 'minimized' } else { '{0}x{1}' -f $c[0], $c[1] })
    }) | Sort-Object
    $lines = @($lines)
    if ($lines.Count -eq 0) { $lines = @('No Wizard101 windows are open.') }
    if (($lines -join "`n") -eq (@($script:LbWin.Items) -join "`n")) { return }       # no flicker while nothing changes
    $script:LbWin.Items.Clear()
    $script:LbWin.Items.AddRange([object[]]$lines)
    if ($script:GridPreview) { $script:GridPreview.Invalidate() }        # the picture shows the open windows too
}

# The first two accounts that overlap by more than a sliver because of where you put them, or $null:
# both have their own place, or one has and both are open.
function Get-PlacedOverlap($items) {
    $own = @($items | Where-Object { $_.Label })
    for ($i = 0; $i -lt $own.Count; $i++) {
        for ($j = $i + 1; $j -lt $own.Count; $j++) {
            $o = $own[$i]; $q = $own[$j]
            $n = @($o, $q | Where-Object { $script:S.Placed.ContainsKey($_.Label) }).Count
            if ($n -eq 0 -or ($n -eq 1 -and -not ($o.Open -and $q.Open))) { continue }
            if ((Get-Coverage $o.X $o.Y $o.W $o.H $q) -gt 0.02) { return @($o.Label, $q.Label) }
        }
    }
}

# The line under the picture of the grid, and the picture itself.
function Update-GridInfo {
    if (-not $script:GridInfo) { return }
    $cells = @(Get-Cells (Get-GridCount))
    $c = $cells[0]
    $res = Get-BestResolution $c.W $c.H
    $own = Get-PlacedCount
    $n = $script:Accounts.Count - $own       # accounts that use the grid
    $txt = '{0} x {1} grid, games at {2}x{3}.' -f $c.Cols, $c.Rows, $res.W, $res.H
    if (-not $res.Fits) { $txt = "Windows overlap a little: the game's smallest size is {0}x{1}. They all stay on the screen." -f $res.W, $res.H }
    elseif (-not $script:S.AutoResolution) { $txt = '{0} x {1} grid. {2}x{3} is the best game resolution for it.' -f $c.Cols, $c.Rows, $res.W, $res.H }
    if ($own) { $txt += ' {0} placed by you.' -f $own }
    if ($n -gt $cells.Count) { $txt += " There are $n accounts for $($cells.Count) tile$(if ($cells.Count -ne 1) { 's' }), so some share a tile." }
    $items = @(Get-PictureItems)
    $clash = Get-PlacedOverlap $items
    if ($clash) {
        $min = Get-BestResolution 1 1
        $txt = '{0} and {1} overlap.' -f $clash[0], $clash[1]
        if ($res.W * $res.H -gt $min.W * $min.H) { $txt += ' For smaller games, pick a layout with more tiles before you launch.' }
    }
    $script:GridInfo.Text = $txt
    $script:GridInfo.ForeColor = if (-not $clash -and $res.Fits -and $n -le $cells.Count) { $script:Muted } else { $script:Warn }
    $script:LnkGrid.Visible = $own -gt 0
    $script:GridPreview.AccessibleName = 'Picture of the grid'
    $script:GridPreview.AccessibleDescription = $txt + ' ' + (@($items | Where-Object { $_.Label } | ForEach-Object { '{0} at {1}, {2}.' -f $_.Label, $_.X, $_.Y }) -join ' ')
    $script:GridPreview.Invalidate()
}

# How the picture maps to the screen: screen position = (picture position - offset) / K
function Get-PictureScale {
    $b = (Get-TargetScreen).Bounds
    $w = $script:GridPreview.ClientSize.Width; $h = $script:GridPreview.ClientSize.Height
    $k = [math]::Min($w / $b.Width, $h / $b.Height)
    return @{ K = $k; X = $b.X - ($w - $b.Width * $k) / 2 / $k; Y = $b.Y - ($h - $b.Height * $k) / 2 / $k }
}
$script:Picture = @()      # what was drawn last
$script:LastDropped = ''
$script:Drag = $null       # the account being dragged in the picture
function Get-PictureItemAt([int]$mx, [int]$my) {
    $s = Get-PictureScale
    $x = $s.X + $mx / $s.K; $y = $s.Y + $my / $s.K
    for ($i = $script:Picture.Count - 1; $i -ge 0; $i--) {
        $p = $script:Picture[$i]
        if ($p.Label -and $x -ge $p.X -and $x -lt $p.X + $p.W -and $y -ge $p.Y -and $y -lt $p.Y + $p.H) { return $p }
    }
}
function Start-PictureDrag([int]$mx, [int]$my) {
    if ($script:Busy) { return }
    $p = Get-PictureItemAt $mx $my
    if (-not $p) { return }
    $others = @($script:Picture | Where-Object { $_ -ne $p })
    # Accounts it already lies on aren't swapped with: a small move away from them is just a move.
    $swap = @($others | Where-Object { (Get-Coverage $p.X $p.Y $p.W $p.H $_) -lt 0.7 })
    $script:Drag = @{ Item = $p; Others = $others; Swap = $swap; MX = $mx; MY = $my; X = $p.X; Y = $p.Y; Target = $null; Moving = $false }
}
function Move-PictureDrag([int]$mx, [int]$my, [bool]$down) {
    $d = $script:Drag
    if (-not $d) {
        $script:GridPreview.Cursor = if (Get-PictureItemAt $mx $my) { [System.Windows.Forms.Cursors]::SizeAll } else { [System.Windows.Forms.Cursors]::Default }
        return
    }
    if (-not $down) { Stop-PictureDrag $false; return }
    # a plain click with a shaky hand isn't a drag
    if (-not $d.Moving -and [math]::Abs($mx - $d.MX) -lt (Px 4) -and [math]::Abs($my - $d.MY) -lt (Px 4)) { return }
    $d.Moving = $true
    $s = Get-PictureScale
    $xy = Get-SnappedPlace ($d.Item.X + ($mx - $d.MX) / $s.K) ($d.Item.Y + ($my - $d.MY) / $s.K) $d.Item.W $d.Item.H $d.Others ((Px 6) / $s.K)
    $d.X = $xy[0]; $d.Y = $xy[1]
    $d.Target = Get-SwapTarget $d.X $d.Y $d.Item.W $d.Item.H $d.Swap
    # closer to where it came from than to the other one: just a move
    if ($d.Target -and [math]::Abs($d.X - $d.Item.X) + [math]::Abs($d.Y - $d.Item.Y) -lt [math]::Abs($d.X - $d.Target.X) + [math]::Abs($d.Y - $d.Target.Y)) { $d.Target = $null }
    $script:GridInfo.ForeColor = $script:Muted
    $script:GridInfo.Text = if ($d.Target) { "Let go to swap $($d.Item.Label) and $($d.Target.Label)." } else { "Let go to put $($d.Item.Label) here." }
    $script:GridPreview.Invalidate()
}
# $drop: the mouse button was released; otherwise the drag was interrupted and nothing changes.
function Stop-PictureDrag([bool]$drop) {
    $d = $script:Drag
    $script:Drag = $null
    if (-not $d -or -not $d.Moving) { return }
    if ($drop -and -not $script:Busy) { Complete-Drop $d.Item $d.X $d.Y $d.Target }
    Update-GridInfo
}

# Draws the monitor with the game windows where Arrange will put them, true to scale.
function Show-GridPreview($g) {
    $scr = Get-TargetScreen
    $b = $scr.Bounds; $wa = $scr.WorkingArea
    $s = Get-PictureScale
    $rect = { param($x, $y, $rw, $rh) New-Object System.Drawing.RectangleF([single](($x - $s.X) * $s.K), [single](($y - $s.Y) * $s.K), [single]($rw * $s.K), [single]($rh * $s.K)) }
    $dark = New-Object System.Drawing.SolidBrush $script:AccentDk
    $bar = New-Object System.Drawing.SolidBrush $script:Muted
    $fill = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(232, $script:Lilac))
    $dot = New-Object System.Drawing.SolidBrush $script:Good
    $small = New-Object System.Drawing.Font('Segoe UI', 7.5)
    $bold = New-Object System.Drawing.Font('Segoe UI Semibold', 8.5)
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.Alignment = 'Center'; $fmt.Trimming = 'EllipsisCharacter'; $fmt.FormatFlags = 'NoWrap'
    $pen = New-Object System.Drawing.Pen($script:Accent, [single](Px 1))
    $warnPen = New-Object System.Drawing.Pen($script:Warn, [single](Px 1))
    $gold = New-Object System.Drawing.Pen($script:Gold, [single](Px 2))
    try {
        $g.FillRectangle($bar, (& $rect $b.X $b.Y $b.Width $b.Height))              # the taskbar is what the work area leaves out
        $g.FillRectangle($dark, (& $rect $wa.X $wa.Y $wa.Width $wa.Height))
        $drag = if ($script:Drag -and $script:Drag.Moving) { $script:Drag } else { $null }
        if ($drag) {
            $held = $drag.Item.PSObject.Copy(); $held.X = $drag.X; $held.Y = $drag.Y; $held.Name = $held.Label
            $items = @($drag.Others) + @($held)
        } else { $items = @(Get-PictureItems); $script:Picture = $items }
        $open = Get-OpenLabels
        foreach ($p in $items) {
            $r = & $rect $p.X $p.Y $p.W $p.H
            $g.FillRectangle($fill, $r)
            $line = if ($drag -and ($p -eq $held -or $p -eq $drag.Target)) { $gold } elseif ($p.Overlap) { $warnPen } else { $pen }
            $g.DrawRectangle($line, $r.X, $r.Y, $r.Width, $r.Height)
            $name = $p.Name; $a = $p.Label
            $gw = $p.W; $gh = $p.H                     # the game picture, without a title bar
            if (-not $script:S.Borderless) { $gw -= (Px 16); $gh -= (Px 39) }
            $mid = $r.Y + $r.Height / 2
            $g.DrawString($name, $bold, $dark, (New-Object System.Drawing.RectangleF($r.X, [single]($mid - (Px 15)), $r.Width, [single](Px 16))), $fmt)
            if ($r.Height -ge (Px 40)) { $g.DrawString(('{0}x{1}' -f $gw, $gh), $small, $dark, (New-Object System.Drawing.RectangleF($r.X, [single]($mid + (Px 1)), $r.Width, [single](Px 14))), $fmt) }
            if ($a -and $open -contains $a) { $g.SmoothingMode = 'AntiAlias'; $g.FillEllipse($dot, [single]($r.X + (Px 5)), [single]($r.Y + (Px 5)), [single](Px 8), [single](Px 8)); $g.SmoothingMode = 'Default' }
        }
    } finally { foreach ($d in @($dark, $bar, $fill, $dot, $small, $bold, $fmt, $pen, $warnPen, $gold)) { if ($d) { $d.Dispose() } } }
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
# Keeps the whole window (title bar included) on its screen.
function Limit-MainWindowToScreen {
    $f = $script:MainForm
    $wa = [System.Windows.Forms.Screen]::FromControl($f).WorkingArea
    # A small screen with large text: make the window shorter and let the tabs scroll.
    if ($f.Height -gt $wa.Height) {
        foreach ($t in $script:Tabs.TabPages) { $t.AutoScroll = $true }
        $f.Height = $wa.Height
    }
    $x = [math]::Max($wa.Left, [math]::Min($f.Left, $wa.Right - $f.Width))
    $y = [math]::Max($wa.Top, [math]::Min($f.Top, $wa.Bottom - $f.Height))
    if ($x -ne $f.Left -or $y -ne $f.Top) { $f.Location = New-Object System.Drawing.Point($x, $y) }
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
        # (another copy holds the lock: after an update that can only be a working copy, so report in)
        if (-not $owned) { Send-UpdateStarted; Show-Info 'Wiz Launcher is already open - look for it on the taskbar.'; return }
    }

    Import-Settings
    Start-LogFile
    Initialize-Ui
    if (-not (Initialize-Vault)) { Send-UpdateStarted; return }      # cancelled by the user: not a failed update
    $main = New-MainForm
    Update-AccountList
    Send-UpdateStarted      # after an update: tell the previous copy this one works
    [void]$main.ShowDialog()
} catch {
    $more = ''
    if ($Restarted -and -not $script:UpdateSignalled -and (Test-UpdateWatched)) { $more = "`n`nThis version was just installed by an update. When you close this message, Wiz Launcher goes back to the previous version." }
    elseif ([IO.File]::Exists((Join-Path $DataDir 'update\previous\WizLauncher.ps1'))) { $more = "`n`nThe version you had before the last update is saved in %APPDATA%\WizLauncher\update\previous - copy its two files into the Wiz Launcher folder to go back." }
    Show-Error ("Wiz Launcher hit an error:`n`n{0}`n`nLine {1}{2}" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber, $more)
} finally {
    if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch { } }
}
# After installing an update: wait (hidden) until the new version is up, or put this one back.
if ($script:UpdateChild) { Confirm-UpdateStarted }
[WizVault]::Forget()
# end of WizLauncher.ps1
