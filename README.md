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

Wiz Launcher is an unofficial, fan-made tool. It isn't made, endorsed or supported by KingsIsle Entertainment, and Wizard101 is their trademark. Please don't contact KingsIsle support about Wiz Launcher; report problems on this page instead (see [Reporting a problem](#reporting-a-problem)). KingsIsle's Terms of Use apply to any third-party tool. Read them and use this at your own risk.

## What you need

- Windows 10 or 11. Windows PowerShell 5.1 comes with Windows, so there's nothing else to install.
- Wizard101 installed from wizard101.com, or from Steam (Steam then installs the game updates itself).
- US accounts. EU servers aren't supported.

## Install

1. Get the zip: on this GitHub page click the green **Code** button → **Download ZIP** (always the newest version), or use the zip you were sent.
2. Before extracting, right-click the zip → **Properties** → tick **Unblock** → **OK**. This stops Windows warning about every file.
   If there's no Unblock box, skip this step.
3. Right-click the zip → **Extract All...** to a folder you'll keep, for example `Documents\Wiz Launcher`. Don't run it from inside the zip. (A zip from GitHub extracts to a folder inside a folder; open the inner one.)
4. Double-click **Wiz Launcher.bat**. You don't need to change any PowerShell settings.
5. Choose a master password (at least 8 characters). **Write it down somewhere safe: it can't be recovered.** Say yes to the desktop shortcut if you want one.

If Windows asks "Do you want to run this file?" or says "Windows protected your PC" (then click **More info → Run anyway**), allow it only if the zip came from this repo or from someone you trust.

## First-time setup

1. **Accounts** tab → **Add account...**. Give each account a **nickname** (for example "Main" or "Alt 1"). Use a nickname, not your username: nicknames show up in window titles and aren't encrypted. You can paste the password with Ctrl+V.
2. The order on the Accounts tab is the order of the tiles (left to right, top to bottom). Use **Move up / Move down** to change it. To put a window somewhere else on the screen, drag it on the Windows tab.
3. **Settings** tab: check that it says **Wizard101 found**. If not, click **Auto-detect**, or **Browse...** and pick your Wizard101 folder.

## Everyday use

- The big **Launch** button starts every ticked account and logs it in. Leave those game windows alone while it types. While it's working the button turns into **Stop**, and a small strip above the games shows the progress with its own Stop button.
- **Double-click** an account to launch just that one, or highlight it and press **Launch selected only**.
- **Open game without login** opens one game window at the login screen, for you to type in yourself.
- **Arrange windows** puts every open game window back into its tile, or where you dragged it on the Windows tab.
- The **Status** column shows what each account is doing, and whether its login was typed (**Login sent**). Wiz Launcher can't see whether the game accepted it. Accounts that are already open are skipped.
- **Login went wrong?** Right-click the account → **Restart and log in again**. It closes that game window and starts it fresh.
- Want it fully hands-off? Tick **Unlock automatically** and **Launch the ticked accounts as soon as Wiz Launcher opens** on the Settings tab. Then one double-click on the shortcut gets everyone logged in and tiled.

## Window layout (Windows tab)

**Put accounts where you want them:** drag an account in the picture of your screen. If its game is open, the window moves when you let go. Windows snap to the screen edges, the middle of the screen and each other. Drop an account on another one to swap them. Wiz Launcher remembers the places and uses them for every launch (with **Arrange after launching** on) and for **Arrange now**; accounts you haven't moved stay on the grid. **Put everyone back on the grid** undoes it. Press Esc while dragging to cancel.

For example, to keep two accounts on the left and your browser on the right: drag one to the top left corner and the other one below it. If the two windows overlap, pick a layout with more tiles (such as 2x2): the games then start at a smaller resolution the next time you launch them, if there is one that fits.

| Setting | What it does | Default |
|---|---|---|
| Layout | **Auto** makes a tile for every saved account. Pick 2x1, 2x2 and so on to set the grid yourself (handy if you usually launch fewer accounts than you've saved). | Auto |
| Monitor | Which screen the grid goes on | Main screen |
| Hide window title bars | Removes title bars so the tiles fit edge to edge | On |
| Cover the taskbar | Tiles cover the taskbar too | On |
| Set game resolution to fit | Sets each game's resolution to fit its tile when it launches | On |
| Arrange after launching | Tiles the windows when launching finishes | On |
| Keep windows edge to edge | Puts the windows edge to edge and leaves the spare space at the screen edges (see below) | On |
| Hide the taskbar while playing | Turns on Windows' own taskbar auto-hide, on every monitor, while a game is open. Move the mouse to the screen edge to see the taskbar. Your setting is put back when the last game closes or when you close Wiz Launcher, so keep Wiz Launcher open while you play. | Off |

The picture shows your monitor with every game window where it will go, true to scale. A green dot means that account is open. The line under it says which game resolution will be used and whether windows will overlap.

**Why windows don't fill their tile exactly:** Wizard101 only runs at fixed resolutions (the list is in the game's `Bin\Capabilities.log`: 1280x720, 1366x768, 1920x1080 and so on). Wiz Launcher picks the largest one that fits each tile and never stretches a window, because a stretched game window makes mouse clicks land in the wrong place. For example, on a 2880x1620 laptop screen a 2x2 grid has 1440x810 tiles, so the games run at 1366x768. With **Keep windows edge to edge** on, the four windows touch and the leftover space becomes a thin border around the outside; with it off, each window is centered in its tile and the gaps end up between the windows. To make the windows bigger, use fewer tiles (for example 2x1), turn on **Cover the taskbar**, or keep **Hide window title bars** on.
**Save positions / Restore positions** remember where each window was, if you'd rather place them by hand. Accounts that aren't open when you save keep the position they had.

## Game updates

Wiz Launcher starts the game directly, which skips KingsIsle's patcher, so before every launch it asks KingsIsle's patch server which version is current.

- **Up to date:** it launches as normal.
- **Update found:** if game windows are open it asks you to close them (they'd lock the files). Then it opens the official Wizard101 launcher, logs in with the first account you're launching, waits for the patch to finish, closes it and carries on. If the official launcher's Login button stays grey, press it yourself.
- **Can't reach the patch server:** it launches anyway and says so in the log.
- **Steam:** it tells you Steam hasn't installed the update yet and lets you choose to wait or launch anyway.

You can turn off the check, or the automatic login to the official Wizard101 launcher, on the Settings tab, and run the check yourself with **Check for Wizard101 update**. The header at the top shows whether the game is up to date.

## Updating Wiz Launcher

When it opens, Wiz Launcher checks GitHub for a newer version of itself (you can also press **Settings → Check for Wiz Launcher update**, or the gold **Update to** link at the top). If there is one, it shows what's new and asks:

- **Update now:** it downloads the new version, checks that it arrived complete and will start on your PC, replaces `WizLauncher.ps1` and `Wiz Launcher.bat`, and restarts by itself. Your accounts, settings and saved layouts are kept; they live in a separate folder. If the new version doesn't start, Wiz Launcher puts your previous version back by itself.
- **Not now:** it asks again the next time it opens.
- **Skip this version:** it won't ask about that version again; the next newer one is offered as usual, and the button still works any time.

Good to know:
- Only `WizLauncher.ps1` and `Wiz Launcher.bat` are updated. The README and other files in your folder stay as they were; the current README is always on this page.
- The version you had is kept in `%APPDATA%\WizLauncher\update\previous` (**Settings → Open data folder → update\previous**). To go back, copy those two files into your Wiz Launcher folder, and choose **Skip this version** the next time the newer one is offered.
- It needs to be able to change files in its own folder, so keep Wiz Launcher somewhere you own, like `Documents` or `C:\Games` (not `Program Files`).
- Turn the check off with **Check for new versions of Wiz Launcher when it opens** on the Settings tab.
- Using a version older than 0.4.0? It can't update itself: download the zip again and copy the new `WizLauncher.ps1` and `Wiz Launcher.bat` over the old ones. Your accounts and settings stay as they are.

## Settings tab

| Setting | When to change it |
|---|---|
| Wizard101 game folder | Only if the game wasn't found automatically. Pick the Wizard101 folder or the Bin folder inside it. |
| Wait before typing the login (2-60 s) | Raise it if the login gets typed before the login screen has loaded. |
| Unlock automatically on this PC | Skips the master password prompt. Anyone using your Windows login can then open Wiz Launcher and see your logins. |
| Check for Wizard101 updates / log in to the official Wizard101 launcher for me | See [Game updates](#game-updates). |
| Check for new versions of Wiz Launcher when it opens | See [Updating Wiz Launcher](#updating-wiz-launcher). |
| Launch the ticked accounts as soon as Wiz Launcher opens | For one-click starts. |
| Undo game video changes | Puts back the resolution, windowed mode and window position from before Wiz Launcher first changed them. Your other game options stay as they are. Close the game first. It offers to turn off **Set game resolution to fit** too, otherwise the next launch changes them again. |

Settings are saved as soon as you change them.

## Your data, backups and moving to a new PC

Everything personal stays in `%APPDATA%\WizLauncher` (**Settings → Open data folder**). None of it is ever part of this repo.

| File | What's in it |
|---|---|
| `vault.dat` | Your accounts, encrypted with your master password. **Back this file up.** `vault.dat.bak` is the previous copy; if `vault.dat` goes missing or is damaged, Wiz Launcher offers to use it. |
| `settings.json` | Options, ticked accounts and saved layout (nicknames only, no usernames or passwords) |
| `launcher.log` | The activity log (nicknames only) - useful if something goes wrong |
| `backup\` | The game's original `config.xml` / `preferences.xml` |
| `update\previous\` | The Wiz Launcher version you had before the last update |

- **New PC:** before the first run, open File Explorer, type `%APPDATA%` in the address bar, make a folder called `WizLauncher`, and put your `vault.dat` (and `settings.json` if you want your options) in it. Then start Wiz Launcher and enter your master password. You'll need it once, because "unlock automatically" doesn't move between PCs.
- **Forgot the master password:** it can't be recovered. On the unlock screen click **Forgot it?** to start over; the old file is kept as `vault.dat.forgotten-<date>`, never deleted. If you remember the password later, close Wiz Launcher and rename that file back to `vault.dat`.
- **Moved the Wiz Launcher folder?** Make the desktop shortcut again (**Settings → Create desktop shortcut**).

## Troubleshooting

- **Nothing happens when I double-click the .bat:** make sure you extracted the whole zip. Your antivirus may have blocked it (scripts that type into other windows sometimes get flagged by mistake): restore it and add an exception for the folder. If a company or school PC blocks PowerShell scripts, the .bat says so.
- **Login typed into the wrong box, or letters missing:** raise **Wait before typing the login** on the Settings tab.
- **Windows in the wrong place or too small:** check Layout and Monitor on the Windows tab, then press **Arrange now**. Auto makes room for every saved account, so pick a fixed layout (for example 2x1) if you usually launch fewer.
- **"Connection Lost!" or the login fails straight away:** usually the game needs an update. Press **Settings → Check for Wizard101 update**.
- **The update never finishes:** look at the official Wizard101 launcher window. Log in there yourself if it's waiting, or press **Stop**.
- **Gaps between the game windows:** turn on **Keep windows edge to edge** on the Windows tab. See [why windows don't fill their tile](#window-layout-windows-tab).
- **The taskbar stays hidden after playing:** open Wiz Launcher once with no game running and it puts your setting back. You can also change it in Windows under **Settings → Personalization → Taskbar → Taskbar behaviors**.
- **Windows overlap a little:** the game's smallest size is bigger than the tiles (for example 3 or 4 accounts on a 1920x1080 screen). They stay on the screen; for no overlap use fewer tiles, or a bigger or second monitor.
- **"Skipped the Wiz Launcher update check" / "Couldn't check for Wiz Launcher updates":** this never stops you playing. "Are you online?" means no internet, or GitHub is blocked on this network. "Aren't on GitHub for everyone yet" means this project page isn't public: get new versions from whoever sent you Wiz Launcher, or untick **Check for new versions of Wiz Launcher when it opens**.
- **"Windows didn't let Wiz Launcher change the files in its folder":** move the Wiz Launcher folder out of Program Files (or out of a folder that Windows Security's Controlled folder access protects), for example to `C:\Games\Wiz Launcher`, and make the desktop shortcut again.
- **"Wiz Launcher was updated while this PowerShell window was open":** only happens if you started Wiz Launcher from PowerShell yourself. Close that PowerShell window and start Wiz Launcher again.
- **Something else:** open the data folder and look at `launcher.log`.

## Reporting a problem

Open an issue on this page (**Issues → New issue**). Include the Wiz Launcher version (in the window title) and the log lines. **Never post usernames, passwords or email addresses**, and don't post screenshots of the Accounts tab. The log already hides your Windows user name; if you copy a path from elsewhere, replace your user name with `<user>`.

Security problems (for example something that could expose saved logins, or the update check): please report them privately with **Security → Report a vulnerability** on this page, not in a public issue.

## Security and trust

- Your logins never leave your PC. Wiz Launcher only talks to KingsIsle's servers (the game, and the update check that asks which game version is current) and to GitHub (to check for a new Wiz Launcher).
- Wiz Launcher updates itself only from this repository, over HTTPS, and always asks first. A new version is installed only if it passes the same checks it would need to start.
- It's one readable PowerShell script with nothing hidden: you can read `WizLauncher.ps1` before you run it.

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
| `CHANGELOG.md` | What changed in each version (the version is shown in the window title). Each version's notes are what the app shows as "What's new". |
| `tests/` | Release checks and behavior tests, run on Windows PowerShell 5.1 for every change (not needed to use Wiz Launcher) |
| `LICENSE` | The MIT license |

To see the window without touching your real accounts, open a command prompt in the Wiz Launcher folder and run `"Wiz Launcher.bat" -Preview`: it shows made-up accounts, saves nothing, and can't launch the game or install updates.

## Contributing

Wiz Launcher is open source. Bug reports and pull requests are welcome (see [Reporting a problem](#reporting-a-problem)). Before opening a pull request:
- Keep it one self-contained `WizLauncher.ps1` that runs on Windows PowerShell 5.1 with nothing to install, and keep the file plain ASCII.
- Nothing that could look like cheating: no reading or changing game memory, no injecting, no automating gameplay. Only the login keystrokes and moving windows.
- Never put usernames, passwords or email addresses in code, issues or commits.
- If you change the C# block, keep it C# 5 and raise `$WizApiVersion` and `WizWin.ApiVersion` together.
- `tests/check.ps1`, `tests/behavior.ps1`, `tests/smoke.ps1` and `tests/launch.ps1` must pass. GitHub runs them on Windows PowerShell 5.1 for every pull request.
- Releasing (maintainer): raise `$AppVersion` and add a section at the top of `CHANGELOG.md`. Everything merged into `main` with a higher version is offered to every user by the built-in updater.

## License

[MIT](LICENSE): free to use, change and share, including in your own projects, as long as the copyright and license notice stay with it. No warranty.
