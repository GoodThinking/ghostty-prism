#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$REPO_DIR/scripts/build.sh"

echo "Configuring Claude Code async hooks in ~/.claude/settings.json..."
python3 - <<'PY'
import json, os, shutil

settings_path = os.path.expanduser("~/.claude/settings.json")
os.makedirs(os.path.dirname(settings_path), exist_ok=True)
if os.path.exists(settings_path):
    backup_path = settings_path + ".bak-before-ghostty-prism"
    if not os.path.exists(backup_path):
        shutil.copy2(settings_path, backup_path)
    with open(settings_path, "r", encoding="utf-8") as f:
        data = json.load(f)
else:
    data = {}

hooks = data.setdefault("hooks", {})
hook_bin = os.path.expanduser("~/.config/ghostty-prism/bin/prism-hook")

events = [
    "SessionStart",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "PostToolUseFailure",
    "SubagentStart",
    "SubagentStop",
    "Notification",
    "Stop",
    "SessionEnd",
]

for ev in events:
    cmd = f'"{hook_bin}" {ev}'
    entries = hooks.setdefault(ev, [])
    cleaned = []
    for entry in entries:
        subhooks = entry.get("hooks", [])
        if any("ghostty-prism/bin/prism-hook" in h.get("command", "") for h in subhooks):
            continue
        cleaned.append(entry)
    cleaned.append({
        "hooks": [
            {
                "type": "command",
                "command": cmd,
                "timeout": 3,
                "async": True,
            }
        ]
    })
    hooks[ev] = cleaned

tmp_path = settings_path + ".tmp"
with open(tmp_path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.replace(tmp_path, settings_path)
PY

UID_NUM="$(id -u)"
AGENT_LABEL="io.ghostty-prism.companion"
PLIST_PATH="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
if [ -f "$PLIST_PATH" ]; then
  launchctl bootout "gui/$UID_NUM/$AGENT_LABEL" 2>/dev/null || true
  pkill -x GhosttyPrism 2>/dev/null || true
  sleep 0.3
  launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH"
else
  pkill -x GhosttyPrism 2>/dev/null || true
  sleep 0.3
  open -a "$HOME/Applications/Ghostty Prism.app"
fi

cat << 'EOF'

安装完成！
如需同时启用黑曜石呼吸底光与光标光谱拖尾，请在 Ghostty 配置文件中加入：
  custom-shader = ~/.config/ghostty/shaders/obsidian-prism.glsl
  custom-shader-animation = true
然后在 Ghostty 中按 Cmd + Shift + , 热重载。
EOF
