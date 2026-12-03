<#
.SYNOPSIS
  Does this CPU support x86-64-v3 (AVX2 level: Ryzen, Intel 4th gen/Haswell or newer)?
  Used ONLY on a first install, to pick between an app's v3 build and its fallback.

.DESCRIPTION
  Prints one line:  CPU {"arch":"x64","model":"...","x86_64_v3":true,"missing":"","method":"..."}
  - PowerShell 7+: checks every v3 feature through .NET's hardware intrinsics.
  - Windows PowerShell 5.1: asks Windows whether AVX and AVX2 are present. Every CPU that has
    AVX2 (Intel Haswell+, AMD Excavator/Ryzen+) also has the rest of the v3 set, so that is
    enough in practice.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File check-cpu.ps1
#>
$ErrorActionPreference = 'Stop'

$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$arch = switch ($cpu.Architecture) { 9 { 'x64' } 12 { 'arm64' } 0 { 'x86' } default { "other($($cpu.Architecture))" } }
$missing = New-Object System.Collections.Generic.List[string]

if ($arch -ne 'x64') {
    $missing.Add('not-x64'); $method = 'arch'
}
elseif ($PSVersionTable.PSVersion.Major -ge 7) {
    $method = '.NET intrinsics'
    $checks = [ordered]@{
        avx = [System.Runtime.Intrinsics.X86.Avx]::IsSupported
        avx2 = [System.Runtime.Intrinsics.X86.Avx2]::IsSupported
        bmi1 = [System.Runtime.Intrinsics.X86.Bmi1]::IsSupported
        bmi2 = [System.Runtime.Intrinsics.X86.Bmi2]::IsSupported
        fma = [System.Runtime.Intrinsics.X86.Fma]::IsSupported
        lzcnt = [System.Runtime.Intrinsics.X86.Lzcnt]::IsSupported
    }
    foreach ($k in $checks.Keys) { if (-not $checks[$k]) { $missing.Add($k) } }
}
else {
    $method = 'IsProcessorFeaturePresent (AVX, AVX2)'
    Add-Type -Namespace PAU -Name Cpu -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint feature);'
    if (-not [PAU.Cpu]::IsProcessorFeaturePresent(39)) { $missing.Add('avx') }    # PF_AVX_INSTRUCTIONS_AVAILABLE
    if (-not [PAU.Cpu]::IsProcessorFeaturePresent(40)) { $missing.Add('avx2') }   # PF_AVX2_INSTRUCTIONS_AVAILABLE
}

$o = [ordered]@{
    arch = $arch
    model = ($cpu.Name -replace '\s+', ' ').Trim()
    x86_64_v3 = ($missing.Count -eq 0)
    missing = ($missing -join ' ')
    method = $method
}
Write-Output ('CPU ' + ($o | ConvertTo-Json -Compress))
