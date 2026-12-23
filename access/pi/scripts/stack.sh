#!/usr/bin/env bash
# Per-feature Docker Compose wrapper for the Pi access stack.
# Each feature has its own deployment.yaml (renamed from compose.yaml).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.env"
VALID_STACKS=(warpgate headlamp cloudflared)

usage() {
  cat <<'EOF'
Usage:
  stack.sh <warpgate|headlamp|cloudflared> <docker-compose args...>
  stack.sh logs <stack> [docker-compose logs args...]
  stack.sh ps [docker-compose ps args...]
  stack.sh all <docker-compose args...>      # warpgate -> headlamp -> cloudflared (bootstrap convenience)

Examples:
  sudo ./scripts/stack.sh warpgate up -d
  sudo ./scripts/stack.sh headlamp up -d
  sudo ./scripts/stack.sh cloudflared up -d --force-recreate
  sudo ./scripts/stack.sh logs cloudflared --tail=100
  sudo ./scripts/stack.sh ps

The wrapper always runs:
  docker compose --env-file "$ROOT/.env" -f "$ROOT/<stack>/deployment.yaml" ...

It only touches the named feature's Compose project/container; other stacks
stay up. Before `up`, `start`, `restart`, or `run`, it refuses to continue if
that feature's config files still contain <<FILL-IN:...>> placeholders.
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ] || [ "${1:-}" = "help" ]; then
  usage
  exit 0
fi
if [ $# -lt 1 ]; then
  usage >&2
  exit 1
fi

command -v docker >/dev/null 2>&1 || { echo "ERROR: docker not found in PATH" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "ERROR: Docker Compose v2 plugin not available (docker compose)" >&2; exit 1; }
[ -f "$ENV_FILE" ] || { echo "ERROR: missing $ENV_FILE" >&2; exit 1; }

check_valid_stack() {
  local stack="$1" s
  for s in "${VALID_STACKS[@]}"; do
    if [ "$s" = "$stack" ]; then
      return 0
    fi
  done
  echo "ERROR: unknown stack '$stack' (expected one of: ${VALID_STACKS[*]})" >&2
  exit 1
}

check_stack_placeholders() {
  local stack="$1"
  local files=()
  case "$stack" in
    warpgate)
      files=("$ROOT/warpgate/warpgate.yaml")
      ;;
    headlamp)
      files=("$ROOT/headlamp/kubeconfig")
      ;;
    cloudflared)
      files=("$ENV_FILE")
      ;;
  esac
  local f
  for f in "${files[@]}"; do
    [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
    if grep -q '<<FILL-IN:' "$f"; then
      echo "ERROR: $f still contains <<FILL-IN:...>> placeholders." >&2
      echo "       Replace them directly in production before starting '$stack'." >&2
      exit 1
    fi
  done
}

compose_for() {
  local stack="$1"
  shift
  local file="$ROOT/$stack/deployment.yaml"
  [ -f "$file" ] || { echo "ERROR: missing $file" >&2; exit 1; }
  docker compose --env-file "$ENV_FILE" -f "$file" "$@"
}

cmd="$1"
shift

case "$cmd" in
  ps)
    for stack in "${VALID_STACKS[@]}"; do
      [ -f "$ROOT/$stack/deployment.yaml" ] || continue
      echo "=== $stack ==="
      compose_for "$stack" ps "$@"
    done
    exit 0
    ;;
  logs)
    [ $# -ge 1 ] || { echo "ERROR: usage: stack.sh logs <stack> [args...]" >&2; exit 1; }
    stack="$1"
    shift
    check_valid_stack "$stack"
    compose_for "$stack" logs "$@"
    exit 0
    ;;
  all)
    [ $# -ge 1 ] || { echo "ERROR: usage: stack.sh all <docker-compose args...>" >&2; exit 1; }
    for stack in warpgate headlamp cloudflared; do
      check_stack_placeholders "$stack"
      compose_for "$stack" "$@"
    done
    exit 0
    ;;
esac

check_valid_stack "$cmd"
[ $# -ge 1 ] || { usage >&2; exit 1; }
case "$1" in
  up|start|restart|run)
    check_stack_placeholders "$cmd"
    ;;
esac
compose_for "$cmd" "$@"
