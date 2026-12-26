[CmdletBinding()]
param(
  [switch]$SkipFlutterBuild,
  [string]$MsixVersion = ''
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $repoRoot 'app'
$pubspecPath = Join-Path $appDir 'pubspec.yaml'
$manifestSrc = Join-Path $appDir 'windows\msix\Package.appxmanifest'
$assetsSrc = Join-Path $appDir 'windows\msix\Assets'
$releaseDir = Join-Path $appDir 'build\windows\x64\runner\Release'
$msixOutRoot = Join-Path $appDir 'build\msix'
$stagingDir = Join-Path $msixOutRoot 'staging'
$priConfig = Join-Path $msixOutRoot 'priconfig.xml'

function Find-WindowsSdkBin {
  $kitsRoot = 'C:\Program Files (x86)\Windows Kits\10\bin'
  if (-not (Test-Path $kitsRoot)) {
    throw "Windows 10/11 SDK not found at $kitsRoot"
  }
  $versions = Get-ChildItem -Path $kitsRoot -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending
  foreach ($dir in $versions) {
    $x64 = Join-Path $dir.FullName 'x64'
    if ((Test-Path (Join-Path $x64 'makeappx.exe')) -and (Test-Path (Join-Path $x64 'makepri.exe'))) {
      return $x64
    }
  }
  throw "Could not find Windows SDK x64 bin folder containing makeappx.exe and makepri.exe under $kitsRoot"
}

function Resolve-MsixVersion {
  param([string]$Override)
  if ($Override -ne '') {
    if ($Override -notmatch '^\d+\.\d+\.\d+\.0$') {
      throw "Invalid -MsixVersion '$Override'. Microsoft Store requires a 4-part version ending in .0 (e.g. 0.1.38.0)."
    }
    return $Override
  }
  $content = Get-Content -Path $pubspecPath -Raw
  if ($content -notmatch '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$') {
    throw "Could not parse version 'A.B.C+D' from $pubspecPath"
  }
  $major = [int]$Matches[1]
  $minor = [int]$Matches[2]
  $patch = [int]$Matches[3]
  $build = [int]$Matches[4]
  $third = if ($patch -eq 0) { $build } else { ($patch * 100) + $build }
  return "$major.$minor.$third.0"
}

$sdkBin = Find-WindowsSdkBin
$makeAppx = Join-Path $sdkBin 'makeappx.exe'
$makePri = Join-Path $sdkBin 'makepri.exe'
$targetVersion = Resolve-MsixVersion -Override $MsixVersion

Write-Host "Windows SDK tools: $sdkBin"
Write-Host "MSIX Version:      $targetVersion"

if (-not (Test-Path $manifestSrc)) {
  throw "Manifest not found: $manifestSrc"
}
if (-not (Test-Path $assetsSrc)) {
  throw "Assets folder not found: $assetsSrc. Run scripts\generate-msix-assets.py first."
}

# Sync Identity Version in Package.appxmanifest without changing formatting/encoding
$manifestText = [System.IO.File]::ReadAllText($manifestSrc, [System.Text.Encoding]::UTF8)
$updatedManifest = [System.Text.RegularExpressions.Regex]::Replace(
  $manifestText,
  '(<Identity\b[^>]*\bVersion=")[^"]+(")',
  "`${1}$targetVersion`${2}"
)
if ($updatedManifest -ne $manifestText) {
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($manifestSrc, $updatedManifest, $utf8NoBom)
  Write-Host "Synced Version='$targetVersion' in $manifestSrc"
}

if (-not $SkipFlutterBuild) {
  Write-Host 'Building Flutter Windows Release...'
  Get-Process -Name guidos_jukebox -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Milliseconds 300
  Push-Location $appDir
  try {
    $env:CMAKE_BUILD_PARALLEL_LEVEL = [Environment]::ProcessorCount
    $env:CL = '/MP'
    & flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
      throw "flutter build windows --release failed with exit code $LASTEXITCODE"
    }
  } finally {
    Pop-Location
  }
}

$exePath = Join-Path $releaseDir 'guidos_jukebox.exe'
if (-not (Test-Path $exePath)) {
  throw "Release executable not found: $exePath. Run without -SkipFlutterBuild first."
}

if (Test-Path $stagingDir) {
  Remove-Item -Path $stagingDir -Recurse -Force
}
New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null

Write-Host "Staging Release binaries, Assets, and AppxManifest.xml..."
Copy-Item -Path (Join-Path $releaseDir '*') -Destination $stagingDir -Recurse -Force
Copy-Item -Path $assetsSrc -Destination (Join-Path $stagingDir 'Assets') -Recurse -Force
Copy-Item -Path $manifestSrc -Destination (Join-Path $stagingDir 'AppxManifest.xml') -Force

# Generate resources.pri for qualified scale/targetsize visual assets
Write-Host "Generating resources.pri..."
& $makePri createconfig /cf $priConfig /dq en-US_scale-200 /o
if ($LASTEXITCODE -ne 0) {
  throw "makepri.exe createconfig failed with exit code $LASTEXITCODE"
}
& $makePri new /pr $stagingDir /cf $priConfig /mn (Join-Path $stagingDir 'AppxManifest.xml') /of (Join-Path $stagingDir 'resources.pri') /o
if ($LASTEXITCODE -ne 0) {
  throw "makepri.exe new failed with exit code $LASTEXITCODE"
}
if (Test-Path $priConfig) {
  Remove-Item -Path $priConfig -Force
}

$outputMsix = Join-Path $msixOutRoot "GuidosJukebox_${targetVersion}_x64_store.msix"
if (Test-Path $outputMsix) {
  Remove-Item -Path $outputMsix -Force
}

Write-Host "Packing unsigned Microsoft Store MSIX..."
& $makeAppx pack /o /v /d $stagingDir /p $outputMsix
if ($LASTEXITCODE -ne 0) {
  throw "makeappx.exe pack failed with exit code $LASTEXITCODE"
}

$sizeMb = [Math]::Round((Get-Item $outputMsix).Length / 1MB, 2)
Write-Host ''
Write-Host '=== Microsoft Store MSIX Ready ===' -ForegroundColor Green
Write-Host "Output:  $outputMsix"
Write-Host "Size:    $sizeMb MB"
Write-Host "Version: $targetVersion"
Write-Host "PFN:     guidooswald.GuidosJukebox_dn6k6q18p8x6c"
Write-Host 'Signing: Unsigned (Microsoft Store signs automatically during Partner Center ingestion)'
