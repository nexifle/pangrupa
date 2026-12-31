#Requires -Version 7.0
# -Installer stages the runtime before creating either output.
param([switch]$Zip, [switch]$Installer)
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
# Compile the icon and version together for Explorer's Properties dialog.
function Set-ExecutableResources {
    param([string]$Executable, [string]$Version, [string]$Stage)
    $rc = Join-Path (Split-Path (Get-Command swift.exe).Source) 'llvm-rc.exe'
    $template = Get-Content "$PSScriptRoot\Pangrupa.rc" -Raw
    $numbers = $Version.Replace('.', ',') + ',0'
    Push-Location $Stage
    try {
        $template.Replace('VERSION_NUMBERS', $numbers).Replace('VERSION_TEXT', "`"$Version`"") |
            Set-Content Pangrupa.rc -Encoding ascii
        & $rc /no-preprocess /fo Pangrupa.res Pangrupa.rc
        if ($LASTEXITCODE) { throw 'Cannot compile Windows resources' }
    } finally { Pop-Location }
    if (-not ('Pangrupa.IconResources' -as [type])) {
        Add-Type -Namespace Pangrupa -Name IconResources -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)]
public static extern IntPtr BeginUpdateResource(string file, bool deleteExisting);
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)]
public static extern bool UpdateResource(IntPtr handle, IntPtr type, IntPtr id, ushort language, byte[] data, uint size);
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)]
public static extern bool EndUpdateResource(IntPtr handle, bool discard);
'@
    }
    $res = [IO.File]::ReadAllBytes("$Stage\Pangrupa.res")
    $handle = [Pangrupa.IconResources]::BeginUpdateResource($Executable, $false)
    if (!$handle) { throw [ComponentModel.Win32Exception]::new() }
    $discard = $true
    try {
        # Skip the null entry. Each numeric resource has a 32-byte header
        # followed by its data, padded to the next DWORD boundary.
        $pos = 32
        while ($pos -lt $res.Length) {
            $size = [BitConverter]::ToInt32($res, $pos)
            if ([BitConverter]::ToInt32($res, $pos + 4) -ne 32) { throw 'Unexpected resource header' }
            $type = [int][BitConverter]::ToUInt16($res, $pos + 10)
            $id = [int][BitConverter]::ToUInt16($res, $pos + 14)
            $lang = [BitConverter]::ToUInt16($res, $pos + 22)
            $data = [byte[]]::new($size)
            [Array]::Copy($res, $pos + 32, $data, 0, $size)
            if (![Pangrupa.IconResources]::UpdateResource($handle, $type, $id, $lang, $data, $size)) {
                throw [ComponentModel.Win32Exception]::new()
            }
            $pos += 32 + (($size + 3) -band -4)
        }
        $discard = $false
    } finally {
        if (![Pangrupa.IconResources]::EndUpdateResource($handle, $discard)) {
            throw [ComponentModel.Win32Exception]::new()
        }
    }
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
        if ($Installer) {
            $strip = Join-Path (Split-Path (Get-Command swift.exe).Source) 'llvm-strip.exe'
            & $strip --strip-debug (Join-Path $app 'pangrupa.exe')
            if ($LASTEXITCODE) { throw 'Cannot strip Windows debug sections' }
        }
        $exe = Join-Path $app 'pangrupa.exe'
        Set-ExecutableResources $exe $version $stage
        $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
        if ($info.ProductVersion -ne $version -or $info.FileVersion -ne $version) { throw 'Incorrect executable version' }
        if ($Installer) {
            & "$PSScriptRoot\package-installer.ps1" -App $app -Version $version -OutDir $out
            # CI also exercises the portable shortcut against the same staged runtime.
            if (-not $Zip) { return }
        }
        Copy-Item Packaging/windows/install-local.ps1 $app
        if ($Zip) {
            $arch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
            $archive = Join-Path $out "Pangrupa-Local-$version-windows-$arch.zip"
            Compress-Archive -Path $app -DestinationPath (Join-Path $stage 'package.zip')
            Move-Item (Join-Path $stage 'package.zip') $archive -Force
            Write-Host "Built $archive"
        } else {
            $local = Join-Path $out 'local'
            New-Item -ItemType Directory -Path $local -Force | Out-Null
            Copy-Item (Join-Path $app '*') -Destination $local -Force
            Write-Host "Run: & '$(Join-Path $local 'pangrupa.exe')'"
        }
    } finally { Remove-Item $stage -Recurse -Force }
} finally {
    Pop-Location
}
