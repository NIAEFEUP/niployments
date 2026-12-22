#!/bin/bash
set -e

DIR=$(dirname "$0")

# Never run the prod tunnel on a local kind cluster
CONTEXT=$(kubectl config current-context)
if [[ "$CONTEXT" == kind-* ]]; then
  echo "Refusing to deploy to kind context '$CONTEXT'." >&2
  exit 1
fi

# Deploy traefik, traefik/dashboard and longhorn first: without their routes the tunnel only serves 404s
kubectl -n kube-system get ingressroute.traefik.io traefik-dashboard-tunnel
kubectl -n longhorn-system get ingressroute.traefik.io longhorn-frontend

kubectl apply -f "$DIR/00-namespace.yaml"
kubectl apply -f "$DIR/01-secret.yaml"
kubectl apply -f "$DIR/02-config.yaml"
kubectl apply -f "$DIR/03-deployment.yaml"
kubectl apply -f "$DIR/04-traefik-service.yaml"

# ConfigMap changes do not restart pods by themselves
kubectl -n cloudflared rollout restart deployment/cloudflared
