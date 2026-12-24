#!/bin/bash
# Install the project-approved Pi adapter without changing global npm packages.
set -euo pipefail
version=0.0.36
scripts="$(cd "$(dirname "$0")" && pwd)"
command -v cargo >/dev/null || { echo "Pi ACP 安装前的内核校验需要 Cargo。" >&2; exit 1; }
base="$HOME/.local/share/sololab"
dest="$base/pi-acp/$version"
launcher="$base/bin/pi-acp"
node_path="$(node -p process.execPath)"
pi_path="$(command -v pi)" || { echo "请先安装 Pi。"; exit 1; }
mkdir -p "$base/bin" "$dest"
npm install --prefix "$dest" --no-audit --no-fund --ignore-scripts --save-exact "pi-acp@$version"
entry="$dest/node_modules/pi-acp/dist/index.js"
test -r "$entry"
tmp="$(mktemp "$base/bin/.pi-acp.XXXXXX")"
trap 'unlink "$tmp" 2>/dev/null || true' EXIT
{
  echo '#!/bin/bash'
  echo 'export PI_ACP_ENABLE_EMBEDDED_CONTEXT=true'
  echo 'export PI_SKIP_VERSION_CHECK=1'
  printf 'export PATH=%q:%q:"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"\n' "$(dirname "$pi_path")" "$(dirname "$node_path")"
  printf 'exec %q %q "$@"\n' "$node_path" "$entry"
} > "$tmp"
chmod 755 "$tmp"
SOLOLAB_PI_CANDIDATE="$tmp" SOLOLAB_PI_EXPECTED_VERSION="$version" "$scripts/check-pi-acp.sh"
mv "$tmp" "$launcher"
printf 'Installed pi-acp %s at %s\n' "$version" "$launcher"
