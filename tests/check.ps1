# Release checks for WizLauncher.ps1. Run before pushing to main (main is what every user's
# Wiz Launcher updates to). GitHub runs this on Windows PowerShell 5.1 for every push and pull
# request (.github/workflows/checks.yml). Exit code 0 = OK.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\check.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $root 'WizLauncher.ps1'
$text = [IO.File]::ReadAllText($scriptPath)
$failed = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name $detail"; $script:failed++ }
}

# Load the updater's own checks from the script (functions only, nothing runs).
$ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$null)
$want = 'Get-ScriptVersion', 'Test-UpdateScript', 'Test-UpdateCSharp', 'Test-UpdateBat', 'Get-ChangelogSection'
foreach ($f in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($want -contains $f.Name) { . ([scriptblock]::Create($f.Extent.Text)) }
}
$AppEndMarker = if ($text -match "(?m)^\`$AppEndMarker\s*=\s*'([^']+)'") { $Matches[1] } else { '' }

$version = Get-ScriptVersion $text
Check 'one $AppVersion line' ([bool]$version)
$why = Test-UpdateScript $text $version
Check "Wiz Launcher's own update check accepts this file" ($why -eq '') $why
$isWinPS = $PSVersionTable.PSEdition -ne 'Core'
if ($isWinPS) {
    # The same C# compiler Add-Type uses in Windows PowerShell 5.1 (run by Test-UpdateScript above).
    Check 'C# helpers were compiled on .NET Framework' (-not $script:CSharpCheckSkipped) 'the compile check could not run'
    # ...and the check really catches a version that wouldn't start (C# 6 syntax).
    $broken = $text.Replace('public static class WizNet {', "public static class WizNet {`n    public static string Zz = `$`"x{1}`";")
    $whyBroken = Test-UpdateScript $broken $version
    Check 'a copy whose C# would not compile is refused' ($whyBroken -match "doesn't compile") $whyBroken
} else {
    Write-Host 'NOTE  not Windows PowerShell 5.1: the C# compile check was skipped'
}
$bat = [IO.File]::ReadAllText((Join-Path $root 'Wiz Launcher.bat'))
Check 'Wiz Launcher.bat passes the update check' (Test-UpdateBat $bat)
Check 'Wiz Launcher.bat has Windows line endings' ($bat -notmatch "[^`r]`n")
$changelog = [IO.File]::ReadAllText((Join-Path $root 'CHANGELOG.md'))
Check "CHANGELOG.md has a section for $version (shown as What's new)" ([bool](Get-ChangelogSection $changelog $version))
Check 'CHANGELOG.md: newest section is this version' ($changelog -match ('(?m)^## ' + [regex]::Escape($version) + '(\s|$)') -and ([regex]::Match($changelog, '(?m)^## (\S+)').Groups[1].Value -eq $version))

if ($failed) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All checks passed'
