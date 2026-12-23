# Pi access stack — Cloudflare Tunnel + Warpgate + Headlamp

Management/access plane that runs on the Raspberry Pi **outside** the Kubernetes cluster.
It replaces Tailscale SSH as the normal access path and gives Google Workspace users:

- **Warpgate** SSO/identity/RBAC, browser admin UI, native/browser SSH, Kubernetes proxy for `k9s`/`kubectl`, and session audit.
- **Headlamp** (standalone on the Pi) as the graphical Kubernetes UI, using a single shared write-capable ServiceAccount.
- **cloudflared** outbound-only tunnel to Cloudflare (no inbound ports on the Pi).
- **No per-user Linux accounts:** Google group membership drives Warpgate roles; only a shared `wg-ops` OS account exists for Warpgate to reach Pi/nodes.

> Full deployment guide and Cloudflare credentials checklist: **[DEPLOYMENT.md](DEPLOYMENT.md)**.
> Wiki documentation: `Access-Management` in `niployments.wiki`.

## Hostnames (`nifeup.com`)

| Hostname | Purpose |
|---|---|
| `warpgate.nifeup.com` | Warpgate web UI, SSO login, Admin UI, connection instructions |
| `headlamp.nifeup.com` | Headlamp direct on the Pi via Cloudflare Tunnel + Cloudflare Access (`niploy-headlamp-users` policy; shared write-capable `headlamp-writer`; no Warpgate in the path) |
| `ssh.nifeup.com` | Cloudflare SSH endpoint -> Warpgate SSH listener (`cloudflared access ssh`) |
| `kube.nifeup.com` | Warpgate Kubernetes listener for `kubectl`/`k9s` (Warpgate bearer token) |

## Access model (Google Workspace groups)

| Google group | Warpgate roles | Capabilities |
|---|---|---|
| `niployments-acesso@nifeup.com` | `ops` | Everyone with server access: Warpgate Kubernetes `niploy-admin` target and SSH targets `pi`/control-plane/workers; can open Headlamp via Cloudflare Access (shared write). |
| `niployments-admins@nifeup.com` | `ops`, `admins`, `warpgate:admin` | Coordinators/admins: same Warpgate targets plus Warpgate Admin UI (users/roles/targets/recordings); also allowed to open Headlamp via Cloudflare Access. |

- **There is no viewer role** and no read-only Kubernetes target.
- A Google user in neither group gets a Warpgate account auto-created on first login but **no roles/targets**.
- Headlamp is a single instance with a shared write-capable `headlamp-writer` ServiceAccount; everyone allowed through the `niploy-headlamp-users` Cloudflare Access policy has the same write permissions. Warpgate is not in the Headlamp path.
- Warpgate Admin UI access is separate from Headlamp: only `niployments-admins@nifeup.com` maps to `warpgate:admin`; `niployments-acesso@nifeup.com` gets `ops` only (no Warpgate Admin UI).

## Folder layout

```text
access/pi/
├── README.md
├── DEPLOYMENT.md                 # step-by-step deployment + Cloudflare credentials guide
├── .env                          # actual env file with <<FILL-IN:...>> placeholders (edit in prod)
├── .gitignore
├── warpgate/
│   ├── deployment.yaml           # Docker Compose file for Warpgate only
│   └── warpgate.yaml             # actual Warpgate config with placeholders (edit in prod)
├── headlamp/
│   ├── deployment.yaml           # Docker Compose file for Headlamp only
│   └── kubeconfig                # actual kubeconfig with placeholders (edit in prod)
├── cloudflared/
│   └── deployment.yaml           # Docker Compose file for cloudflared tunnel only
├── k8s/
│   └── access-system.yaml        # Namespace, SAs, RBAC and token Secrets
├── cloudflare/
│   └── README.md                 # Cloudflare tunnel routes / Access apps checklist
└── scripts/
    ├── stack.sh                  # per-feature wrapper (--env-file + -f <feature>/deployment.yaml)
    ├── bootstrap.sh              # validate placeholders, permissions, start core stacks in order
    ├── verify.sh                 # local smoke checks, loopback-only listener checks
    └── make-user-kubeconfig.sh   # build a laptop kubeconfig for k9s/kubectl
```

- The per-feature files are named **`deployment.yaml`** (not `compose.yaml`) and still use standard Docker Compose syntax.
- There are **no `.template` files and no render step**: replace `<<FILL-IN:...>>` placeholders directly in `.env`, `warpgate/warpgate.yaml`, and `headlamp/kubeconfig` in production.
- The same tree is copied to **`/opt/niploy-access/`** on the Pi/SD card.

## Quick commands (on the Pi, in `/opt/niploy-access`)

```bash
# After replacing all <<FILL-IN:...>> placeholders in .env, warpgate/warpgate.yaml and headlamp/kubeconfig:
sudo ./scripts/bootstrap.sh
./scripts/verify.sh

# Per-feature operations (changing Headlamp does not touch Warpgate or cloudflared):
sudo ./scripts/stack.sh warpgate up -d
sudo ./scripts/stack.sh headlamp up -d
sudo ./scripts/stack.sh cloudflared up -d
sudo ./scripts/stack.sh ps
sudo ./scripts/stack.sh logs cloudflared --tail=100
```

## Placeholders in this folder

| Placeholder | Where it is used |
|---|---|
| `<<FILL-IN:CLOUDFLARE_TUNNEL_TOKEN>>` | `.env` (cloudflared) |
| `<<FILL-IN:GOOGLE_OAUTH_CLIENT_ID>>` | `.env`, `warpgate/warpgate.yaml` |
| `<<FILL-IN:GOOGLE_OAUTH_CLIENT_SECRET>>` | `.env`, `warpgate/warpgate.yaml` |
| `<<FILL-IN:GOOGLE_ADMIN_EMAIL>>` | `.env`, `warpgate/warpgate.yaml` |
| `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_EMAIL>>` | `.env`, `warpgate/warpgate.yaml` |
| `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_JSON>>` | `.env`, `warpgate/warpgate.yaml` |
| `<<FILL-IN:KUBERNETES_CA_DATA>>` | `headlamp/kubeconfig` |
| `<<FILL-IN:HEADLAMP_WRITER_TOKEN>>` | `headlamp/kubeconfig` |

Never commit real values. The repository/SD copy contains only placeholders; edit the deployed files directly on the Pi in production.

## Notes

- `kubectl apply` for application services runs **on the developer laptop** (with the Warpgate kubeconfig) through `kube.nifeup.com`; Warpgate only proxies the request. The Pi is not the deployment runner unless you SSH into it and run `kubectl` there deliberately.
- Traefik in the cluster does **not** front this Pi management plane; Traefik remains for normal in-cluster public apps.
- Headlamp can scale Deployments, delete pods, and edit workloads, but cannot manage namespaces/RBAC/nodes/CRDs unless `headlamp-writer` is intentionally rebound to `cluster-admin`.
- When the Kubernetes API is down, Headlamp can only show a connection error; use Warpgate SSH targets to nodes for diagnosis.
- Keep Tailscale SSH / local console as break-glass during rollout.
