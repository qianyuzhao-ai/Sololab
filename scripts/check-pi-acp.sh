#!/bin/bash
# Only send ACP initialize. The installer can check an unpublished candidate
# without changing the active launcher or submitting a model request.
set -euo pipefail
cd "$(dirname "$0")/.."
unset PI_ACP_ENABLE_EMBEDDED_CONTEXT
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
cargo test --manifest-path core/Cargo.toml --locked -p sololab-core --lib \
    session::pi_acceptance::managed_pi_capability_matrix -- --exact --ignored --nocapture 2>&1 | tee "$log"
# Cargo also succeeds when a renamed test filter matches nothing.
grep -Fq 'ACP v1 capability matrix passed' "$log" || {
    echo '未完成 Pi ACP 能力校验。' >&2
    exit 1
}
