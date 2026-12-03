<#
.SYNOPSIS
  Link skills from this repo into every agent's skills folder (Windows).

.DESCRIPTION
  One directory junction per skill. Junctions need no admin rights or Developer Mode
  (unlike symlinks), and each harness folder can still hold its own extra entries.
  Safe to re-run: existing correct junctions are kept; anything else with the same
  name is reported and left alone.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\link-skills.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\link-skills.ps1 portable-app-updater
#>
param([string[]]$Skills)
$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$homeDir = $env:USERPROFILE

# .agents\skills is always created; the others only if that agent is installed.
$targets = @(Join-Path $homeDir '.agents\skills')
foreach ($h in '.claude', '.codex', '.config\opencode') {
    $p = Join-Path $homeDir $h
    if (Test-Path -LiteralPath $p) { $targets += (Join-Path $p 'skills') }
}

if (-not $Skills -or $Skills.Count -eq 0) {
    $Skills = @(Get-ChildItem -LiteralPath $repo -Directory |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
        ForEach-Object { $_.Name })
}

foreach ($t in $targets) {
    if (-not (Test-Path -LiteralPath $t)) { New-Item -ItemType Directory -Path $t | Out-Null }
    foreach ($s in $Skills) {
        $src = Join-Path $repo $s
        $dst = Join-Path $t $s
        if (-not (Test-Path -LiteralPath (Join-Path $src 'SKILL.md'))) { Write-Output "skip  $s (no SKILL.md in repo)"; continue }
        $item = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        if ($item) {
            $target = @($item.Target) | Select-Object -First 1
            if ($item.LinkType -and $target -and ($target.TrimEnd('\') -eq $src.TrimEnd('\'))) { Write-Output "ok    $dst" }
            elseif ($item.LinkType) { Write-Output "WARN  $dst already links to $target; left alone" }
            else { Write-Output "WARN  $dst exists and is not a link; left alone" }
            continue
        }
        New-Item -ItemType Junction -Path $dst -Target $src | Out-Null
        Write-Output "link  $dst -> $src"
    }
}
