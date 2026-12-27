# Changelog

The version is shown in Wiz Launcher's window title.

## 0.5.0 - 2026-12-27

A new look, and it's easier to see what's going on.

- **Status for every account:** a coloured dot shows Waiting, Typing login, Login sent or Failed while accounts launch.
- **Progress above the games:** a small strip with a Stop button stays on top while launching, and goes away when it's done.
- **A picture of your grid** on the Windows tab shows which account goes where, true to scale.
- The big button says how many accounts it will launch, and "Try again" starts just the ones that failed.
- When an update for Wiz Launcher is ready, there's a gold link at the top right.
- Clearer names: Launch selected only, Open game without login, Save positions and Restore positions.
- Small overlaps on 1920x1080 screens are now a note instead of a red warning.
- Alt shortcuts, Enter to launch the highlighted account, and names for screen readers.
- The window is shorter, and scrolls on small screens with large text.

## 0.4.2 - 2026-12-27

- **Hide the taskbar while playing** (new, off by default, on the Windows tab). Your own taskbar setting comes back when the last game closes.
- Wiz Launcher opens even if the game's drive is unplugged, and finds the game again when it's back.
- If your accounts or settings file is missing or damaged, the backup is used instead of starting from scratch.
- "Forgot it?" changes nothing until you've chosen a new password.
- Pressing Stop during a login no longer leads to the same account opening twice. Right-click an account to restart it and log in again.
- Status now says "Login sent", because Wiz Launcher can't see whether the game accepted the login.
- Save layout keeps the positions of accounts that aren't open.
- The Monitor box no longer switches to another screen by itself.
- Arrange windows no longer swaps windows on small grids.
- Undo game video changes leaves your other game options alone.
- If an update can't be installed, your current version is always put back complete.

## 0.4.1 - 2026-12-25

- Safer updates: a new version is installed only if it will start on your PC, and if it still doesn't start, Wiz Launcher goes back to your previous version by itself.
- The update window shows what's new in a scrolling box, with three choices: Update now, Not now (ask next time) or Skip this version.
- Updates no longer freeze the window on a slow or blocked network, and the messages say clearly what went wrong.
- Windows that don't fit their tiles (for example 3 or 4 accounts on a 1920x1080 screen) now stay on the screen instead of running off the bottom.
- Auto layout now suits the screen's shape: rows on a tall screen, more columns on an ultrawide. New layouts: 3x1, 1x3 and 4x2.
- Keep windows together now uses the windows' real size, so they no longer overlap or leave gaps when a game runs at a different size.
- Accounts you close so a Wizard101 update can install are launched again afterwards.
- Long tooltips wrap, the "Checking..." button no longer looks like an error, and the window always fits on the screen.
- Changing the master password lets you try again if you mistype the current one, and the backup copy of your logins now uses the new password too.

## 0.4.0 - 2026-12-25

- **Wiz Launcher updates itself.** When it opens it checks GitHub for a newer version, shows what's new and asks before updating. It checks the download arrived complete, keeps your previous version in `%APPDATA%\WizLauncher\update\previous`, and restarts by itself. Accounts and settings are kept. There's also a **Check for Wiz Launcher update** button, and a setting to turn the check off. Saying No skips that version until a newer one comes out.
- **Keep windows together** (new, on by default): the game windows sit edge to edge and the spare space goes to the screen edges, instead of gaps between the windows. Wizard101 only runs at fixed resolutions, so windows are usually a little smaller than their tile (for example 1366x768 in a 1440x810 tile on a 2880x1620 laptop).
- Settings tab: game and Wiz Launcher updates are now together in one "Updates" box.

## 0.3.0 - 2026-12-25

A clean-up after a ten-part review of the whole app.

**New look**
- Purple header with the game icon, the account count, how many are running and whether Wizard101 is up to date.
- Status column on the Launch tab ("Running"), a coloured activity log and a status bar.
- Settings grouped into boxes; labels size themselves so nothing overlaps or gets cut off.
- The main window opens where you left it, and no longer starts minimized.

**Launching**
- **Stop** button: the Launch button turns into Stop while launching or installing an update.
- Progress in the log and title ("Launching Alt 1 (2 of 4)") and a clear summary at the end.
- Each login goes to the game window of the process Wiz Launcher just started, never to another game window.
- Wiz Launcher no longer freezes if a game window hangs while the login is typed.
- Accounts that are already open are skipped before the update check, so a launch with everyone open just re-arranges.
- New option: launch the ticked accounts as soon as Wiz Launcher opens (one-click start).
- Double-clicking an empty part of the list no longer launches the last selected account.
- The tick boxes are saved as soon as you change them.

**Game updates**
- The update check runs in the background, so the window never freezes, and gives up after 6 seconds.
- An installed build newer than the server's counts as up to date; an unreadable one no longer causes an endless "update".
- If game windows are open when an update is found, you can close them and click Retry instead of starting over.
- The password box in KingsIsle's launcher is checked to be masked before anything is typed into it.
- Only KingsIsle launcher processes from your own Wizard101 folder are closed.
- Steam installs ask whether to wait for Steam or launch anyway.

**Accounts and safety**
- Only one copy of Wiz Launcher can run at a time (two copies could overwrite each other's accounts).
- vault.dat and settings.json are saved safely (written to a temp file first, previous copy kept as .bak).
- A damaged vault is recognised as damaged (not "wrong password"), with an offer to use the backup.
- "Forgot it?" on the unlock screen lets you start over; the old file is kept, never deleted.
- Master password confirmation is case-sensitive, and new master passwords need at least 8 characters.
- Changing the master password is one dialog and keeps "unlock automatically" as it was.
- New accounts get a nickname like "Account 2" instead of falling back to the username.
- Editing an account no longer shows the saved password (leave it empty to keep it).
- The old wiz-multi login files can be deleted after they're imported.
- Saving after an edit is instant (the vault key is kept in memory after unlocking).

**Windows and compatibility**
- Works on .NET Framework 4.5+ (no longer needs 4.7.2), and restarts itself correctly if opened with PowerShell 7, 32-bit PowerShell or Windows Terminal.
- Folders with [ ] in their name work; Steam libraries on other drives are found; you can pick the Wizard101 folder or its Bin folder.
- With more windows than tiles, every window is still arranged (extras share a tile) and the log says so.
- Restore layout skips positions on monitors that are no longer connected; minimized windows aren't saved off-screen.
- Maximized game windows are restored before arranging; leftover window edges are removed in borderless mode.
- config.xml keeps its original encoding, and the log says when a setting it needs is missing.
- Undo game video changes refuses while the game is running and offers to turn off Auto-resolution.
- The .bat explains when a company or school policy blocks PowerShell instead of silently doing nothing.
- An activity log file (launcher.log, nicknames only) in the data folder for troubleshooting.

## 0.2.0 - 2026-12-23

- Checks for Wizard101 updates before launching and installs them with KingsIsle's own launcher, logging in there for you.
- "Check for game update" button and settings for the update check and the automatic login.

## 0.1.0 - 2026-11

- First version: encrypted account vault, launch + auto-login, Quick Launch, grid tiling, auto-resolution, borderless windows, save/restore layout.
