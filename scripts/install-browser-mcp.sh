#!/bin/bash
# Explicit provisioning only. Never download a service while submitting a turn.
set -euo pipefail
version=1.17.0
dest="$HOME/.local/share/sololab/browser/$version"
node_path="$(node -p process.execPath)"
node -e 'const [major, minor] = process.versions.node.split(".").map(Number);
if (!(major >= 23 || (major === 22 && minor >= 12) || (major === 20 && minor >= 19))) {
  console.error("请使用 Node.js 20.19+（20.x）、22.12+（22.x）或 23 及以上版本。");
  process.exit(1);
}'
mkdir -p "$dest"
npm install --prefix "$dest" --no-audit --no-fund --ignore-scripts --save-exact "chrome-devtools-mcp@$version"
entry="$dest/node_modules/.bin/chrome-devtools-mcp"
test -r "$entry"
node "$(dirname "$0")/prepare-browser-mcp.mjs" "$dest"
tmp="$(mktemp "$dest/.launcher.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
printf '#!/bin/bash\nexec %q %q "$@"\n' "$node_path" "$entry" > "$tmp"
chmod 755 "$tmp"
printf '%s\n' "$node_path" > "$dest/node-path"
mv -f "$tmp" "$dest/chrome-devtools-mcp"
printf 'Installed chrome-devtools-mcp %s at %s\n' "$version" "$dest"
