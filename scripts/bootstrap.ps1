<#
.SYNOPSIS
    First-time setup and startup script for Ollie Voice Assistant.
.DESCRIPTION
    Validates Docker Desktop (WSL2), creates .env and config/secrets.yaml from templates,
    detects NVIDIA GPU support (falling back gracefully to CPU), pulls the Ollama LLM model,
    and starts the Docker Compose stack.
#>

[CmdletBinding()]
param(
    [switch]$SkipModelPull,
    [switch]$NoGpu
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot

function Write-Step {
    param([string]$Message)
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "    [OK] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "    [WARN] $Message" -ForegroundColor Yellow
}

function Get-EnvMap {
    param([string]$Path)
    $map = @{}
    if (-not (Test-Path $Path)) { return $map }
    foreach ($line in Get-Content $Path) {
        $trimmed = $line.Trim()
        if ($trimmed -eq "" -or $trimmed.StartsWith("#")) { continue }
        $idx = $trimmed.IndexOf("=")
        if ($idx -gt 0) {
            $key = $trimmed.Substring(0, $idx).Trim()
            $val = $trimmed.Substring($idx + 1).Trim()
            $map[$key] = $val
        }
    }
    return $map
}

function Get-PrimaryLanIp {
    try {
        $candidates = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object {
                $_.IPAddress -ne "127.0.0.1" -and
                $_.IPAddress -notlike "169.254.*" -and
                $_.InterfaceAlias -notmatch "vEthernet|Loopback|WSL|Docker" -and
                $_.PrefixOrigin -in @("Dhcp", "Manual")
            } |
            Sort-Object -Property InterfaceMetric
        if ($candidates -and $candidates.Count -gt 0) {
            return $candidates[0].IPAddress
        }
    } catch {
        # Ignore and fall back to default
    }
    return $null
}

# 1. Validate Docker & WSL2
Write-Step "Validating Docker Desktop & WSL2 environment"
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw "Docker CLI not found. Please install Docker Desktop for Windows with WSL2 backend."
}

$null = docker info 2>&1
if ($LASTEXITCODE -ne 0) {
    throw "Docker daemon is not running. Start Docker Desktop and try again."
}
Write-Ok "Docker daemon is reachable."

if (Get-Command wsl -ErrorAction SilentlyContinue) {
    $null = wsl --status 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "WSL2 backend is available."
    } else {
        Write-Warn "WSL2 status check returned non-zero; ensure Docker Desktop is using the WSL2 engine."
    }
}

# 2. Initialize .env and secrets.yaml
Write-Step "Preparing .env and config/secrets.yaml"
$envPath = Join-Path $RepoRoot ".env"
$envExamplePath = Join-Path $RepoRoot ".env.example"
$secretsPath = Join-Path $RepoRoot "config\secrets.yaml"
$secretsExamplePath = Join-Path $RepoRoot "config\secrets.yaml.example"

if (-not (Test-Path $envPath)) {
    Copy-Item $envExamplePath $envPath
    $detectedIp = Get-PrimaryLanIp
    if ($detectedIp) {
        (Get-Content $envPath) -replace "^HOST_LAN_IP=.*$", "HOST_LAN_IP=$detectedIp" | Set-Content $envPath
        Write-Ok "Created .env from template (detected LAN IP: $detectedIp)."
    } else {
        Write-Ok "Created .env from template. Update HOST_LAN_IP if needed."
    }
} else {
    Write-Ok ".env already exists (preserving existing values)."
}

if (-not (Test-Path $secretsPath)) {
    Copy-Item $secretsExamplePath $secretsPath
    Write-Ok "Created config/secrets.yaml from template."
} else {
    Write-Ok "config/secrets.yaml already exists (preserving existing values)."
}

$envMap = Get-EnvMap -Path $envPath
$ollamaModel = if ($envMap["OLLAMA_MODEL"]) { $envMap["OLLAMA_MODEL"] } else { "qwen3:8b" }
$composeProfiles = if ($envMap["COMPOSE_PROFILES"]) { $envMap["COMPOSE_PROFILES"] } else { "" }
$useLocalOllama = $composeProfiles -match "local-ollama"
$lanIp = if ($envMap["HOST_LAN_IP"]) { $envMap["HOST_LAN_IP"] } else { "localhost" }
$haPort = if ($envMap["HA_PORT"]) { $envMap["HA_PORT"] } else { "8123" }

# 3. Detect NVIDIA GPU support for Docker
Write-Step "Checking NVIDIA GPU acceleration support"
$composeFiles = @("docker-compose.yml")
$hasNvidia = $false

if (-not $NoGpu) {
    $nvidiaSmi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($nvidiaSmi) {
        $null = & nvidia-smi 2>&1
        if ($LASTEXITCODE -eq 0) {
            $hasNvidia = $true
        }
    }
}

if ($hasNvidia) {
    Write-Ok "NVIDIA GPU detected on host. Enabling docker-compose.gpu.yml override."
    $composeFiles += "docker-compose.gpu.yml"
} else {
    Write-Warn "No active NVIDIA GPU detected (or -NoGpu specified). Running Whisper on CPU."
}

# 4. Pull Ollama model (Host Ollama mode)
if (-not $SkipModelPull -and -not $useLocalOllama) {
    Write-Step "Checking Windows host Ollama and pulling model '$ollamaModel'"
    $ollamaReachable = $false
    try {
        $resp = Invoke-RestMethod -Uri "http://localhost:11434/api/tags" -Method Get -TimeoutSec 3
        $ollamaReachable = $true
    } catch {
        $ollamaReachable = $false
    }

    if ($ollamaReachable) {
        Write-Ok "Host Ollama is running at http://localhost:11434."
        if (Get-Command ollama -ErrorAction SilentlyContinue) {
            Write-Host "    Pulling $ollamaModel (this may take a few minutes on first run)..."
            & ollama pull $ollamaModel
            if ($LASTEXITCODE -eq 0) {
                Write-Ok "Model '$ollamaModel' is ready."
            } else {
                Write-Warn "Failed to pull '$ollamaModel'. You can run 'ollama pull $ollamaModel' manually."
            }
        } else {
            Write-Warn "'ollama' CLI not in PATH; pull '$ollamaModel' manually if not already cached."
        }
    } else {
        Write-Warn "Host Ollama not detected at http://localhost:11434."
        Write-Warn "Start Ollama on Windows (ensure OLLAMA_HOST=0.0.0.0:11434 if needed) or enable COMPOSE_PROFILES=local-ollama in .env."
    }
}

# 5. Start Docker Compose stack
Write-Step "Starting Ollie container stack"
$composeArgs = @("compose")
foreach ($f in $composeFiles) {
    $composeArgs += @("-f", $f)
}
$composeArgs += @("up", "-d", "--remove-orphans")

& docker @composeArgs
if ($LASTEXITCODE -ne 0 -and $hasNvidia) {
    Write-Warn "GPU container startup failed (NVIDIA Container Toolkit may not be configured in WSL2). Falling back to CPU mode..."
    & docker compose -f docker-compose.yml up -d --remove-orphans
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to start Docker Compose stack."
    }
} elseif ($LASTEXITCODE -ne 0) {
    throw "Failed to start Docker Compose stack."
}
Write-Ok "All containers are up."

# 6. Pull Ollama model (Containerized Ollama mode)
if (-not $SkipModelPull -and $useLocalOllama) {
    Write-Step "Pulling '$ollamaModel' inside containerized Ollama"
    Start-Sleep -Seconds 3
    & docker exec ollie-ollama ollama pull $ollamaModel
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "Model '$ollamaModel' pulled in ollie-ollama."
    } else {
        Write-Warn "Could not pull '$ollamaModel' in ollie-ollama. Run: docker exec ollie-ollama ollama pull $ollamaModel"
    }
}

# 7. Summary
Write-Step "Ollie is ready!"
Write-Host "    Local Web UI : http://localhost:$haPort" -ForegroundColor White
Write-Host "    LAN Web UI   : http://${lanIp}:$haPort" -ForegroundColor White
Write-Host "    Wyoming STT  : wyoming-whisper:10300" -ForegroundColor Gray
Write-Host "    Wyoming TTS  : wyoming-piper:10200" -ForegroundColor Gray
Write-Host "    Wake Word    : wyoming-openwakeword:10400" -ForegroundColor Gray
Write-Host "`n    See README.md for Assist pipeline & mobile Companion App pairing steps.`n" -ForegroundColor DarkCyan
