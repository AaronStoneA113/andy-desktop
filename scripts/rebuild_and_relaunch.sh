#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="$HOME/.local/opt/andy"
BIN_LINK="$HOME/.local/bin/andy"
ICON_DST="$HOME/.local/share/icons/hicolor/256x256/apps/andy.png"
DESKTOP_DST="$HOME/.local/share/applications/andy.desktop"

FLUTTER_BIN="$(command -v flutter || true)"
if [[ -z "$FLUTTER_BIN" ]]; then
  FLUTTER_BIN="$HOME/flutter/bin/flutter"
fi

cd "$PROJECT_DIR"
"$FLUTTER_BIN" build linux --release

STAGE_DIR="$INSTALL_DIR.staging"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR" "$(dirname "$BIN_LINK")" "$(dirname "$ICON_DST")" "$(dirname "$DESKTOP_DST")"
cp -a "$PROJECT_DIR/build/linux/x64/release/bundle/." "$STAGE_DIR/"

rm -rf "$INSTALL_DIR.old"
if [[ -d "$INSTALL_DIR" ]]; then
  mv "$INSTALL_DIR" "$INSTALL_DIR.old"
fi
mv "$STAGE_DIR" "$INSTALL_DIR"
rm -rf "$INSTALL_DIR.old"

rm -f "$BIN_LINK"
cp -f "$PROJECT_DIR/scripts/andy-askpass" "$INSTALL_DIR/andy-askpass"
chmod +x "$INSTALL_DIR/andy-askpass"
ln -sf "$INSTALL_DIR/andy-askpass" "$HOME/.local/bin/andy-askpass"
cat > "$BIN_LINK" <<EOF
#!/usr/bin/env bash
nohup "$INSTALL_DIR/andy" "\$@" </dev/null >/dev/null 2>&1 &
EOF
chmod +x "$BIN_LINK"
cp -f "$PROJECT_DIR/assets/icon/andy_icon.png" "$ICON_DST"

if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
fi

cat > "$DESKTOP_DST" <<EOF
[Desktop Entry]
Name=Andy
Comment=Antigravity Desktop Assistant
Exec=$INSTALL_DIR/andy
Icon=$ICON_DST
Terminal=false
Type=Application
Categories=Development;Utility;
StartupWMClass=com.andy.desktop
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$(dirname "$DESKTOP_DST")" || true
fi

if [[ "${1:-}" == "--relaunch" ]]; then
  pkill -x andy || true
  sleep 0.3
  nohup "$INSTALL_DIR/andy" >/dev/null 2>&1 &
fi

echo "Installed Andy to $INSTALL_DIR ($BIN_LINK)"
