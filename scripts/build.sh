#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$REPO_DIR/src"
SHADER_SRC="$REPO_DIR/shaders/obsidian-prism.glsl"

RUNTIME_DIR="$HOME/.config/ghostty-prism"
BIN_DIR="$RUNTIME_DIR/bin"
APP_DIR="$HOME/Applications/Ghostty Prism.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
GHOSTTY_SHADER_DIR="$HOME/.config/ghostty/shaders"

mkdir -p "$BIN_DIR" "$MACOS_DIR" "$GHOSTTY_SHADER_DIR"

echo "[1/4] Compiling prism-hook..."
swiftc -O -parse-as-library \
  "$SRC_DIR/HookBridge.swift" \
  -o "$BIN_DIR/prism-hook"
chmod +x "$BIN_DIR/prism-hook"

echo "[2/4] Compiling Ghostty Prism.app..."
swiftc -O -parse-as-library \
  -framework Cocoa \
  -framework CoreText \
  -framework QuartzCore \
  "$SRC_DIR/Models.swift" \
  "$SRC_DIR/TelemetryMonitor.swift" \
  "$SRC_DIR/WindowTracker.swift" \
  "$SRC_DIR/PetSprites.swift" \
  "$SRC_DIR/AuraOverlayView.swift" \
  "$SRC_DIR/CompanionDockView.swift" \
  "$SRC_DIR/AppMain.swift" \
  -o "$MACOS_DIR/GhosttyPrism"
chmod +x "$MACOS_DIR/GhosttyPrism"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>GhosttyPrism</string>
    <key>CFBundleIdentifier</key>
    <string>io.ghostty-prism.companion</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Ghostty Prism</string>
    <key>CFBundleDisplayName</key>
    <string>Ghostty Prism</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>用于读取 Ghostty 当前聚焦标签页的终端会话信息，仅在 Claude Code 会话中显示并精确跟随当前标签页。</string>
</dict>
</plist>
EOF

echo "[3/4] Syncing Ghostty shader..."
if [ -f "$SHADER_SRC" ]; then
  cp "$SHADER_SRC" "$GHOSTTY_SHADER_DIR/obsidian-prism.glsl"
fi

echo "[4/4] Signing locally (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Build succeeded:"
ls -lh "$BIN_DIR/prism-hook" "$MACOS_DIR/GhosttyPrism"

if [ "${1:-}" = "--restart" ]; then
  UID_NUM="$(id -u)"
  AGENT_LABEL="io.ghostty-prism.companion"
  PLIST_PATH="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
  if [ -f "$PLIST_PATH" ]; then
    cat > "$PLIST_PATH" << PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$AGENT_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$MACOS_DIR/GhosttyPrism</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ThrottleInterval</key>
    <integer>5</integer>
</dict>
</plist>
PLIST_EOF
    launchctl bootout "gui/$UID_NUM/$AGENT_LABEL" 2>/dev/null || true
    pkill -x GhosttyPrism 2>/dev/null || true
    sleep 0.3
    launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH"
    echo "Restarted Ghostty Prism.app via LaunchAgent ($AGENT_LABEL)"
  else
    pkill -x GhosttyPrism 2>/dev/null || true
    sleep 0.3
    open -a "$APP_DIR"
    echo "Restarted Ghostty Prism.app"
  fi
fi
