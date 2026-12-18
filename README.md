# Andy Desktop

A standalone Flutter desktop client for Antigravity (`agy acp --stdio`) with an AMOLED + Gruvbox Cream theme, Halo + Shimmer activity FX, inline `sudo` askpass, smart model routing, quota fallback (FreeLLMAPI / Ollama), and a Tailscale-ready mobile web remote.

## Features

- **AMOLED + Gruvbox Cream UI**: Pure `#000000` canvas, `#0b0c0e` reply cards, `#fabd2f` / `#fe8019` accents, and a Halo + Shimmer busy indicator.
- **Built-in Setup Pipeline (`/setup`)**: Interactive GUI wizard on first launch explaining each optional module (Askpass, FreeLLMAPI, Ollama, Tailscale Remote, Workspace Memory) with one-click presets (`Core Only` or `Full Stack`).
- **Inline Sudo Bridge (`andy-askpass`)**: Prompts for admin passwords inside the app and clears `sudo` credentials (`sudo -k`) on exit.
- **Quota & Offline Fallback**: Automatically falls back to local FreeLLMAPI (`127.0.0.1:3001`) or Ollama (`127.0.0.1:11434`) when quota limits hit.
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

## License

MIT
