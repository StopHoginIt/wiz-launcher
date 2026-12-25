# legacy/ - the old command-line scripts

These are the scripts Wiz Launcher grew out of. They're kept for reference only and **aren't maintained**.

- They start the game **without checking for Wizard101 updates**, so after a patch the login fails until you run the official launcher.
- `wiz-multi.ps1` has its account nicknames written into the script and only uses the main monitor.
- `wiz-paste.ahk` (AutoHotkey v2) types the clipboard into whichever window is in front. If another window takes focus while it types, the rest of the text goes there, and the password stays on the clipboard.

Use **Wiz Launcher.bat** instead. The first time Wiz Launcher runs it imports any logins these scripts saved (in `%APPDATA%\WizMulti`) into its encrypted vault, and offers to delete the old files.
