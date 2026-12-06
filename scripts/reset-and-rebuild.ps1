<#
.SYNOPSIS
    Wipes Ollie's Home Assistant runtime state and rebuilds the stack cleanly.
.DESCRIPTION
    Backs up runtime state (unless -SkipBackup is specified), tears down containers,
    deletes config/.storage, SQLite databases, and logs while preserving all YAML
    and Git-tracked files, then runs scripts/bootstrap.ps1.
#>

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$SkipBackup,
    [switch]$PurgeModels
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot

Write-Host "`n============================================================" -ForegroundColor Yellow
Write-Host "  OLLIE RESET & REBUILD" -ForegroundColor Yellow
Write-Host "============================================================" -ForegroundColor Yellow
Write-Host "This will:"
Write-Host "  1. Stop and remove Ollie Docker containers"
Write-Host "  2. Wipe Home Assistant runtime state (.storage, *.db*, *.log*)"
if ($PurgeModels) {
    Write-Host "  3. Purge downloaded Whisper/Piper/OpenWakeWord/Ollama volumes (-PurgeModels)" -ForegroundColor Red
} else {
    Write-Host "  3. Preserve downloaded AI model volumes (use -PurgeModels to wipe them)"
}
Write-Host "  4. Preserve all YAML configs, .env, secrets.yaml, and Git files"
Write-Host "  5. Rebuild and start Ollie from scratch`n"

if (-not $Force) {
    $confirm = Read-Host "Type 'RESET' to continue"
    if ($confirm -ne "RESET") {
        Write-Host "Aborted. No changes were made." -ForegroundColor Cyan
        exit 0
    }
}

# 1. Backup runtime state before wiping
if (-not $SkipBackup) {
    Write-Host "`n==> Backing up current runtime state..." -ForegroundColor Cyan
    & (Join-Path $PSScriptRoot "backup-state.ps1")
}

# 2. Tear down containers
Write-Host "`n==> Stopping Ollie containers..." -ForegroundColor Cyan
if ($PurgeModels) {
    & docker compose --profile local-ollama down -v --remove-orphans
} else {
    & docker compose --profile local-ollama down --remove-orphans
}
if ($LASTEXITCODE -ne 0) {
    throw "Failed to tear down Docker Compose stack."
}

# 3. Wipe Home Assistant runtime state (preserving YAML & Git files)
Write-Host "`n==> Wiping Home Assistant runtime state..." -ForegroundColor Cyan
$configDir = Join-Path $RepoRoot "config"

$dirsToRemove = @(
    ".storage",
    ".cloud",
    "tts",
    "deps",
    "__pycache__"
)

foreach ($dir in $dirsToRemove) {
    $fullPath = Join-Path $configDir $dir
    if (Test-Path $fullPath) {
        Remove-Item -Path $fullPath -Recurse -Force
        Write-Host "    Removed config/$dir" -ForegroundColor Gray
    }
}

$filesToRemove = Get-ChildItem -Path $configDir -File -Force -ErrorAction SilentlyContinue |
    Where-Object {
        $_.Name -like "*.db*" -or
        $_.Name -like "*.log*" -or
        $_.Name -eq ".HA_VERSION"
    }

foreach ($file in $filesToRemove) {
    Remove-Item -Path $file.FullName -Force
    Write-Host "    Removed config/$($file.Name)" -ForegroundColor Gray
}

# 4. Rebuild & start
Write-Host "`n==> Rebuilding Ollie..." -ForegroundColor Cyan
& (Join-Path $PSScriptRoot "bootstrap.ps1")
