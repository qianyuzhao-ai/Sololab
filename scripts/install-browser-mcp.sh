#!/bin/bash
# Explicit provisioning only. Never download a service while submitting a turn.
set -euo pipefail
version=1.17.0
dest="$HOME/.local/share/sololab/browser/$version"
node_path="$(node -p process.execPath)"
mkdir -p "$dest"
npm install --prefix "$dest" --no-audit --no-fund --ignore-scripts --save-exact "chrome-devtools-mcp@$version"
entry="$dest/node_modules/.bin/chrome-devtools-mcp"
test -r "$entry"
tmp="$(mktemp "$dest/.launcher.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
printf '#!/bin/bash\nexec %q %q "$@"\n' "$node_path" "$entry" > "$tmp"
chmod 755 "$tmp"
mv -f "$tmp" "$dest/chrome-devtools-mcp"
printf 'Installed chrome-devtools-mcp %s at %s\n' "$version" "$dest"
