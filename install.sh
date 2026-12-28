#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Checking prerequisites..."
if ! command -v flutter >/dev/null 2>&1 && [[ ! -x "$HOME/flutter/bin/flutter" ]]; then
  echo "Error: Flutter SDK not found in PATH or ~/flutter/bin/flutter."
  echo "Install Flutter for Linux: https://docs.flutter.dev/get-started/install/linux"
  exit 1
fi

for cmd in clang cmake ninja pkg-config; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing build tool: $cmd"
    echo "On Debian/Ubuntu/Mint run: sudo apt install -y clang cmake ninja-build pkg-config libgtk-3-dev"
    exit 1
  fi
done

if ! pkg-config --exists gtk+-3.0; then
  echo "Missing GTK 3 development headers (gtk+-3.0)."
  echo "On Debian/Ubuntu/Mint run: sudo apt install -y libgtk-3-dev"
  exit 1
fi

echo "==> Building and installing Andy Desktop..."
bash "$PROJECT_DIR/scripts/rebuild_and_relaunch.sh" --relaunch
