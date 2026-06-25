#!/usr/bin/env bash
# Installer for claude-statusline.
# Copies statusline.sh into ~/.claude/ and wires it into settings.json safely.
# Idempotent: re-running just refreshes the script and the settings pointer.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
TARGET="$CLAUDE_DIR/statusline.sh"
SETTINGS="$CLAUDE_DIR/settings.json"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '\033[38;5;78m✓\033[0m %s\n' "$1"; }
warn() { printf '\033[38;5;214m!\033[0m %s\n' "$1"; }

bold "Installing claude-statusline → $CLAUDE_DIR"

# --- dependency check ------------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  warn "jq is not installed — the status line needs it to render."
  echo "  Install it with:  brew install jq   (macOS)"
  echo "                    apt install jq    (Debian/Ubuntu)"
  echo "  Then re-run ./install.sh"
  exit 1
fi
ok "jq found"

# --- copy script -----------------------------------------------------------
mkdir -p "$CLAUDE_DIR"
cp "$SRC_DIR/statusline.sh" "$TARGET"
chmod +x "$TARGET"
ok "copied statusline.sh → $TARGET"

# --- wire into settings.json ----------------------------------------------
statusline_json="$(jq -n --arg cmd "$TARGET" \
  '{statusLine: {type: "command", command: $cmd}}')"

if [ -f "$SETTINGS" ]; then
  if ! jq empty "$SETTINGS" >/dev/null 2>&1; then
    warn "$SETTINGS exists but isn't valid JSON — not touching it."
    echo "  Add this manually inside the top-level object:"
    echo "$statusline_json" | jq .
    exit 1
  fi
  backup="$SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
  cp "$SETTINGS" "$backup"
  ok "backed up existing settings.json → $backup"
  tmp="$(mktemp)"
  jq --arg cmd "$TARGET" \
    '.statusLine = {type: "command", command: $cmd}' "$SETTINGS" > "$tmp"
  mv "$tmp" "$SETTINGS"
  ok "updated statusLine in settings.json"
else
  echo "$statusline_json" | jq . > "$SETTINGS"
  ok "created settings.json with statusLine"
fi

echo
bold "Done. Restart Claude Code to see the status line."
