<#
.SYNOPSIS
  Parse every .ps1 in the repo with Windows PowerShell 5.1's parser (the version every
  Windows machine has). Catches syntax that only works in PowerShell 7 (?:, ??, &&).
  Run before pushing; CI runs it too.
#>
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$fail = $false

foreach ($f in Get-ChildItem -LiteralPath $repo -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch '\\\.git\\' }) {
    $tokens = $null; $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors) | Out-Null
    foreach ($e in $errors) {
        Write-Output ("FAIL  {0}:{1}: {2}" -f $f.FullName.Substring($repo.Length + 1), $e.Extent.StartLineNumber, $e.Message)
        $fail = $true
    }
}

if ($fail) { exit 1 }
Write-Output "validate.ps1: all scripts parse (PowerShell $($PSVersionTable.PSVersion))"
