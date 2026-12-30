#Requires -Version 7.0
# Build one executable. The Swift runtime is a system prerequisite on Windows.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Build this package on Windows.' }
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$previous = $env:PANGRUPA_LOCAL_ONLY
Push-Location $repo
try {
    Push-Location Web
    try {
        if ($env:PANGRUPA_REUSE_NODE_MODULES -ne '1') {
            npm ci
            if ($LASTEXITCODE) { throw 'npm ci failed' }
        }
        npm run build:local
        if ($LASTEXITCODE -or -not (Test-Path dist/local/index.html)) { throw 'Local frontend build failed' }
    } finally { Pop-Location }
    $env:PANGRUPA_LOCAL_ONLY = '1'
    node Packaging/local-package.mjs
    if ($LASTEXITCODE) { throw 'Local workspace setup failed' }
    $options = @('--package-path', '.build/local-package', '--disable-automatic-resolution', '-c', 'release')
    swift build @options --disable-build-manifest-caching --product pangrupa-local
    if ($LASTEXITCODE) { throw 'Swift build failed' }
    $bin = (swift build @options --show-bin-path | Select-Object -Last 1)
    if ($LASTEXITCODE -or -not $bin) { throw 'Cannot find Swift build output' }
    $out = Join-Path $repo 'Packaging\out'
    $stage = Join-Path $out ([guid]::NewGuid().ToString())
    $app = Join-Path $stage 'local'
    New-Item -ItemType Directory -Path $app -Force | Out-Null
    try {
        Copy-Item (Join-Path $bin.Trim() 'pangrupa-local.exe') (Join-Path $app 'pangrupa.exe')
        Copy-Item Packaging/windows/install-local.ps1 $app
        $arch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
        $zip = Join-Path $out "Pangrupa-Local-trial-windows-$arch.zip"
        Compress-Archive -Path $app -DestinationPath (Join-Path $stage 'package.zip')
        Move-Item (Join-Path $stage 'package.zip') $zip -Force
        Write-Host "Built $zip"
    } finally { Remove-Item $stage -Recurse -Force }
} finally {
    $env:PANGRUPA_LOCAL_ONLY = $previous
    Pop-Location
}
