# Extract the ZIP to a stable local NTFS directory before running this script.
param([string]$Programs = [Environment]::GetFolderPath('Programs'))
$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot 'pangrupa.exe'
if (-not (Test-Path -LiteralPath $app -PathType Leaf)) { throw 'Missing pangrupa.exe' }
$icon = Join-Path $PSScriptRoot 'Pangrupa.ico'
if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) { throw 'Missing Pangrupa.ico' }
$link = Join-Path $Programs 'Pangrupa.lnk'
if (Test-Path -LiteralPath $link) { throw "Back up the existing shortcut first: $link" }
$aliasPath = Join-Path $PSScriptRoot 'pangrupa-cli.exe'
if (-not (Test-Path -LiteralPath $aliasPath)) {
    New-Item -ItemType HardLink -Path $aliasPath -Target $app | Out-Null
} elseif (-not ((Get-Item -LiteralPath $aliasPath).Target -contains $app)) {
    throw 'A different pangrupa-cli.exe already exists. Extract into an empty directory.'
}
New-Item -ItemType Directory -Path $Programs -Force | Out-Null
# Publish without overwriting an existing installation or following a link.
$temp = Join-Path $Programs "Pangrupa-$([guid]::NewGuid()).lnk"
try {
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($temp)
    $shortcut.TargetPath = $app
    $shortcut.WorkingDirectory = $PSScriptRoot
    $shortcut.IconLocation = "$icon,0"
    $shortcut.WindowStyle = 7
    $shortcut.Save()
    [IO.File]::Move($temp, $link)
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
}
Write-Host "Created Pangrupa shortcut in $Programs"
