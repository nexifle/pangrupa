#Requires -Version 7.0
param([Parameter(Mandatory)]$App, [Parameter(Mandatory)]$Version, [Parameter(Mandatory)]$OutDir)
$ErrorActionPreference = 'Stop'
if ([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne 'X64') { throw 'Installer requires an x64 build.' }
$iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
if (!$iscc) {
    $iscc = @("$env:LOCALAPPDATA\Programs", ${env:ProgramFiles(x86)}, $env:ProgramFiles) |
        ForEach-Object { Join-Path $_ 'Inno Setup 6\ISCC.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (!$iscc) { throw 'Install Inno Setup 6.5+ or add ISCC.exe to PATH.' }

# Use the runtime from the same Swift distribution, not DLLs found on PATH.
$swiftBin = Split-Path (Get-Command swift.exe).Source
if ((& swift.exe --version | Select-Object -First 1) -notmatch '^Swift version 6\.4\.4\b') {
    throw 'Use Swift 6.4.4 to match the packaged runtime and licenses.'
}
$runtime = (Resolve-Path "$swiftBin\..\..\..\..\Runtimes\6.4.4\usr\bin").Path
$exe = Join-Path $App 'pangrupa.exe'
# Collect the transitive import set, excluding Windows system libraries.
$pending = [Collections.Generic.Queue[string]]::new()
$pending.Enqueue($exe)
while ($pending.Count) {
    $imports = & "$swiftBin\llvm-readobj.exe" --coff-imports $pending.Dequeue()
    if ($LASTEXITCODE) { throw 'Cannot inspect Windows DLL imports' }
    foreach ($line in $imports) {
        if ($line -notmatch '^\s+Name: ([\w.-]+\.dll)$') { continue }
        $dll = $Matches[1]
        $source = Join-Path $runtime $dll
        $target = Join-Path $App $dll
        if ((Test-Path $source) -and !(Test-Path $target)) {
            Copy-Item -LiteralPath $source -Destination $target
            $pending.Enqueue($target)
        }
    }
}
# Fail before publishing if a developer PATH was masking a missing dependency.
$oldPath = $env:Path
Push-Location $App
try {
    $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
    & $exe serve --help | Out-Null
    if ($LASTEXITCODE) { throw 'Staged application failed without the Swift toolchain on PATH' }
} finally { $env:Path = $oldPath; Pop-Location }

$licenses = Join-Path $App 'licenses'
Copy-Item "$PSScriptRoot\licenses" $licenses -Recurse
Copy-Item (Join-Path (Split-Path $iscc) 'license.txt') "$licenses\Inno-Setup.txt"
node "$PSScriptRoot\notices.mjs" $licenses
if ($LASTEXITCODE) { throw 'Cannot collect dependency licenses' }
$base = "Pangrupa-$Version-windows-x64-Setup"
$stage = Split-Path $App
& $iscc /Q "/DAppVersion=$Version" "/DPayload=$App" "/O$stage" "/F$base" "$PSScriptRoot\Pangrupa.iss"
if ($LASTEXITCODE) { throw 'Inno Setup compilation failed' }
Move-Item "$stage\$base.exe" $OutDir -Force
Write-Host "Built $OutDir\$base.exe"
