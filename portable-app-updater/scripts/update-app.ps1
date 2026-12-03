<#
.SYNOPSIS
  Check or update ONE portable Windows app from its GitHub release (or a given URL).

.DESCRIPTION
  Progress goes to the host; the last line of output is always:
    RESULT {"app":...,"status":...}
  status: up_to_date | update_available | updated | needs_input | failed
  Exit code: 0 ok, 2 needs_input, 1 failed.
  The script never edits apps.json; the agent records the new version from RESULT.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File update-app.ps1 -Action update `
    -Name PCSX2 -Path 'D:\Emulators\PCSX2' -Exe pcsx2-qt.exe -Repo PCSX2/pcsx2 `
    -Asset 'windows-x64-Qt\.7z$' -Channel stable -Installed v2.2.0 `
    -Preserve 'bios,cache,inis,memcards,sstates' -Markers portable.ini
#>
[CmdletBinding()]
param(
    [ValidateSet('check', 'update')][string]$Action = 'check',
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$Exe,
    [string]$Repo,
    # GitHub by default; a Forgejo/Gitea server works too, e.g. https://git.eden-emu.dev/api/v1/repos
    [string]$ApiBase = 'https://api.github.com/repos',
    [string]$Asset,
    [ValidateSet('stable', 'beta', 'nightly')][string]$Channel = 'stable',
    [string]$Tag,          # fixed/rolling release tag, e.g. DuckStation "latest" / "preview"
    [string]$Url,          # direct download URL (web sources); needs -Version
    [string]$Version,
    [string]$Sha256,       # expected hash when the source publishes one outside GitHub's digest
    [string]$Installed = 'unknown',
    [string[]]$Preserve = @(),
    [string[]]$Markers = @(),
    [ValidateSet('swap', 'overlay')][string]$Strategy = 'swap'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# -File passes "a,b,c" as one string; accept both forms.
$Preserve = @($Preserve | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Markers = @($Markers | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

function Write-Log([string]$msg) { Write-Host "[$Name] $msg" }

function Write-Result([string]$status, [hashtable]$extra = @{}) {
    $o = [ordered]@{ app = $Name; status = $status; channel = $Channel; from = $Installed }
    foreach ($k in $extra.Keys) { $o[$k] = $extra[$k] }
    Write-Output ('RESULT ' + ($o | ConvertTo-Json -Compress))
    switch ($status) { 'failed' { exit 1 } 'needs_input' { exit 2 } default { exit 0 } }
}

function ConvertTo-SafeName([string]$s) { ($s -replace '[\\/:*?"<>|\s]', '_') }

function Get-Release {
    $h = @{ 'User-Agent' = 'portable-app-updater'; 'Accept' = 'application/vnd.github+json' }
    # the token is only ever sent to GitHub's own API
    if ($env:GITHUB_TOKEN -and $ApiBase -like 'https://api.github.com/*') { $h['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    $base = "$($ApiBase.TrimEnd('/'))/$Repo/releases"
    if ($Tag) { return Invoke-RestMethod -Uri "$base/tags/$Tag" -Headers $h }
    if ($Channel -eq 'stable') { return Invoke-RestMethod -Uri "$base/latest" -Headers $h }
    # PS 5.1 emits a JSON array as ONE object; assigning then piping enumerates it.
    # per_page = GitHub, limit = Forgejo/Gitea
    $raw = Invoke-RestMethod -Uri "$base`?per_page=15&limit=15" -Headers $h
    $list = @($raw | ForEach-Object { $_ })
    # beta/nightly = newest published build of any kind (a stale pre-release must not win)
    return $list | Where-Object { -not $_.draft -and $_.published_at } |
        Sort-Object { [datetime]$_.published_at } -Descending | Select-Object -First 1
}

function Find-7Zip {
    $c = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    foreach ($p in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe")) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return $null
}

function Expand-Download([string]$file, [string]$dest) {
    $ext = [IO.Path]::GetExtension($file).ToLowerInvariant()
    if ($ext -eq '.zip') {
        Expand-Archive -LiteralPath $file -DestinationPath $dest -Force
    }
    elseif ($ext -in @('.7z', '.rar', '.xz', '.gz', '.tar')) {
        $7z = Find-7Zip
        if ($7z) {
            & $7z x -y "-o$dest" $file | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "7-Zip failed with exit code $LASTEXITCODE" }
        }
        else {
            # Windows 11's bundled bsdtar (libarchive) can read 7z on recent builds.
            & tar.exe -xf $file -C $dest
            if ($LASTEXITCODE -ne 0) { throw "No 7-Zip found and tar.exe could not extract $ext. Install 7-Zip." }
        }
    }
    else {
        Copy-Item -LiteralPath $file -Destination $dest   # single-file app (.exe)
    }
}

try {
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')

    # ---- 1. Resolve the latest build -------------------------------------------------
    $verified = $false
    if ($Url) {
        if (-not $Version) { Write-Result 'needs_input' @{ reason = '-Url needs -Version' } }
        $latest = $Version; $assetName = [IO.Path]::GetFileName(([Uri]$Url).AbsolutePath)
        $dlUrl = $Url; $digest = $Sha256; $size = 0
    }
    else {
        if (-not $Repo -or -not $Asset) { Write-Result 'needs_input' @{ reason = 'need -Repo and -Asset, or -Url and -Version' } }
        $rel = Get-Release
        if (-not $rel) { Write-Result 'failed' @{ reason = "no release found for channel $Channel" } }
        $m = @($rel.assets | Where-Object { $_.name -match $Asset })
        if ($m.Count -ne 1) {
            Write-Result 'needs_input' @{ reason = "asset pattern matched $($m.Count) files"; release = $rel.tag_name; assets = (@($rel.assets.name) -join ', ') }
        }
        $a = $m[0]
        $latest = $rel.tag_name
        if ($Tag) {   # rolling tags never change name; add the build date (Forgejo only has created_at)
            $built = $a.updated_at; if (-not $built) { $built = $a.created_at }
            $latest = "$($rel.tag_name) $built"
        }
        $assetName = $a.name; $dlUrl = $a.browser_download_url; $size = [int64]$a.size
        $digest = $Sha256
        if (-not $digest -and $a.digest -and $a.digest.StartsWith('sha256:')) { $digest = $a.digest.Substring(7) }
    }

    if ($latest -eq $Installed) { Write-Result 'up_to_date' @{ latest = $latest } }
    if ($Action -eq 'check') { Write-Result 'update_available' @{ latest = $latest; asset = $assetName; url = $dlUrl } }

    # ---- 2. Pre-flight -----------------------------------------------------------------
    $running = Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase) }
    if ($running) { Write-Result 'needs_input' @{ reason = "app is running: $((@($running.Name) | Select-Object -Unique) -join ', ')"; latest = $latest } }

    $parent = Split-Path $full -Parent
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent | Out-Null }
    $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($full))
    if ($size -gt 0 -and $drive.AvailableFreeSpace -lt ($size * 4)) {
        Write-Result 'failed' @{ reason = "not enough free space on $($drive.Name)"; latest = $latest }
    }

    # ---- 3. Download + verify ----------------------------------------------------------
    $work = Join-Path $env:TEMP ("portable-app-updater\{0}\{1}" -f (ConvertTo-SafeName $Name), (ConvertTo-SafeName $latest))
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Path $work | Out-Null
    $file = Join-Path $work $assetName
    Write-Log "downloading $assetName"
    Invoke-WebRequest -Uri $dlUrl -OutFile $file -UseBasicParsing -Headers @{ 'User-Agent' = 'portable-app-updater' }

    if ($digest) {
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        if ($hash -ne $digest.ToUpperInvariant()) { Write-Result 'failed' @{ reason = 'SHA-256 mismatch'; latest = $latest } }
        $verified = $true
    }

    # ---- 4. Extract to staging on the SAME drive (so moves are instant renames) -----------
    $stage = Join-Path $parent (".pau-staging-" + (ConvertTo-SafeName $Name))
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null
    Write-Log 'extracting'
    Expand-Download $file $stage

    $root = $stage
    $top = @(Get-ChildItem -LiteralPath $stage -Force)
    if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $root = $top[0].FullName }
    if ($Exe -and -not (Test-Path -LiteralPath (Join-Path $root $Exe))) {
        Remove-Item -LiteralPath $stage -Recurse -Force
        Write-Result 'needs_input' @{ reason = "new build has no $Exe; layout changed"; latest = $latest; top = (@($top.Name) -join ', ') }
    }

    # ---- 5. Install ---------------------------------------------------------------------
    $oldTag = ConvertTo-SafeName $Installed
    if ($Installed -eq 'unknown') { $oldTag = Get-Date -Format 'yyyyMMdd-HHmmss' }
    $backup = ''

    if ($Strategy -eq 'swap') {
        $backup = "$full.old-$oldTag"
        if (Test-Path -LiteralPath $backup) { $backup += '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
        $renamed = $false; $moved = New-Object System.Collections.Generic.List[string]
        try {
            if (Test-Path -LiteralPath $full) {
                Rename-Item -LiteralPath $full -NewName (Split-Path $backup -Leaf); $renamed = $true
            }
            Move-Item -LiteralPath $root -Destination $full
            foreach ($p in $Preserve) {
                $src = Join-Path $backup $p
                if (-not $renamed -or -not (Test-Path -LiteralPath $src)) { continue }
                $dst = Join-Path $full $p
                if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }  # fresh default from new build
                $dstParent = Split-Path $dst -Parent
                if (-not (Test-Path -LiteralPath $dstParent)) { New-Item -ItemType Directory -Path $dstParent | Out-Null }
                Move-Item -LiteralPath $src -Destination $dst
                $moved.Add($p)
            }
            foreach ($mk in $Markers) {
                $mp = Join-Path $full $mk
                if (-not (Test-Path -LiteralPath $mp)) { New-Item -ItemType File -Path $mp | Out-Null }
            }
        }
        catch {
            $err = $_.Exception.Message
            Write-Log "install failed ($err), rolling back"
            if ($renamed) {
                foreach ($p in $moved) { Move-Item -LiteralPath (Join-Path $full $p) -Destination (Join-Path $backup $p) -Force }
                if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
                Rename-Item -LiteralPath $backup -NewName (Split-Path $full -Leaf)
            }
            Write-Result 'failed' @{ reason = "install failed, rolled back: $err"; latest = $latest }
        }
        if (-not $renamed) { $backup = '' }   # first install: nothing was backed up
    }
    else {
        # overlay: zip the user data, then copy new files over, skipping preserved items
        $backup = "$full.backup-$oldTag.zip"
        $existing = @($Preserve | ForEach-Object { Join-Path $full $_ } | Where-Object { Test-Path -LiteralPath $_ })
        if ($existing.Count -gt 0) { Compress-Archive -LiteralPath $existing -DestinationPath $backup -Force }
        $rc = @($root, $full, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
        if ($Preserve.Count -gt 0) { $rc += '/XD'; $rc += $Preserve; $rc += '/XF'; $rc += $Preserve }
        & robocopy.exe @rc | Out-Null
        if ($LASTEXITCODE -ge 8) { Write-Result 'failed' @{ reason = "robocopy failed ($LASTEXITCODE); user data zipped at $backup"; latest = $latest } }
    }

    # ---- 6. Clean up --------------------------------------------------------------------
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Remove-Item -LiteralPath $work -Recurse -Force
    Write-Result 'updated' @{ to = $latest; backup = $backup; verified = $verified; strategy = $Strategy }
}
catch {
    Write-Result 'failed' @{ reason = $_.Exception.Message }
}
