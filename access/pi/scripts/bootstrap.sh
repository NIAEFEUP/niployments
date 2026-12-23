#!/usr/bin/env bash
# Bring up the Pi access stack in order: Warpgate -> Headlamp -> cloudflared.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run with sudo: sudo ./scripts/bootstrap.sh" >&2
  exit 1
fi

for cmd in docker grep; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: '$cmd' not found in PATH" >&2; exit 1; }
done
docker compose version >/dev/null 2>&1 || {
  echo "ERROR: Docker Compose v2 plugin not available (docker compose)" >&2
  exit 1
}

required_files=(
  ".env"
  "warpgate/warpgate.yaml"
  "warpgate/deployment.yaml"
  "headlamp/kubeconfig"
  "headlamp/deployment.yaml"
  "cloudflared/deployment.yaml"
)
missing=0
for f in "${required_files[@]}"; do
  if [ ! -f "$ROOT/$f" ]; then
    echo "ERROR: missing required file: $ROOT/$f" >&2
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 1

bad=0
for f in ".env" "warpgate/warpgate.yaml" "headlamp/kubeconfig"; do
  if grep -q '<<FILL-IN:' "$ROOT/$f"; then
    echo "ERROR: $ROOT/$f still contains <<FILL-IN:...>> placeholders." >&2
    bad=1
  fi
done
if [ "$bad" -ne 0 ]; then
  echo "Replace all placeholders directly in production before running bootstrap." >&2
  exit 1
fi

mkdir -p "$ROOT/warpgate/data"
chmod 700 "$ROOT/warpgate/data"
chmod 600 "$ROOT/.env" "$ROOT/warpgate/warpgate.yaml" "$ROOT/headlamp/kubeconfig"
chmod +x "$ROOT"/scripts/*.sh

if [ ! -f "$ROOT/warpgate/data/tls.certificate.pem" ] || [ ! -f "$ROOT/warpgate/data/tls.key.pem" ]; then
  cat >&2 <<EOF
ERROR: Warpgate TLS certificate/key not found:
  $ROOT/warpgate/data/tls.certificate.pem
  $ROOT/warpgate/data/tls.key.pem

Run the one-time Warpgate setup step first (see DEPLOYMENT.md):
  sudo docker run --rm -it -v $ROOT/warpgate/data:/data \\
    ghcr.io/warp-tech/warpgate:v0.32.0 setup
Then edit $ROOT/warpgate/warpgate.yaml, and re-run this script.
EOF
  exit 1
fi

"$ROOT/scripts/stack.sh" warpgate up -d
"$ROOT/scripts/stack.sh" headlamp up -d
"$ROOT/scripts/stack.sh" cloudflared up -d

cat <<EOF
Core stacks started: warpgate, headlamp, cloudflared.
Check status:  ./scripts/verify.sh
Logs:  sudo ./scripts/stack.sh logs <warpgate|headlamp|cloudflared> --tail=100
EOF
