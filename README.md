# Andy Desktop

A standalone Flutter desktop client for Antigravity (`agy acp --stdio`) with an AMOLED + Gruvbox Cream theme, Halo + Shimmer activity FX, inline `sudo` askpass, smart model routing, quota fallback (FreeLLMAPI / Ollama), and a Tailscale-ready mobile web remote.

## Features

- **AMOLED + Gruvbox Cream UI**: Pure `#000000` canvas, `#0b0c0e` reply cards, `#fabd2f` / `#fe8019` accents, and a Halo + Shimmer busy indicator.
- **In-App Workspace Switcher & Creator**: Click the top-bar folder pill to switch between existing workspaces, browse folders, or create a new project folder without leaving the app.
- **Built-in Setup Pipeline (`/setup`)**: Interactive GUI wizard on first launch explaining each optional module (Askpass, FreeLLMAPI, Ollama, Tailscale Remote, Workspace Memory) with one-click presets (`Core Only` or `Full Stack`).
- **Inline Sudo Bridge (`andy-askpass`)**: Prompts for admin passwords inside the app and clears `sudo` credentials (`sudo -k`) on exit.
- **Quota & Offline Fallback**: Automatically falls back to local FreeLLMAPI (`127.0.0.1:3001`) or Ollama (`127.0.0.1:11434`) when quota limits hit, with exact SSE/NDJSON usage parsing (`stream_options.include_usage` and Ollama `eval_count`) plus a char-based fallback estimate.
- **Built-in Web Context & Usage Commands**: Use `/web <query>` to search, `/fetch <url>` to read a page safely (prefers local `scrapling --ai-targeted` Markdown extraction with an SSRF-guarded Dart HTTP fallback), and `/usage` to view local daily token counts (plus `codeburn` Antigravity stats when installed). The top bar also shows live context window `%` with a token breakdown tooltip.
- **Optional Local Power Tools**: Auto-detects `rtk` (`/rtk`, compact `/diff` and `/handoff`), `skylos` (`/scan`), `ai-memory` (`/memory [query]`), `codeburn` (`/usage`), `scrapling` (`/fetch`), and `Handy` (`/voice` or mic button) from `~/.local/bin/` and degrades gracefully when not installed.
- **Mobile Remote Web UI**: Optional WebSocket + HTTP remote on port `47832` (auto-binds Tailscale when available).

## Quick Start (Linux)

```bash
git clone https://github.com/AaronStoneA113/andy-desktop.git
cd andy-desktop
./install.sh
```

`install.sh` checks build dependencies, compiles the release binary, installs the `.desktop` launcher, and opens Andy directly into the Setup Pipeline GUI.

## Running from Terminal (macOS & Windows)

macOS and Windows runner scaffolding is included for terminal builds:

```bash
# macOS
flutter run -d macos

# Windows
flutter run -d windows
```

## Optional Fallback LLMs Setup

You can configure these inside `/setup` in the app, or set them up ahead of time:

### 1. FreeLLMAPI (Cloud Quota Fallback on `127.0.0.1:3001`)
1. Get a free API key from **NVIDIA NIM** ([https://build.nvidia.com](https://build.nvidia.com)) or **Groq** ([https://console.groq.com](https://console.groq.com)).
2. Clone and start FreeLLMAPI with Docker:
   ```bash
   git clone https://github.com/AaronStoneA113/freellmapi.git
   cd freellmapi
   docker compose up -d
   ```
3. Paste your API key into the **Cloud Quota Fallback (FreeLLMAPI)** card in `/setup` (saved locally with `chmod 600`).

### 2. Ollama (Offline Local Fallback on `127.0.0.1:11434`)
1. Install Ollama:
   ```bash
   curl -fsSL https://ollama.com/install.sh | sh
   ```
2. Pull the default model (or any model you prefer):
   ```bash
   ollama pull qwen2.5:3b
   ```
3. Enable **Offline Local Fallback (Ollama)** in `/setup` and set the model name.

## License

MIT
