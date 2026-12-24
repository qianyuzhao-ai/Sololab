#!/bin/bash
# Optional real ACP tests. Install nothing, leave the user's agent directory alone.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/check-pi-acp.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
archive="$work/pi-coding-agent.tgz"
if [[ -n "${SOLOLAB_PI_EXAMPLE_ARCHIVE:-}" ]]; then
    cp "$SOLOLAB_PI_EXAMPLE_ARCHIVE" "$archive"
else
    curl --fail --silent --show-error --location --max-time 120 --retry 2 \
        'https://registry.npmjs.org/@earendil-works/pi-coding-agent/-/pi-coding-agent-1.10.0.tgz' -o "$archive"
fi
printf '%s  %s\n' 'a8b6f0e05aa30d86a01151faea1a5571b894783fb4c2aefc181005a119f2a7f4' "$archive" | shasum -a 256 --check
tar -xzf "$archive" -C "$work" \
    package/examples/extensions/hello.ts \
    package/examples/extensions/permission-gate.ts \
    package/examples/extensions/protected-paths.ts
export SOLOLAB_PI_EXAMPLES="$work/package/examples/extensions"
cargo test --manifest-path core/Cargo.toml --locked -p sololab-core isolated_pi_ -- --ignored --nocapture
