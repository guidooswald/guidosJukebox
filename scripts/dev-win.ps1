param(
  [ValidateSet('hot', 'debug', 'release')]
  [string]$Mode = 'hot'
)

$ErrorActionPreference = 'Stop'
$env:CMAKE_BUILD_PARALLEL_LEVEL = [Environment]::ProcessorCount
$env:CL = '/MP'
Write-Host "Using $($env:CMAKE_BUILD_PARALLEL_LEVEL) logical CPU threads (CL=/MP)..."
$appDir = Join-Path $PSScriptRoot '..\app'
Push-Location $appDir

try {
  switch ($Mode) {
    'hot' {
      Write-Host "Starting Guido's Jukebox on Windows with Hot Reload (press 'r' for instant UI reload, 'R' for hot restart)..."
      flutter run -d windows
    }
    'debug' {
      Write-Host "Building fast incremental Windows Debug binary (skips AOT gen_snapshot)..."
      flutter build windows --debug
    }
    'release' {
      Write-Host "Building optimized Windows Release binary..."
      flutter build windows --release
      $exePath = (Resolve-Path 'build\windows\x64\runner\Release\guidos_jukebox.exe').Path
      $workDir = Split-Path $exePath -Parent
      $iconPath = (Resolve-Path 'windows\runner\resources\app_icon.ico').Path
      $lnkPath = Join-Path ([Environment]::GetFolderPath('Desktop')) "Guido's Jukebox.lnk"
      $shell = New-Object -ComObject WScript.Shell
      $sc = $shell.CreateShortcut($lnkPath)
      $sc.TargetPath = $exePath
      $sc.WorkingDirectory = $workDir
      $sc.IconLocation = "$iconPath,0"
      $sc.Description = "Guido's Jukebox — Local Windows Test Build"
      $sc.Save()
      Write-Host "Updated Desktop shortcut: $lnkPath"
    }
  }
} finally {
  Pop-Location
}
