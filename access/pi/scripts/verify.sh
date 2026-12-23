#!/usr/bin/env bash
# Local smoke checks for the Pi access stack. Never prints secret values.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.env"
FAIL=0
PASS=0

ok() { PASS=$((PASS + 1)); echo "  [PASS] $*"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $*"; }
info() { echo "  [INFO] $*"; }

echo "== Config files and placeholders =="
for f in ".env" "warpgate/warpgate.yaml" "headlamp/kubeconfig"; do
  if [ ! -f "$ROOT/$f" ]; then
    fail "missing $f"
  elif grep -q '<<FILL-IN:' "$ROOT/$f"; then
    fail "$f still contains <<FILL-IN:...>> placeholders"
  else
    ok "$f exists and has no placeholders"
  fi
done

echo "== Docker and containers =="
if ! command -v docker >/dev/null 2>&1; then
  fail "docker not found in PATH"
else
  if docker compose version >/dev/null 2>&1; then
    ok "docker compose available"
  else
    fail "Docker Compose v2 plugin not available"
  fi

  for pair in "warpgate:niploy-warpgate" "headlamp:niploy-headlamp" "cloudflared:niploy-cloudflared"; do
    stack="${pair%%:*}"
    cname="${pair##*:}"
    if docker ps --filter "name=^/${cname}$" --filter "status=running" --format '{{.Names}}' 2>/dev/null | grep -q "$cname"; then
      ok "$stack container ($cname) is running"
    else
      fail "$stack container ($cname) is not running"
    fi
    if [ -f "$ROOT/$stack/deployment.yaml" ] && [ -f "$ENV_FILE" ]; then
      if docker compose --env-file "$ENV_FILE" -f "$ROOT/$stack/deployment.yaml" config -q >/dev/null 2>&1; then
        ok "$stack deployment.yaml parses"
      else
        fail "$stack deployment.yaml does not parse"
      fi
    fi
  done

fi

echo "== Local HTTP endpoints =="
if command -v curl >/dev/null 2>&1; then
  code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 5 https://127.0.0.1:8888 2>/dev/null || true)"
  if [ -n "$code" ] && [ "$code" != "000" ]; then
    ok "Warpgate HTTP localhost:8888 responded (HTTP $code)"
  else
    fail "Warpgate HTTP localhost:8888 did not respond"
  fi
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:4466/ 2>/dev/null || true)"
  if [ -n "$code" ] && [ "$code" != "000" ]; then
    ok "Headlamp localhost:4466 responded (HTTP $code)"
  else
    fail "Headlamp localhost:4466 did not respond"
  fi
else
  info "curl not installed; skipping HTTP endpoint checks"
fi

echo "== Listener exposure (loopback only) =="
if command -v ss >/dev/null 2>&1; then
  for port in 8888 2222 8443 4466; do
    addrs="$(ss -ltnH 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {print $4}' || true)"
    if [ -z "$addrs" ]; then
      info "port $port not listening"
      continue
    fi
    bad="$(printf '%s\n' "$addrs" | grep -vE '^(127\.0\.0\.1|\[::1\]):' || true)"
    if [ -n "$bad" ]; then
      fail "port $port is not loopback-only: $bad"
    else
      ok "port $port is loopback-only"
    fi
  done
else
  info "ss not installed; skipping listener exposure checks"
fi

echo "== Optional kubectl check =="
if command -v kubectl >/dev/null 2>&1; then
  if kubectl auth whoami >/dev/null 2>&1; then
    ok "kubectl auth whoami succeeded with current KUBECONFIG"
  else
    info "kubectl present but current KUBECONFIG is not usable/configured"
  fi
else
  info "kubectl not installed; skipping"
fi

echo
echo "Summary: $PASS passed, $FAIL failed"
if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
exit 0
