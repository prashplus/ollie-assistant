<#
.SYNOPSIS
    Creates a timestamped ZIP backup of Ollie's Home Assistant runtime state.
.DESCRIPTION
    Archives config/.storage, SQLite databases, logs, .env, and config/secrets.yaml
    into backups/ollie-state-<timestamp>.zip before any destructive reset.
#>

[CmdletBinding()]
param(
    [string]$OutputDir
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutputDir) {
    $OutputDir = Join-Path $RepoRoot "backups"
}

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$stagingDir = Join-Path $env:TEMP "ollie-backup-$timestamp"
$zipPath = Join-Path $OutputDir "ollie-state-$timestamp.zip"

New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null

try {
    $itemsToBackup = @(
        @{ Source = (Join-Path $RepoRoot ".env"); Dest = ".env" },
        @{ Source = (Join-Path $RepoRoot "config\secrets.yaml"); Dest = "config\secrets.yaml" },
        @{ Source = (Join-Path $RepoRoot "config\.storage"); Dest = "config\.storage" }
    )

    $copiedCount = 0
    foreach ($item in $itemsToBackup) {
        if (Test-Path $item.Source) {
            $target = Join-Path $stagingDir $item.Dest
            $parent = Split-Path -Parent $target
            if (-not (Test-Path $parent)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            Copy-Item -Path $item.Source -Destination $target -Recurse -Force
            $copiedCount++
        }
    }

    # Copy SQLite DBs and logs from config/
    $configDir = Join-Path $RepoRoot "config"
    $runtimeFiles = Get-ChildItem -Path $configDir -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "*.db*" -or $_.Name -like "*.log*" }

    if ($runtimeFiles) {
        $configStage = Join-Path $stagingDir "config"
        if (-not (Test-Path $configStage)) {
            New-Item -ItemType Directory -Path $configStage -Force | Out-Null
        }
        foreach ($file in $runtimeFiles) {
            Copy-Item -Path $file.FullName -Destination (Join-Path $configStage $file.Name) -Force
            $copiedCount++
        }
    }

    if ($copiedCount -eq 0) {
        Write-Host "[INFO] No runtime state found to back up." -ForegroundColor Yellow
        return
    }

    Compress-Archive -Path "$stagingDir\*" -DestinationPath $zipPath -CompressionLevel Optimal -Force
    $sizeMb = [math]::Round((Get-Item $zipPath).Length / 1MB, 2)
    Write-Host "[OK] Backup saved: $zipPath ($sizeMb MB)" -ForegroundColor Green
} finally {
    if (Test-Path $stagingDir) {
        Remove-Item -Path $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
