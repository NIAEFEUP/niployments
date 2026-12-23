#!/usr/bin/env bash
# Build a developer laptop kubeconfig for the Warpgate Kubernetes target
# `niploy-admin` through Cloudflare Tunnel (https://kube.nifeup.com).
#
# Run this on your laptop, NOT on the Pi. Do not commit the generated file.
set -euo pipefail

SERVER="https://kube.nifeup.com"
PATH_PREFIX=""
TOKEN="${WARPGATE_API_TOKEN:-}"
OUTPUT="${HOME}/.kube/config"
FORCE=0

usage() {
  cat <<'EOF'
Usage: make-user-kubeconfig.sh [options]

Options:
  --server URL        Cluster server base URL (default: https://kube.nifeup.com)
  --path PREFIX       Warpgate target path prefix copied from the generated
                      kubeconfig for the `niploy-admin` target (e.g. /kubernetes/niploy-admin)
  --token TOKEN       Warpgate API token (or set WARPGATE_API_TOKEN; prompted if omitted)
  -o, --output FILE   Output kubeconfig path (default: ~/.kube/config)
  --force             Overwrite output file if it already exists
  -h, --help          Show this help

Steps:
  1. Log in to https://warpgate.nifeup.com with Google SSO.
  2. Open the `niploy-admin` Kubernetes target and copy the target path prefix
     from its generated kubeconfig/connection instructions.
  3. Create a Warpgate API token in your profile and pass it here or via
     WARPGATE_API_TOKEN (do not put it in shell history on shared machines).
  4. Run: k9s   (or: kubectl get nodes)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --server)
      [ $# -ge 2 ] || { echo "ERROR: --server needs a value" >&2; exit 1; }
      SERVER="$2"; shift 2 ;;
    --path|--server-path)
      [ $# -ge 2 ] || { echo "ERROR: --path needs a value" >&2; exit 1; }
      PATH_PREFIX="$2"; shift 2 ;;
    --token)
      [ $# -ge 2 ] || { echo "ERROR: --token needs a value" >&2; exit 1; }
      TOKEN="$2"; shift 2 ;;
    -o|--output)
      [ $# -ge 2 ] || { echo "ERROR: --output needs a value" >&2; exit 1; }
      OUTPUT="$2"; shift 2 ;;
    --force)
      FORCE=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 1 ;;
  esac
done

if [ -z "$TOKEN" ]; then
  if [ -t 0 ]; then
    read -r -s -p "Warpgate API token: " TOKEN
    echo
  else
    echo "ERROR: no Warpgate API token supplied (use --token or WARPGATE_API_TOKEN)" >&2
    exit 1
  fi
fi
[ -n "$TOKEN" ] || { echo "ERROR: empty Warpgate API token" >&2; exit 1; }

if [ -n "$PATH_PREFIX" ]; then
  case "$PATH_PREFIX" in
    /*) ;;
    *) PATH_PREFIX="/$PATH_PREFIX" ;;
  esac
  PATH_PREFIX="${PATH_PREFIX%/}"
fi
SERVER="${SERVER%/}"
SERVER_URL="${SERVER}${PATH_PREFIX}"

if [ -e "$OUTPUT" ] && [ "$FORCE" -ne 1 ]; then
  echo "ERROR: $OUTPUT already exists; choose another --output or pass --force" >&2
  exit 1
fi
mkdir -p "$(dirname "$OUTPUT")"
umask 077

cat > "$OUTPUT" <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: niploy
    cluster:
      server: ${SERVER_URL}
contexts:
  - name: niploy
    context:
      cluster: niploy
      user: warpgate
current-context: niploy
users:
  - name: warpgate
    user:
      token: ${TOKEN}
EOF
chmod 600 "$OUTPUT"
echo "Wrote kubeconfig to $OUTPUT"
echo "Server: $SERVER_URL"
echo "Next: kubectl auth whoami && kubectl get nodes && k9s"
echo "Do not commit $OUTPUT."
