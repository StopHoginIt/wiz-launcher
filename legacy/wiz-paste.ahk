#Requires AutoHotkey v2.0
#SingleInstance Force

; Wizard101 paste helper
; - Ctrl+V inside Wizard101 types out whatever is on your clipboard
;   (so you can copy your username/password from your password manager and "paste" it).
; - Ctrl+Alt+W starts Wizard101 straight at the login screen (skips the patcher).
; Stores no usernames or passwords, and never reads or changes game files or memory.

; ===== Settings: edit these if needed =====
; Website install (default). Steam install is usually:
;   C:\Program Files (x86)\Steam\steamapps\common\Wizard101\Bin
WizBin := "C:\ProgramData\KingsIsle Entertainment\Wizard101\Bin"
; EU players: "login.eu.wizard101.com 12000"
LoginServer := "login.us.wizard101.com 12000"
; Milliseconds between keystrokes. Raise to 50 if characters get dropped.
TypeDelay := 30
; ==========================================

; Ctrl+Alt+W: quick-launch Wizard101 to the login screen
^!w::
{
    exe := WizBin "\WizardGraphicalClient.exe"
    if !FileExist(exe) {
        MsgBox "Couldn't find:`n" exe "`n`nEdit WizBin at the top of this script.", "Wizard101 paste helper"
        return
    }
    Run '"' exe '" -L ' LoginServer, WizBin
}

; Ctrl+V while Wizard101 is the active window: type the clipboard
#HotIf WinActive("ahk_exe WizardGraphicalClient.exe")
^v::
{
    text := RTrim(A_Clipboard, "`r`n")
    if (text = "")
        return
    KeyWait "Ctrl"              ; wait until you let go of Ctrl
    SetKeyDelay TypeDelay, 20
    SendEvent "{Text}" text
}
#HotIf
