# Ollie — Reproducible Local AI Voice Assistant

Ollie is an **Infrastructure-as-Code** repository for a 100% local, privacy-first AI voice assistant powered by **Home Assistant (Assist)**, the **Wyoming protocol** (`faster-whisper`, `piper`, `openWakeWord`), and **Ollama**, running on **Docker Desktop for Windows (WSL2)** with automatic NVIDIA GPU detection and graceful CPU fallback.

---

## Architecture

```mermaid
flowchart LR
    Phone["Phone / Tablet<br/>(HA Companion App)"] <-->|"LAN HTTP/WS :8123"| HA["Home Assistant<br/>(ollie-homeassistant)"]
    HA <-->|"Wyoming STT :10300"| Whisper["Wyoming Whisper<br/>(faster-whisper)"]
    HA <-->|"Wyoming TTS :10200"| Piper["Wyoming Piper<br/>(Local Voice)"]
    HA <-->|"Wake Word :10400"| OWW["Wyoming OpenWakeWord"]
    HA <-->|"LLM API :11434"| OllamaHost["Windows Host Ollama<br/>(host.docker.internal)"]
    HA <-.->|"Optional profile:<br/>local-ollama"| OllamaDocker["Containerized Ollama<br/>(ollie-ollama)"]
```

### Services Included
| Service | Container | Port | Purpose |
| :--- | :--- | :--- | :--- |
| **Home Assistant** | `ollie-homeassistant` | `8123` | Core automation engine, Assist pipeline, Mobile App backend |
| **Wyoming Whisper** | `ollie-whisper` | `10300` | Local Speech-to-Text (`faster-whisper`, GPU or CPU) |
| **Wyoming Piper** | `ollie-piper` | `10200` | Natural local Text-to-Speech |
| **Wyoming OpenWakeWord** | `ollie-openwakeword` | `10400` | Local wake-word detection (`hey_jarvis` preloaded) |
| **Ollama (Optional)** | `ollie-ollama` | `11434` | Containerized LLM (disabled by default; uses Windows host Ollama) |

---

## Prerequisites (Windows)

1. **Docker Desktop for Windows** with **WSL2 backend** enabled.
2. **Ollama for Windows** (default mode): Install from [ollama.com](https://ollama.com).
   - Ensure Ollama listens on all interfaces so Docker containers can reach it via `host.docker.internal:11434`:
     - Set Windows user environment variable `OLLAMA_HOST=0.0.0.0:11434` and restart Ollama.
3. *(Optional)* **NVIDIA GPU Acceleration**: Install recent NVIDIA Windows drivers (Docker Desktop WSL2 automatically shares GPU access when configured). If unavailable, `bootstrap.ps1` falls back to CPU mode automatically.

---

## Quick Start (One-Command Bootstrap)

Open PowerShell in the repository root and run:

```powershell
.\scripts\bootstrap.ps1
```

This script will:
1. Validate Docker Desktop & WSL2.
2. Create `.env` (from `.env.example`, auto-detecting your LAN IP) and `config/secrets.yaml` (from `config/secrets.yaml.example`).
3. Detect NVIDIA GPU availability and apply `docker-compose.gpu.yml` if supported (falling back to CPU otherwise).
4. Pull your configured Ollama tool-calling model (default: `qwen3:8b`).
5. Start the entire stack.

Once running, open **Home Assistant** at:
- Local PC: `http://localhost:8123`
- LAN Devices: `http://<HOST_LAN_IP>:8123`

---

## Configuring the Voice Pipeline (Assist)

After completing Home Assistant's initial onboarding wizard:

1. **Add Wyoming Services** (`Settings` → `Devices & Services` → `Add Integration` → `Wyoming Protocol`):
   - **Whisper (STT):** Host `wyoming-whisper`, Port `10300`
   - **Piper (TTS):** Host `wyoming-piper`, Port `10200`
   - **OpenWakeWord:** Host `wyoming-openwakeword`, Port `10400`
2. **Add Ollama Conversation Agent** (`Settings` → `Devices & Services` → `Add Integration` → `Ollama`):
   - URL: `http://host.docker.internal:11434` (or `http://ollama:11434` if using `local-ollama` profile)
   - Select model `qwen3:8b` and enable **"Assist" / tool calling**.
3. **Create Ollie's Voice Assistant** (`Settings` → `Voice Assistants` → `Add Assistant`):
   - **Name:** `Ollie`
   - **Conversation agent:** `Ollama`
   - **Speech-to-text:** `faster-whisper`
   - **Text-to-speech:** `piper`
   - **Wake word:** `openwakeword` (`hey_jarvis`)
   - Set **Ollie** as your **Preferred** assistant.
4. **Expose Ollie's Scripts** (`Settings` → `Voice Assistants` → `Expose`):
   - Expose `script.ollie_system_status_check`, `script.ollie_morning_briefing`, `script.ollie_set_focus_mode`, `script.ollie_set_normal_mode`, and `script.ollie_toggle_mute` so the LLM can invoke them by voice.

---

## Phone & Tablet LAN Pairing

### 1. Allow Port `8123` in Windows Firewall
Run PowerShell as Administrator once so LAN devices can reach Home Assistant:

```powershell
New-NetFirewallRule -DisplayName "Ollie Home Assistant (8123)" -Direction Inbound -LocalPort 8123 -Protocol TCP -Action Allow
```

### 2. Pair via Home Assistant Companion App (Recommended)
1. Install **Home Assistant** from the Google Play Store (Android) or App Store (iOS).
2. Connect your phone/tablet to the same Wi-Fi network as your Windows PC.
3. Open the app → **Enter Address Manually** → `http://<HOST_LAN_IP>:8123` (check `.env` for your detected `HOST_LAN_IP`).
4. Sign in with your Home Assistant credentials.
5. Tap the **Assist** icon (or add an Assist widget/shortcut to your home screen) to talk to Ollie over LAN WebSockets.

> **Note on Browser Microphone Access:** Mobile browsers (Chrome/Safari) block microphone access on plain `http://` LAN URLs. Use the **Home Assistant Companion App** for native microphone/Assist support over HTTP, or place a local reverse proxy (e.g., Caddy/Nginx with local TLS) in front of port `8123` if you need browser-based mic access.

---

## Switching to Containerized Ollama

By default, Ollie bridges to your Windows host Ollama (`http://host.docker.internal:11434`). To run Ollama inside Docker instead:

1. Edit `.env`:
   ```env
   COMPOSE_PROFILES=local-ollama
   OLLAMA_HOST=http://ollama:11434
   ```
2. Run `.\scripts\bootstrap.ps1`.

---

## Backup, Reset & Rebuild

### Create a State Backup
Exports `config/.storage`, SQLite databases, logs, `.env`, and `config/secrets.yaml` to `backups/ollie-state-<timestamp>.zip`:

```powershell
.\scripts\backup-state.ps1
```

### Wipe Runtime State & Rebuild Cleanly
Stops containers, creates a safety backup, wipes `.storage/`, `*.db*`, and `*.log*` while **preserving all YAML configs and Git-tracked files**, and rebuilds the stack:

```powershell
.\scripts\reset-and-rebuild.ps1
```

Optional flags:
- `-Force`: Skip the `RESET` confirmation prompt.
- `-SkipBackup`: Skip the automatic pre-wipe backup.
- `-PurgeModels`: Also delete downloaded Whisper/Piper/OpenWakeWord/Ollama Docker volumes.
