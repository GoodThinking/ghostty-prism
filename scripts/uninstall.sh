#!/usr/bin/env bash
set -euo pipefail

launchctl bootout "gui/$(id -u)/io.ghostty-prism.companion" 2>/dev/null || true
pkill -x GhosttyPrism 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/io.ghostty-prism.companion.plist"
rm -rf "$HOME/Applications/Ghostty Prism.app"
rm -f "/tmp/ghostty-prism-$(id -u).sock"

python3 - <<'PY'
import json, os

p = os.path.expanduser("~/.claude/settings.json")
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        data = json.load(f)
    hooks = data.get("hooks", {})
    for ev in list(hooks.keys()):
        kept = []
        for entry in hooks[ev]:
            sub = entry.get("hooks", [])
            if any("ghostty-prism/bin/prism-hook" in h.get("command", "") for h in sub):
                continue
            kept.append(entry)
        if kept:
            hooks[ev] = kept
        else:
            del hooks[ev]
    with open(p + ".tmp", "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(p + ".tmp", p)
PY

echo "Ghostty Prism 已卸载，~/.claude/settings.json 中的 prism-hook 条目已清理。"
