#!/bin/bash
# Install the pinned ACP adapter for GUI launches without changing global npm packages.
set -euo pipefail
version=2.16.1
base="$HOME/.local/share/sololab"
dest="$base/codex-acp/$version"
launcher="$base/bin/codex-acp"
node_path="$(node -p process.execPath)"
mkdir -p "$base/bin" "$dest"
npm install --prefix "$dest" --no-audit --no-fund --ignore-scripts --save-exact "@agentclientprotocol/codex-acp@$version"
entry="$dest/node_modules/@agentclientprotocol/codex-acp/dist/index.js"
test -r "$entry"
tmp="$(mktemp "$base/bin/.codex-acp.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
{
  printf '%s\n' '#!/bin/bash' 'export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"'
  printf 'exec %q %q "$@"\n' "$node_path" "$entry"
} > "$tmp"
chmod 755 "$tmp"
mv -f "$tmp" "$launcher"
printf 'Installed codex-acp %s at %s\n' "$version" "$launcher"
