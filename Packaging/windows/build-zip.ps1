# Pangrupa — assemble the Windows release folder and zip it.
#
#   pwsh -File Packaging\windows\build-zip.ps1
#   $env:SKIP_BUILD = "1"; pwsh -File Packaging\windows\build-zip.ps1
#
# Result: Packaging\out\Pangrupa-<version>-windows-x64.zip, holding one folder:
#
#   Pangrupa\
#     pangrupa.exe        the desktop app
#     pangrupa-cli.exe    the headless CLI
#     Pangrupa.ico        multi-resolution icon, built from the PNG icon set
#     Install Pangrupa.cmd  double-click: creates the Start menu + desktop shortcuts
#     install.ps1         the shortcut script that the .cmd runs
#     README.txt          first-run notes
#     *.dll               the Swift runtime the two exes link against
#
# The user unzips the archive, double-clicks "Install Pangrupa.cmd" (no admin
# rights needed) and starts Pangrupa from the Start menu. No terminal, no
# environment file.
#
# Safe to re-run: the staging folder and the zip are rebuilt from scratch.

[CmdletBinding()]
param(
    [switch]$Help
)

$ErrorActionPreference = "Stop"

if ($Help) {
    Get-Content $PSCommandPath | Select-Object -First 27 | ForEach-Object { $_ -replace '^# ?', '' }
    return
}

function Say($message) { Write-Host "==> $message" }
function Note($message) { Write-Host "    $message" }
function Die($message) { Write-Host "error: $message" -ForegroundColor Red; exit 1 }

if (-not ($IsWindows -or $env:OS -eq "Windows_NT")) {
    Die "build-zip.ps1 assembles the Windows release — run it on Windows"
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = (Resolve-Path (Join-Path $here "..\..")).Path
$outDir = Join-Path $repo "Packaging\out"
$stageDir = Join-Path $outDir "stage-windows"

# --- the version, read from the Swift sources -------------------------------

$bundleSwift = Join-Path $repo "Sources\PangrupaCLIKit\BundleAssets.swift"
$match = Select-String -Path $bundleSwift -Pattern 'public static let version = "([0-9][^"]*)"' |
    Select-Object -First 1
if (-not $match) { Die "could not read the version from $bundleSwift" }
$version = $match.Matches[0].Groups[1].Value

Say "Pangrupa $version — building the Windows zip"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

# --- 1. release binaries ----------------------------------------------------

if ($env:SKIP_BUILD -eq "1") {
    Note "SKIP_BUILD=1 - reusing the existing release build"
}
else {
    Say "Building the release binaries (swift build -c release)"
    # One product per invocation: SwiftPM builds only one product when several
    # --product flags are given.
    Push-Location $repo
    try {
        foreach ($product in @("pangrupa", "pangrupa-cli", "pangrupa-bundle")) {
            Note "swift build -c release --product $product"
            & swift build -c release --product $product
            if ($LASTEXITCODE -ne 0) { Die "swift build -c release --product $product failed" }
        }
    }
    finally { Pop-Location }
}

Push-Location $repo
try { $binDir = (& swift build -c release --show-bin-path | Select-Object -Last 1).Trim() }
finally { Pop-Location }

foreach ($name in @("pangrupa.exe", "pangrupa-cli.exe", "pangrupa-bundle.exe")) {
    if (-not (Test-Path (Join-Path $binDir $name))) {
        Die "missing $binDir\$name - build the release binaries first"
    }
}

# --- 2. icons and the .ico --------------------------------------------------

$iconsDir = Join-Path $stageDir "icons"
$appDir = Join-Path $stageDir "Pangrupa"
Remove-Item -Recurse -Force $stageDir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $iconsDir, $appDir | Out-Null

Say "Generating the icon set (pangrupa-bundle icons)"
& (Join-Path $binDir "pangrupa-bundle.exe") icons --out $iconsDir
if ($LASTEXITCODE -ne 0) { Die "pangrupa-bundle icons failed" }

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
        if (-not (Test-Path $png)) { continue }
        $image = [System.Drawing.Image]::FromFile($png)
        try {
            if ($image.Width -ne $size -or $image.Height -ne $size) {
                throw "$png is $($image.Width)x$($image.Height), expected $size x $size"
            }
        }
        finally { $image.Dispose() }
        [void]$frames.Add(@{ Size = $size; Bytes = [System.IO.File]::ReadAllBytes($png) })
    }
    if ($frames.Count -eq 0) { throw "no PNG frames found in $SourceDir" }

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

Say "Building Pangrupa.ico from the PNG set"
New-IcoFile -SourceDir $iconsDir -Destination (Join-Path $appDir "Pangrupa.ico")

# --- 3. the app folder ------------------------------------------------------

Say "Copying the binaries and the Swift runtime"
Copy-Item (Join-Path $binDir "pangrupa.exe") $appDir -Force
Copy-Item (Join-Path $binDir "pangrupa-cli.exe") $appDir -Force

# SwiftPM resource bundles (the system prompts, the bundled Inter fonts with
# their OFL licence) sit next to the executable: that is where the generated
# `Bundle.module` accessor looks.
foreach ($bundle in (Get-ChildItem -Path $binDir -Filter "*.bundle" -Directory -ErrorAction SilentlyContinue)) {
    Copy-Item $bundle.FullName $appDir -Recurse -Force
    Note "resource bundle $($bundle.Name)"
}
Copy-Item (Join-Path $binDir "pangrupa-bundle.exe") $appDir -Force
Copy-Item (Join-Path $iconsDir "256.png") (Join-Path $appDir "pangrupa.png") -Force

# The Swift runtime ships with the toolchain that built the exes; without it
# the app cannot start on a machine that has no Swift installed.
$swiftExe = (Get-Command swift -ErrorAction SilentlyContinue).Source
if ($swiftExe) {
    $runtimeDir = Split-Path $swiftExe -Parent
    $patterns = @(
        "swift*.dll", "Foundation*.dll", "_Foundation*.dll", "dispatch*.dll",
        "BlocksRuntime.dll", "*ICU*.dll", "_InternalSwiftStaticMirror.dll",
        "libcurl*.dll", "libxml2*.dll"
    )
    $copied = 0
    foreach ($pattern in $patterns) {
        Get-ChildItem -Path $runtimeDir -Filter $pattern -File -ErrorAction SilentlyContinue |
            ForEach-Object {
                Copy-Item $_.FullName $appDir -Force
                $copied++
            }
    }
    Note "$copied runtime files from $runtimeDir"
    if ($copied -eq 0) { Note "warning: no Swift runtime DLLs found next to swift.exe" }
}
else {
    Note "warning: 'swift' is not on PATH — the zip will not contain the Swift runtime DLLs"
}

# --- 4. the shortcut installer ----------------------------------------------

$installPs1 = @'
# Pangrupa - create a Start menu shortcut and a desktop shortcut for this copy.
# No administrator rights needed; it only writes two .lnk files in your profile.
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe = Join-Path $here "pangrupa.exe"
$icon = Join-Path $here "Pangrupa.ico"
if (-not (Test-Path $exe)) { Write-Host "pangrupa.exe is missing next to this script." ; exit 1 }

$shell = New-Object -ComObject WScript.Shell
function New-PangrupaShortcut($folder) {
    $path = Join-Path $folder "Pangrupa.lnk"
    $link = $shell.CreateShortcut($path)
    $link.TargetPath = $exe
    $link.WorkingDirectory = $here
    if (Test-Path $icon) { $link.IconLocation = $icon }
    $link.Description = "Pangrupa - Parametric 3D Modeling"
    $link.Save()
    Write-Host "  $path"
}

Write-Host "Adding Pangrupa to your Start menu and desktop:"
New-PangrupaShortcut ([Environment]::GetFolderPath("Programs"))
New-PangrupaShortcut ([Environment]::GetFolderPath("Desktop"))
Write-Host ""
Write-Host "Done. Start Pangrupa from the Start menu; add your model provider and"
Write-Host "API key in Settings on first run. Settings and parts live in"
Write-Host "%APPDATA%\Pangrupa - no environment file is involved."
'@
Set-Content -Path (Join-Path $appDir "install.ps1") -Value $installPs1 -Encoding UTF8

$installCmd = @'
@echo off
rem Pangrupa - double-click to add Start menu and desktop shortcuts.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
pause
'@
Set-Content -Path (Join-Path $appDir "Install Pangrupa.cmd") -Value $installCmd -Encoding ASCII

$readme = @"
Pangrupa $version for Windows
=============================

1. Unzip this archive anywhere you like (Documents is fine).
2. Double-click "Install Pangrupa.cmd" - it adds Pangrupa to your Start menu
   and to your desktop. No administrator rights are needed.
3. Start Pangrupa, open Settings (the gear in the top bar) and add your model
   provider and API key.

The command line tool sits next to the app: pangrupa-cli.exe --help

Your settings and parts live in %APPDATA%\Pangrupa (settings.json, data\).
No environment file is used.

The desktop app is built on the WinUI 3 backend: if it does not start, install
the Microsoft Windows App Runtime from Microsoft's download page and try again.
"@
Set-Content -Path (Join-Path $appDir "README.txt") -Value $readme -Encoding UTF8

# --- 5. the zip -------------------------------------------------------------

$zip = Join-Path $outDir "Pangrupa-$version-windows-x64.zip"
Remove-Item -Force $zip -ErrorAction SilentlyContinue
Say "Compressing $zip"
Compress-Archive -Path $appDir -DestinationPath $zip -CompressionLevel Optimal
$size = "{0:N1} MB" -f ((Get-Item $zip).Length / 1MB)
Note "$size  $zip"

Say "Done"
Note "unzip, double-click 'Install Pangrupa.cmd', then start Pangrupa"
