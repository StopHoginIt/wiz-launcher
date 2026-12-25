# Wiz Launcher

Launch and log in to several Wizard101 accounts at once, tile their windows neatly, and keep the game patched.
Windows 10/11, US servers, nothing to install.

## What it does

- **Logs in for you.** Starts every account you tick and types its login into that game window.
- **Tiles the windows.** Puts them in a grid on the monitor you choose, at a game resolution that fits each tile. Windows are never stretched, so the mouse stays lined up.
- **Keeps the game up to date.** Before launching it checks whether Wizard101 has an update. If it does, it opens KingsIsle's own launcher, logs in there, waits for the patch, then carries on.
- **Keeps your logins safe.** They're stored in an encrypted vault (AES-256) protected by a master password.
- **Keeps itself up to date.** When a new version of Wiz Launcher is out, it tells you what's new and updates itself if you say yes.

## What it doesn't do

It doesn't read or change game memory, inject anything, or play for you. It types the login into each window (the same keys you would press) and moves windows when you ask it to. The only game files it changes are the video settings (resolution, windowed mode, window position) in `Bin\config.xml` and `Bin\preferences.xml`, the same things you can set in the game's Options, and you can undo that. Game patches are always installed by KingsIsle's own launcher.

KingsIsle's Terms of Use apply to any third-party tool. Read them and use this at your own risk.

## What you need

- Windows 10 or 11. Windows PowerShell 5.1 comes with Windows, so there's nothing else to install.
- Wizard101 installed from wizard101.com, or from Steam (Steam then installs the game updates itself).
- US accounts. EU servers aren't supported.

## Install

1. Get the zip: on this GitHub page click the green **Code** button → **Download ZIP** (always the newest version), or use the zip you were sent.
2. Before extracting, right-click the zip → **Properties** → tick **Unblock** → **OK**. This stops Windows warning about every file.
3. Right-click the zip → **Extract All...** to a folder you'll keep, for example `Documents\Wiz Launcher`. Don't run it from inside the zip.
   Updating from a version older than 0.4.0? Copy the new `WizLauncher.ps1` and `Wiz Launcher.bat` over the old ones. Your accounts and settings are stored separately and stay as they are. From 0.4.0 on, Wiz Launcher updates itself (see [Updating Wiz Launcher](#updating-wiz-launcher)).
4. Double-click **Wiz Launcher.bat**. You don't need to change any PowerShell settings.
5. Choose a master password (at least 8 characters). **Write it down somewhere safe: it can't be recovered.** Say yes to the desktop shortcut if you want one.

If Windows says "Windows protected your PC", click **More info → Run anyway**, but only if the zip came from this repo or from someone you trust.

## First-time setup

1. **Accounts** tab → **Add account...**. Give each account a **nickname** (for example "Main" or "Alt 1"). Use a nickname, not your username: nicknames show up in window titles and aren't encrypted. You can paste the password with Ctrl+V.
2. The order on the Accounts tab is the order of the tiles (left to right, top to bottom). Use **Move up / Move down** to change it.
3. **Settings** tab: check that it says **Wizard101 found**. If not, click **Auto-detect**, or **Browse...** and pick your Wizard101 folder.

## Everyday use

- **Launch + log in** starts every ticked account and logs it in. Leave those game windows alone while it types. While it's working the button turns into **Stop**.
- **Double-click** an account to launch just that one.
- **Quick Launch (no login)** opens one game window at the login screen, for you to type in yourself.
- **Arrange windows** puts every open game window back into its tile.
- The **Status** column shows which accounts are running. Accounts that are already open are skipped.
- Want it fully hands-off? Tick **Unlock automatically** and **Launch the ticked accounts as soon as Wiz Launcher opens** on the Settings tab. Then one double-click on the shortcut gets everyone logged in and tiled.

## Window layout (Windows tab)

| Setting | What it does | Default |
|---|---|---|
| Layout | **Auto** makes a tile for every saved account. Pick 2x1, 2x2 and so on to set the grid yourself (handy if you usually launch fewer accounts than you've saved). | Auto |
| Monitor | Which screen the grid goes on | Main screen |
| Borderless windows | Removes title bars so the tiles fit edge to edge | On |
| Use the whole screen, including the taskbar area | Tiles cover the taskbar too | On |
| Auto-resolution | Sets each game's resolution to fit its tile when it launches | On |
| Arrange windows automatically after launching | Tiles the windows when launching finishes | On |
| Keep windows together | Puts the windows edge to edge and leaves the spare space at the screen edges (see below) | On |

The line under the settings shows the tile size and the resolution that will be used, and warns you if windows would overlap.

**Why windows don't fill their tile exactly:** Wizard101 only runs at fixed resolutions (the list is in the game's `Bin\Capabilities.log`: 1280x720, 1366x768, 1920x1080 and so on). Wiz Launcher picks the largest one that fits each tile and never stretches a window, because a stretched game window makes mouse clicks land in the wrong place. For example, on a 2880x1620 laptop screen a 2x2 grid has 1440x810 tiles, so the games run at 1366x768. With **Keep windows together** on, the four windows touch and the leftover space becomes a thin border around the outside; with it off, each window is centered in its tile and the gaps end up between the windows. To make the windows bigger, use fewer tiles (for example 2x1), turn on **Use the whole screen, including the taskbar area**, or keep **Borderless windows** on.
**Save layout / Restore layout** remember where each window was, if you'd rather place them by hand.

## Game updates

Wiz Launcher starts the game directly, which skips KingsIsle's patcher, so before every launch it asks KingsIsle's patch server which version is current.

- **Up to date:** it launches as normal.
- **Update found:** if game windows are open it asks you to close them (they'd lock the files). Then it opens the official Wizard101 launcher, logs in with the first account you're launching, waits for the patch to finish, closes it and carries on. If the official launcher's Login button stays grey, press it yourself.
- **Can't reach the patch server:** it launches anyway and says so in the log.
- **Steam:** it tells you Steam hasn't installed the update yet and lets you choose to wait or launch anyway.

You can turn off the check, or the automatic login to KingsIsle's launcher, on the Settings tab, and run the check yourself with **Check for game update**. The header at the top shows whether the game is up to date.

## Updating Wiz Launcher

When it opens, Wiz Launcher checks GitHub for a newer version of itself (you can also press **Settings → Check for Wiz Launcher update**). If there is one, it shows what's new and asks whether to update.

- **Yes:** it downloads the new version, checks it arrived complete, replaces `WizLauncher.ps1` and `Wiz Launcher.bat`, and restarts by itself. Your accounts, settings and saved layouts are kept; they live in a separate folder. The version you had is kept in `%APPDATA%\WizLauncher\update\previous` in case you ever need to go back (copy those two files over the new ones).
- **No:** it won't ask about that version again; the next newer one is offered as usual, and the button still works any time.
- It needs to be able to change files in its own folder, so keep Wiz Launcher somewhere you own, like `Documents` (not `Program Files`).
- Turn the check off with **Check for new versions of Wiz Launcher when it opens** on the Settings tab.

## Settings tab

| Setting | When to change it |
|---|---|
| Wizard101 game folder | Only if the game wasn't found automatically. Pick the Wizard101 folder or the Bin folder inside it. |
| Wait before typing the login (2-60 s) | Raise it if the login gets typed before the login screen has loaded. |
| Unlock automatically on this PC | Skips the master password prompt. Anyone using your Windows login can then open Wiz Launcher and see your logins. |
| Check for Wizard101 updates / log in to KingsIsle's launcher for me | See [Game updates](#game-updates). |
| Check for new versions of Wiz Launcher when it opens | See [Updating Wiz Launcher](#updating-wiz-launcher). |
| Launch the ticked accounts as soon as Wiz Launcher opens | For one-click starts. |
| Undo game video changes | Puts back the game's settings files as they were before Wiz Launcher first changed them. Close the game first. It offers to turn off Auto-resolution too, otherwise the next launch changes them again. |

Settings are saved as soon as you change them.

## Your data, backups and moving to a new PC

Everything personal stays in `%APPDATA%\WizLauncher` (**Settings → Open data folder**). None of it is ever part of this repo.

| File | What's in it |
|---|---|
| `vault.dat` | Your accounts, encrypted with your master password. **Back this file up.** `vault.dat.bak` is the previous copy. |
| `settings.json` | Options, ticked accounts and saved layout (nicknames only, no usernames or passwords) |
| `launcher.log` | The activity log (nicknames only) - useful if something goes wrong |
| `backup\` | The game's original `config.xml` / `preferences.xml` |
| `update\previous\` | The Wiz Launcher version you had before the last update |

- **New PC:** install Wiz Launcher, run it once and close it, then copy `vault.dat` (and `settings.json` if you want your options) into the new data folder. You'll need your master password once, because "unlock automatically" doesn't move between PCs.
- **Forgot the master password:** it can't be recovered. On the unlock screen click **Forgot it?** to start over; the old file is kept (renamed), never deleted.
- **Moved the Wiz Launcher folder?** Make the desktop shortcut again (**Settings → Create desktop shortcut**).

## Troubleshooting

- **Nothing happens when I double-click the .bat:** make sure you extracted the whole zip. Your antivirus may have blocked it (scripts that type into other windows sometimes get flagged by mistake): restore it and add an exception for the folder. If a company or school PC blocks PowerShell scripts, the .bat says so.
- **Login typed into the wrong box, or letters missing:** raise **Wait before typing the login** on the Settings tab.
- **Windows in the wrong place or too small:** check Layout and Monitor on the Windows tab, then press **Arrange windows**. Auto makes room for every saved account, so pick a fixed layout (for example 2x1) if you usually launch fewer.
- **"Connection Lost!" or the login fails straight away:** usually the game needs an update. Press **Settings → Check for update now**.
- **The update never finishes:** look at the official Wizard101 launcher window. Log in there yourself if it's waiting, or press **Stop**.
- **Gaps between the game windows:** turn on **Keep windows together** on the Windows tab. See [why windows don't fill their tile](#window-layout-windows-tab).
- **"Wiz Launcher was updated while this PowerShell window was open":** close that PowerShell window and start Wiz Launcher again.
- **Something else:** open the data folder and look at `launcher.log`. When reporting a problem, include the log lines, but **never post usernames or passwords**.

## Uninstall

1. **Settings → Undo game video changes**, then close Wiz Launcher.
2. Delete the Wiz Launcher folder and the desktop shortcut.
3. Delete `%APPDATA%\WizLauncher` (and `%APPDATA%\WizMulti`, if you used the old wiz-multi scripts).

## Files in this repo

| File | What it is |
|---|---|
| `Wiz Launcher.bat` | Double-click this to start Wiz Launcher |
| `WizLauncher.ps1` | The app itself (one PowerShell script) |
| `legacy/` | The older command-line scripts. Not maintained and they skip the update check - use Wiz Launcher instead. See [legacy/README.md](legacy/README.md). |
| `CHANGELOG.md` | What changed in each version (the version is shown in the window title) |

To see the window without touching your real accounts, run `Wiz Launcher.bat -Preview` from a command prompt: it shows made-up accounts, saves nothing and can't launch the game.
