<#
.SYNOPSIS
  Builds the Windows release bundle and packages it with Inno Setup and/or MSIX (MakeAppx).
#>
param(
  [switch]$SkipFlutterBuild
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ReleaseDir = Join-Path $RepoRoot "build\windows\x64\runner\Release"
$OutputDir = Join-Path $PSScriptRoot "output"
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

if (-not $SkipFlutterBuild) {
  Push-Location $RepoRoot
  try {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed" }
  } finally {
    Pop-Location
  }
}

# 1. Inno Setup direct installer (.exe)
$iscc = Get-Command iscc -ErrorAction SilentlyContinue
if ($iscc) {
  Write-Host "Building Inno Setup installer..."
  & $iscc.Source (Join-Path $PSScriptRoot "inno\finfinfin.iss")
  if ($LASTEXITCODE -ne 0) { throw "Inno Setup build failed" }
} else {
  Write-Warning "Inno Setup (iscc) not found on PATH. Install Inno Setup 6 to build FinFinFin-Setup-1.0.0-x64.exe."
}

# 2. MSIX package (Microsoft Store)
$makeappx = Get-Command makeappx -ErrorAction SilentlyContinue
if ($makeappx) {
  $staging = Join-Path $OutputDir "msix_staging"
  if (Test-Path $staging) { Remove-Item -Recurse -Force $staging }
  New-Item -ItemType Directory -Force -Path $staging | Out-Null
  Copy-Item -Recurse -Force (Join-Path $ReleaseDir "*") $staging
  Copy-Item -Recurse -Force (Join-Path $PSScriptRoot "msix\assets") (Join-Path $staging "assets")
  Copy-Item -Force (Join-Path $PSScriptRoot "msix\AppxManifest.xml") (Join-Path $staging "AppxManifest.xml")

  $msixOut = Join-Path $OutputDir "FinFinFin-1.0.0-x64.msix"
  Write-Host "Building MSIX package..."
  & $makeappx.Source pack /o /d $staging /p $msixOut
  if ($LASTEXITCODE -ne 0) { throw "makeappx failed" }
  Write-Host "Created: $msixOut"
} else {
  Write-Warning "Windows SDK makeappx not found on PATH. Install Windows 10/11 SDK or run via Partner Center / msix package."
}
