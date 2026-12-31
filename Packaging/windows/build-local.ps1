#Requires -Version 7.0
# Build one executable. The Swift runtime is a system prerequisite on Windows.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Build this package on Windows.' }
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
# A Windows .ico is a tiny container: a header, one 16-byte directory entry per
# image, then the image bytes. Vista and later accept PNG frames directly, so
# each frame is the PNG that pangrupa-bundle wrote; System.Drawing loads every
# frame first to check that the file really is a PNG of the size its name says.
function New-IcoFile {
    param([string]$SourceDir, [string]$Destination)
    Add-Type -AssemblyName System.Drawing
    $sizes = @(16, 32, 48, 64, 128, 256)
    $frames = New-Object System.Collections.ArrayList
    foreach ($size in $sizes) {
        $png = Join-Path $SourceDir "$size.png"
        $image = [System.Drawing.Image]::FromFile($png)
        try {
            if ($image.Width -ne $size -or $image.Height -ne $size) {
                throw "$png is $($image.Width)x$($image.Height), expected $size x $size"
            }
        }
        finally { $image.Dispose() }
        [void]$frames.Add(@{ Size = $size; Bytes = [System.IO.File]::ReadAllBytes($png) })
    }

    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter($stream)
    $writer.Write([UInt16]0)              # reserved
    $writer.Write([UInt16]1)              # type: 1 = icon
    $writer.Write([UInt16]$frames.Count)  # image count
    $offset = 6 + 16 * $frames.Count
    foreach ($frame in $frames) {
        $dimension = if ($frame.Size -ge 256) { 0 } else { $frame.Size }
        $writer.Write([Byte]$dimension)             # width (0 means 256)
        $writer.Write([Byte]$dimension)             # height
        $writer.Write([Byte]0)                      # palette colours
        $writer.Write([Byte]0)                      # reserved
        $writer.Write([UInt16]1)                    # colour planes
        $writer.Write([UInt16]32)                   # bits per pixel
        $writer.Write([UInt32]$frame.Bytes.Length)  # image size
        $writer.Write([UInt32]$offset)              # image offset
        $offset += $frame.Bytes.Length
    }
    foreach ($frame in $frames) { $writer.Write([Byte[]]$frame.Bytes) }
    $writer.Flush()
    [System.IO.File]::WriteAllBytes($Destination, $stream.ToArray())
    $writer.Dispose()
    $stream.Dispose()
}
Push-Location $repo
try {
    $out = Join-Path $repo 'Packaging\out'
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $stage = Join-Path $out '.building-local'
    New-Item -ItemType Directory -Path $stage | Out-Null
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
        $options = @('--disable-automatic-resolution', '--disable-build-manifest-caching', '-c', 'release')
        foreach ($product in 'pangrupa', 'pangrupa-bundle') {
            swift build @options --product $product
            if ($LASTEXITCODE) { throw "Swift build failed: $product" }
        }
        $bin = (swift build @options --show-bin-path | Select-Object -Last 1)
        if ($LASTEXITCODE -or -not $bin) { throw 'Cannot find Swift build output' }
        $helper = Join-Path $bin.Trim() 'pangrupa-bundle.exe'
        $version = & $helper --version
        if ($LASTEXITCODE -or $version -notmatch '^pangrupa-bundle ([0-9.]+)$') { throw 'Invalid package version' }
        $version = $Matches[1]
        $app = Join-Path $stage 'local'
        New-Item -ItemType Directory -Path $app -Force | Out-Null
        Copy-Item (Join-Path $bin.Trim() 'pangrupa.exe') (Join-Path $app 'pangrupa.exe')
        $icons = Join-Path $stage 'icons'
        & $helper icons --out $icons
        if ($LASTEXITCODE) { throw 'Cannot render icons' }
        New-IcoFile -SourceDir $icons -Destination (Join-Path $app 'Pangrupa.ico')
        Copy-Item Packaging/windows/install-local.ps1 $app
        $arch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
        $zip = Join-Path $out "Pangrupa-Local-$version-windows-$arch.zip"
        Compress-Archive -Path $app -DestinationPath (Join-Path $stage 'package.zip')
        Move-Item (Join-Path $stage 'package.zip') $zip -Force
        Write-Host "Built $zip"
    } finally { Remove-Item $stage -Recurse -Force }
} finally {
    Pop-Location
}
