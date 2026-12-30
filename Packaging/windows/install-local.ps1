# Extract the ZIP to a stable local NTFS directory before running this script.
param([string]$Programs = [Environment]::GetFolderPath('Programs'))
$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot 'pangrupa.exe'
if (-not (Test-Path -LiteralPath $app -PathType Leaf)) { throw 'Missing pangrupa.exe' }
$aliasPath = Join-Path $PSScriptRoot 'pangrupa-cli.exe'
if (-not (Test-Path -LiteralPath $aliasPath)) {
    New-Item -ItemType HardLink -Path $aliasPath -Target $app | Out-Null
} elseif (-not ((Get-Item -LiteralPath $aliasPath).Target -contains $app)) {
    throw 'A different pangrupa-cli.exe already exists. Extract into an empty directory.'
}
New-Item -ItemType Directory -Path $Programs -Force | Out-Null
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $Programs 'Pangrupa Local.lnk'))
$shortcut.TargetPath = $app
$shortcut.WorkingDirectory = $PSScriptRoot
$shortcut.WindowStyle = 7
$shortcut.Save()
Write-Host "Created Pangrupa Local shortcut in $Programs"
