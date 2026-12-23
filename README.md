# Wiz Launcher

A small Windows launcher for running several Wizard101 accounts at once (US servers).
It's written in plain PowerShell, so there's nothing to install, and it doesn't use WizWalker.

## Features

- **Quick Launch**: starts the game straight at the login screen and skips the patcher
  (`WizardGraphicalClient.exe -L login.us.wizard101.com 12000`).
- **Launch + log in**: starts each ticked account and types its username and password into that
  window. It sends the same key presses you would type: no memory reading, no hooks, no bots.
- **Accounts**: add, edit, delete and reorder. Logins are stored encrypted with a master password
  (AES-256-CBC + HMAC-SHA256, key from PBKDF2-SHA256 with 200,000 iterations). An optional
  "unlock automatically on this PC" setting keeps the master password protected by Windows (DPAPI).
- **Window grid**: Auto, 2x1, 1x2, 2x2, 3x2, 2x3, 3x3, 4x3 and 4x4 layouts, a choice of monitor, and
  optional borderless windows.
- **Auto-resolution**: before each account starts, it sets the game's own resolution (in `Bin\config.xml`
  and `Bin\preferences.xml`) to the largest size the game supports that fits the grid cell. Windows are
  never stretched, so the mouse stays lined up. The original files are backed up the first time, and
  **Settings → Undo** restores them.
- **Save / Restore layout**: remembers where each labeled window was.
- **Game update check**: before every launch it asks KingsIsle's patch server which game build is current
  and compares it with `Bin\revision.dat`. If the game is behind, it opens the official Wizard101 launcher,
  logs in there with the first account you're launching (filling the username and password boxes and
  pressing Login), waits for the patch to finish, then closes it and carries on launching. If the official
  launcher starts the game for that account when it's done, that window is kept and counted as launched.
  Patching is always done by KingsIsle's own launcher; Wiz Launcher never downloads or changes game files
  itself. Turn the check or the automatic login off, or run the check by hand, on the **Settings** tab.

After a client has logged in, Wiz Launcher does nothing else to it.

## Use

1. Download or clone this repo.
2. Double-click **`Wiz Launcher.bat`**. On first run you choose a master password and can add a desktop shortcut.
3. Add accounts on the **Accounts** tab (you can paste from a password manager).
4. Tick accounts on the **Launch** tab and click **Launch + log in**.

Launching starts the game client directly, which skips KingsIsle's patcher, so Wiz Launcher checks for
game updates first (see above). If an update is found while game windows are open, close them and launch
again: the update can't install while the game is running.

## Where data is kept

Everything personal stays on your PC in `%APPDATA%\WizLauncher` and is never part of this repo:

| File | Contents |
|---|---|
| `vault.dat` | Accounts, encrypted with the master password |
| `settings.json` | Options, saved window layout, optional Windows-protected master password |
| `backup\` | Copies of the game's `config.xml` / `preferences.xml` from before the first change |

## Settings worth knowing

- **Wait before typing the login**: raise this if the login gets typed before the login screen has loaded.
- **How keys are sent**: `KeyPress` (default) works with the current client. `Char` is the older WizWalker-style method.

## legacy/

Earlier, simpler versions kept for reference:

- `wiz-multi.ps1` and its `.bat` files: the command-line multi-account launcher. Logins are saved with
  Windows DPAPI in `%APPDATA%\WizMulti`. Wiz Launcher imports these on first run.
- `wiz-paste.ahk`: an AutoHotkey v2 script that makes Ctrl+V type the clipboard into the Wizard101 window.

## Note

Wizard101 and KingsIsle's terms apply to any third-party tool. This one only launches the client,
types your login and moves windows, but use it at your own judgment.
