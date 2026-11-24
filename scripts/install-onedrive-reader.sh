#!/usr/bin/env bash
# Install the Mini's local reader code. No cloud calls, login or registration by default.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REGISTER=false
case "${1:-}" in
  "") ;;
  --register-codex) REGISTER=true ;;
  *) echo "usage: $0 [--register-codex]" >&2; exit 2 ;;
esac
DEST="$HOME/Library/Application Support/TriCap/OneDrive"
mkdir -p "$DEST"
chmod 700 "$DEST"
cp "$ROOT/scripts/onedrive-ref.py" "$ROOT/scripts/onedrive-mcp.py" "$DEST/"
if [[ ! -f "$DEST/config.json" ]]; then
  /usr/bin/python3 -B "$DEST/onedrive-ref.py" configure --role reader --rclone "$DEST/bin/rclone"
fi
if [[ "$REGISTER" == true ]]; then
  CODEX_BIN="$(command -v codex || true)"
  if [[ -z "$CODEX_BIN" && -x /Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex ]]; then
    CODEX_BIN=/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex
  fi
  [[ -n "$CODEX_BIN" ]] || { echo "Codex CLI not found; reader code is installed, registration not changed." >&2; exit 1; }
  if "$CODEX_BIN" mcp get tricap-onedrive >/dev/null 2>&1; then
    echo "Existing tricap-onedrive entry preserved; verify its command before changing it."
  else
    "$CODEX_BIN" mcp add tricap-onedrive -- /usr/bin/python3 -B "$DEST/onedrive-mcp.py"
  fi
fi
/usr/bin/python3 -B "$DEST/onedrive-ref.py" status
