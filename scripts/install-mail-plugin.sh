#!/usr/bin/env bash
# Install the Type4Me mail plugin (com.type4u.mail) into the app's external
# plugin directory: "$HOME/Library/Application Support/Type4Me/plugins/com.type4u.mail/"
# The old copy is removed first; plugin.py keeps its executable bit.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCE_DIR="$REPO_ROOT/plugins/com.type4u.mail"
TARGET_ROOT="$HOME/Library/Application Support/Type4Me/plugins"
TARGET_DIR="$TARGET_ROOT/com.type4u.mail"

if [ ! -f "$SOURCE_DIR/manifest.json" ] || [ ! -f "$SOURCE_DIR/plugin.py" ]; then
  echo "mail plugin sources missing: $SOURCE_DIR" >&2
  exit 1
fi

mkdir -p "$TARGET_ROOT"
rm -rf "$TARGET_DIR"
cp -R "$SOURCE_DIR" "$TARGET_DIR"
chmod +x "$TARGET_DIR/plugin.py"

# Do not ship local state or bytecode from a development checkout.
rm -rf "$TARGET_DIR/store"
find "$TARGET_DIR" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true

echo "installed mail plugin -> $TARGET_DIR"
