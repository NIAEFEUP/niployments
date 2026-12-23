# Deploying the Pi access stack (Cloudflare Tunnel + Warpgate + Headlamp)

This is the step-by-step deployment guide for `access/pi/` (copied to `/opt/niploy-access/` on the Raspberry Pi). It includes the Cloudflare configuration and the exact credentials/secrets you need.

> **Scope:** Pi management plane outside the Kubernetes cluster. It provides:
> - `warpgate.nifeup.com` — Warpgate SSO/Admin UI/connection instructions (Google Workspace)
> - `headlamp.nifeup.com` — Headlamp GUI on the Pi (write-capable shared `headlamp-writer` ServiceAccount)
> - `ssh.nifeup.com` — native SSH via `cloudflared` + Warpgate SSH broker
> - `kube.nifeup.com` — `kubectl`/`k9s` via Warpgate Kubernetes target
>
> Traefik is **not** in front of the Pi and remains the ingress for normal in-cluster apps only. There is **no viewer role**: `niployments-acesso@nifeup.com` members get write access (`ops`); `niployments-admins@nifeup.com` coordinators get `ops` + `admins` + `warpgate:admin`.

---

## 1. Architecture and access model

```text
Laptop k9s/kubectl ──HTTPS──▶ kube.nifeup.com ─┐
Browser (Warpgate/Headlamp) ─▶ *.nifeup.com ──┼─▶ Cloudflare edge (Tunnel + Access)
SSH client + cloudflared ────▶ ssh.nifeup.com ─┘            │ outbound-only tunnel
                                                            ▼
                                              Pi: cloudflared -> Warpgate / Headlamp
                                                            │
                                                            └─▶ https://10.11.11.1:6443
```

| Component | Where | Purpose |
|---|---|---|
| `cloudflared` | Pi (`cloudflared/deployment.yaml`) | Outbound-only Tunnel connector; no inbound ports on the Pi |
| Warpgate v0.32.x | Pi (`warpgate/deployment.yaml`) | Google SSO, user auto-creation, role sync, Admin UI, Kubernetes/SSH targets, audit/recordings |
| Headlamp v0.46.x (standalone) | Pi (`headlamp/deployment.yaml`) | Graphical Kubernetes UI outside the cluster; shared write-capable kubeconfig |
| Cluster RBAC/SA tokens | K8s (`k8s/access-system.yaml`) | `headlamp-writer` (`edit`), `warpgate-admin` (`cluster-admin`) |

### Google Groups and Warpgate roles

| Google group | Warpgate role(s) | Access |
|---|---|---|
| `niployments-acesso@nifeup.com` | `ops` | Everyone with server access: Warpgate `niploy-admin` Kubernetes target, SSH targets `pi`/control-plane/workers; can open Headlamp via Cloudflare Access (shared write) |
| `niployments-admins@nifeup.com` | `ops`, `admins`, `warpgate:admin` | Same access as above + Warpgate Admin UI (users/roles/targets/recordings); also allowed to open Headlamp via Cloudflare Access |

- Users are auto-created in Warpgate on first Google login (`auto_create_users: true`); no per-user Linux accounts are created.
- Roles sync from Google groups via the Directory API on each login. A Google user in neither group has no roles/targets.
- Only one shared OS account (`wg-ops`) is created on the Pi/nodes for Warpgate to authenticate to targets; Warpgate records the real SSO user in its sessions.

---

## 2. Prerequisites

- [ ] Pi reachable/admin access (SSH break-glass + local console). Plan assumes Pi IP `10.10.0.4`.
- [ ] Pi OS 64-bit with Docker Engine + Docker Compose plugin: `docker --version`, `docker compose version`.
- [ ] Pi can reach Kubernetes API: `curl -sk https://10.11.11.1:6443/readyz` responds; SSH to node IPs works.
- [ ] Cloudflare account with **Zero Trust** organization and DNS control for **`nifeup.com`**.
- [ ] Google Workspace **super-admin** (or admin with rights to create OAuth clients/service accounts and domain-wide delegation) and Google Workspace groups `niployments-acesso@nifeup.com` / `niployments-admins@nifeup.com`.
- [ ] Kubernetes cluster-admin kubeconfig on an admin workstation (to apply `k8s/access-system.yaml` and read ServiceAccount tokens).
- [ ] Password manager for the Warpgate local admin password, Google secrets, Cloudflare tunnel token, and Kubernetes tokens.
- [ ] Keep existing Tailscale SSH/local console as break-glass during rollout.

---

## 3. Credentials and things you need in Cloudflare

### 3.1 Cloudflare account + DNS

1. Cloudflare account with MFA, access to the **`nifeup.com`** zone.
2. Confirm DNS for `nifeup.com` is managed in Cloudflare (nameservers point to Cloudflare). Do **not** change existing records for other hostnames/Traefik.
3. Add these explicit hostnames (Cloudflare Tunnel will create proxied CNAME records automatically when you add Public Hostnames; if creating manually use CNAME to `<tunnel-id>.cfargotunnel.com`, Proxied):
   - `warpgate.nifeup.com`
   - `headlamp.nifeup.com`
   - `ssh.nifeup.com`
   - `kube.nifeup.com`

### 3.2 Cloudflare Zero Trust identity provider (Google Workspace)

1. Zero Trust dashboard -> **Settings -> Authentication -> Login methods** (labels may vary slightly by dashboard version).
2. Add **Google Workspace** as a login method. Cloudflare guides the Google OAuth/Google Workspace IdP setup. You need Google Workspace admin access for this.
3. Set allowed domain to `nifeup.com` (or restrict via groups if your Cloudflare plan/IdP setup supports group rules).

### 3.3 Cloudflare Tunnel and token (the only Cloudflare secret stored on the Pi)

1. Zero Trust dashboard -> **Networks -> Tunnels -> Create a tunnel**.
2. Choose **Cloudflared**, name it **`niploy-pi`**.
3. When Cloudflare shows the connector install command, **copy the tunnel token** from the command:
   ```text
   --token eyJhIjoi...
   ```
   This is the value for `CLOUDFLARE_TUNNEL_TOKEN` in `/opt/niploy-access/.env`.
4. Do **not** run Cloudflare's generic install command on the Pi; this repo runs `cloudflared` as a container using `cloudflared/deployment.yaml` and the token in `.env`.
5. Keep the token secret: `.env` mode `600`, never commit it.

> **Cloudflare credentials you do NOT need:** Global API Key, Cloudflare account email API key, Origin CA certificate, or Cloudflare API token are **not** required for the dashboard-managed tunnel. If you later automate Cloudflare via API, create a scoped API token (Tunnel/Access/DNS edit for this account/zone) and keep it outside the repo; it is not used by the stack config files.

### 3.4 Cloudflare Tunnel Public Hostnames (routes)

In Zero Trust -> **Networks -> Tunnels -> `niploy-pi` -> Public Hostname -> Add a public hostname**:

| Public hostname | Service | Origin settings |
|---|---|---|
| `warpgate.nifeup.com` | `https://localhost:8888` | **No TLS Verify: on** (Warpgate self-signed cert on localhost); preserve Host header; HTTP2/WebSocket enabled |
| `headlamp.nifeup.com` | `http://localhost:4466` | Plain HTTP origin; served directly by the Headlamp container on the Pi (not through Warpgate) |
| `ssh.nifeup.com` | `ssh://localhost:2222` (Service type **SSH**) | Standard SSH route; do not enable browser rendering for the normal Warpgate flow |
| `kube.nifeup.com` | `https://localhost:8443` | **No TLS Verify: on**; HTTP2/WebSocket enabled; **no Access app initially** |

Notes:
- `warpgate.nifeup.com` points to Warpgate's port `8888`; `headlamp.nifeup.com` points directly to Headlamp on `http://localhost:4466` and is protected by Cloudflare Access (Warpgate is not in the Headlamp path, so no Warpgate HTTP target is needed).
- `kube.nifeup.com` is the HTTPS endpoint for `kubectl`/`k9s`; authentication is Warpgate API token at origin (bearer token in kubeconfig). Cloudflare Access browser login would break k9s, so leave Access off initially.
- `ssh.nifeup.com` is used by **client-side `cloudflared access ssh`**; users still authenticate to Warpgate after the Cloudflare Access login.

### 3.5 Cloudflare Access applications and policies

Zero Trust -> **Access -> Applications -> Add an application -> Self-hosted** (or use the SSH/infrastructure app flow for SSH as offered by the dashboard):

| Application name | Hostname | Policy action / include | Notes |
|---|---|---|---|
| `Warpgate web` | `warpgate.nifeup.com` | **Allow**: Google Workspace IdP, emails ending in `@nifeup.com` (or groups if configured) | Edge gate before Warpgate's own Google SSO. First login shows two Google prompts; sessions cache. Optional later: remove/bypass Access here since Warpgate enforces SSO. |
| `Headlamp` | `headlamp.nifeup.com` | **Allow** via custom policy `niploy-headlamp-users`: Google Workspace SAML Groups `niployments-acesso@nifeup.com` and `niployments-admins@nifeup.com` (or explicit email list if SAML groups are unavailable) | Direct edge gate; Headlamp has no login of its own and Warpgate is **not** in this path. Restrict tightly because everyone who can open Headlamp gets `edit`-level write via the shared `headlamp-writer` SA. |
| `Warpgate SSH` | `ssh.nifeup.com` | **Allow**: Google Workspace IdP, `@nifeup.com` (or `niployments-acesso`/`niployments-admins` groups if group rules available) | Keep browser-rendered SSH **off** for the standard flow; native client uses `cloudflared access ssh`. Warpgate enforces actual group roles. |

- `kube.nifeup.com`: **no Access app** initially. Optional hardening later: create a Cloudflare Access **service token** and add its `CF-Access-Client-Id`/`CF-Access-Client-Secret` headers to each user's kubeconfig (the secret becomes another credential to manage).
- Warpgate enforces actual group membership (`niployments-acesso`/`niployments-admins`) for its own targets; a company user outside both groups gets no Warpgate roles/targets. Headlamp is gated directly by Cloudflare Access with the SAML-group policy `niploy-headlamp-users` (restrict it to the two groups or an explicit email list; do not use a broad `@nifeup.com` policy unless every company user should have Headlamp write access).
- If Cloudflare Access and Warpgate double login is annoying for Warpgate itself after testing, you can remove Access from `warpgate.nifeup.com`; keep Access on `headlamp.nifeup.com` (it is the only login gate for Headlamp), keep the `ssh.nifeup.com` Access gate for the native cloudflared flow, and never leave `kube.nifeup.com` unprotected without equivalent token auth.

---

## 4. Google Cloud / Google Workspace credentials

Create in Google Cloud project (e.g. `niploy-access`):

1. Enable **Admin SDK API** (`admin.googleapis.com`).
2. Create a Google OAuth **Web application** client:
   - Authorized redirect URI: **`https://warpgate.nifeup.com/@warpgate/api/sso/return`**
   - Save **Client ID** and **Client secret**.
3. Create a service account (e.g. `warpgate-directory@<project>.iam.gserviceaccount.com`):
   - Create a JSON key and note its **private_key** PEM (copy the key content; for `warpgate.yaml` paste it as a block scalar: `-----BEGIN PRIVATE KEY-----` ... `-----END PRIVATE KEY-----`).
   - Note the service account **email** and **Client ID**.
   - Google Admin Console -> Security -> API controls -> Domain-wide delegation: add the service account Client ID with scope:
     ```
     https://www.googleapis.com/auth/admin.directory.group.readonly
     ```
   - Pick an admin impersonation account (`admin_email`) with rights to read groups.
4. Confirm the two Google groups exist:
   - `niployments-acesso@nifeup.com`
   - `niployments-admins@nifeup.com`

---

## 5. Kubernetes RBAC and ServiceAccount tokens

Run on an **admin workstation** with cluster-admin kubeconfig:

```bash
kubectl apply -f access/pi/k8s/access-system.yaml
kubectl wait -n access-system --for=jsonpath='{.data.token}' secret/headlamp-writer-token --timeout=60s
kubectl wait -n access-system --for=jsonpath='{.data.token}' secret/warpgate-admin-token --timeout=60s
```

What this creates:
- `headlamp-writer` ServiceAccount + ClusterRoleBinding to built-in **`edit`** + token Secret `headlamp-writer-token`. Shared by the single Headlamp instance; can manage workloads across namespaces (scale Deployments/StatefulSets, delete pods, edit YAML) but not namespaces/RBAC/nodes/CRDs. Change roleRef to `cluster-admin` only if explicitly approved.
- `warpgate-admin` ServiceAccount + ClusterRoleBinding to **`cluster-admin`** + token Secret `warpgate-admin-token`. Used by the Warpgate `niploy-admin` Kubernetes target for all users with server access (`ops`/`admins`); there is no read-only target.

Read values for the next steps (keep them secret):

```bash
# For headlamp/kubeconfig on the Pi
kubectl -n access-system get secret headlamp-writer-token -o jsonpath='{.data.token}' | base64 -d
kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}'
# For Warpgate target configuration (enter via Admin UI, do not commit)
kubectl -n access-system get secret warpgate-admin-token -o jsonpath='{.data.token}' | base64 -d
```

---

## 6. Prepare the files on the Pi

Copy the repo folder `access/pi/` (or the SD-card copy) to **`/opt/niploy-access/`** on the Pi:

```bash
sudo mkdir -p /opt/niploy-access
sudo cp -a access/pi/. /opt/niploy-access/
cd /opt/niploy-access
chmod +x scripts/*.sh
```

Edit these three files **directly in production** and replace every `<<FILL-IN:...>>` placeholder (there is no `.template`/render step):

| File | Placeholders / values to replace |
|---|---|
| `/opt/niploy-access/.env` | `<<FILL-IN:CLOUDFLARE_TUNNEL_TOKEN>>`, `<<FILL-IN:GOOGLE_OAUTH_CLIENT_ID>>`, `<<FILL-IN:GOOGLE_OAUTH_CLIENT_SECRET>>`, `<<FILL-IN:GOOGLE_ADMIN_EMAIL>>`, `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_EMAIL>>`, `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_JSON>>` |
| `/opt/niploy-access/warpgate/warpgate.yaml` | Same Google values; replace `service_account_key` with the PEM key block scalar (see comments in file); keep `external_host: warpgate.nifeup.com` and role mappings for the two groups |
| `/opt/niploy-access/headlamp/kubeconfig` | `<<FILL-IN:KUBERNETES_CA_DATA>>` (cluster CA base64) and `<<FILL-IN:HEADLAMP_WRITER_TOKEN>>` (decoded `headlamp-writer-token`) |

Then restrict permissions:

```bash
chmod 600 /opt/niploy-access/.env
chmod 600 /opt/niploy-access/warpgate/warpgate.yaml
chmod 600 /opt/niploy-access/headlamp/kubeconfig
```

Notes:
- `headlamp/deployment.yaml` runs the Headlamp container as `user: "0:0"` so it can read the root-owned `0600` kubeconfig. If you prefer the image's non-root user, `chown` the kubeconfig to that UID and remove/adjust `user:`.
- `warpgate/warpgate.yaml` points TLS cert/key at `/data/tls.certificate.pem` and `/data/tls.key.pem`; those are generated in step 7.
- Never commit the real values back to git or the repo copy.

### Placeholder reference

| Placeholder | Where to get it |
|---|---|
| `<<FILL-IN:CLOUDFLARE_TUNNEL_TOKEN>>` | Cloudflare Zero Trust -> Networks -> Tunnels -> `niploy-pi` -> connector token |
| `<<FILL-IN:GOOGLE_OAUTH_CLIENT_ID>>` | Google Cloud OAuth Web client |
| `<<FILL-IN:GOOGLE_OAUTH_CLIENT_SECRET>>` | Google Cloud OAuth Web client |
| `<<FILL-IN:GOOGLE_ADMIN_EMAIL>>` | Google Workspace admin account used for Directory API impersonation |
| `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_EMAIL>>` | Google Cloud service account email |
| `<<FILL-IN:GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY_JSON>>` | Service account JSON key `private_key` PEM (paste as block scalar in `warpgate.yaml`) |
| `<<FILL-IN:KUBERNETES_CA_DATA>>` | Cluster CA base64 from kubeconfig (`certificate-authority-data`) |
| `<<FILL-IN:HEADLAMP_WRITER_TOKEN>>` | Decoded `headlamp-writer-token` Secret from `access-system` namespace |

---

## 7. One-time Warpgate setup (TLS certs + local admin)

Warpgate needs TLS certificate/key files in `/opt/niploy-access/warpgate/data/` and a local break-glass admin account. Run the setup container **without** the repo `warpgate.yaml` bind mount so it can generate certs safely:

```bash
sudo mkdir -p /opt/niploy-access/warpgate/data
sudo chmod 700 /opt/niploy-access/warpgate/data
sudo docker run --rm -it \
  -v /opt/niploy-access/warpgate/data:/data \
  ghcr.io/warp-tech/warpgate:v0.32.0 setup
```

In the setup prompts:
- Use external host **`warpgate.nifeup.com`**.
- Enable HTTP (`127.0.0.1:8888`, external port 443), SSH (`127.0.0.1:2222`) and Kubernetes (`127.0.0.1:8443`, reuse HTTP TLS cert/key).
- Set a strong **local admin username/password** and store it in the password manager (break-glass admin; MFA via Admin UI later).

After setup, verify the TLS files exist:

```bash
sudo ls -l /opt/niploy-access/warpgate/data/tls.certificate.pem /opt/niploy-access/warpgate/data/tls.key.pem
```

Do **not** copy the setup-generated `/data/warpgate.yaml` over the tracked `/opt/niploy-access/warpgate/warpgate.yaml`; the stack mounts the tracked `warpgate.yaml` over `/data/warpgate.yaml` at runtime. (You can rename the setup one to `warpgate.yaml.setup.bak` if you like.)

---

## 8. Start the stack and verify

```bash
cd /opt/niploy-access
sudo ./scripts/bootstrap.sh
./scripts/verify.sh
```

`bootstrap.sh` validates that `.env`, `warpgate/warpgate.yaml`, and `headlamp/kubeconfig` contain no `<<FILL-IN:...>>` placeholders, sets permissions, checks the TLS files exist, then starts **warpgate -> headlamp -> cloudflared**.

What runs:
- Warpgate HTTP `127.0.0.1:8888`, SSH `127.0.0.1:2222`, Kubernetes `127.0.0.1:8443` (host network, loopback-bound by config).
- Headlamp `127.0.0.1:4466`.
- cloudflared outbound tunnel with token from `.env`.

Useful first checks:

```bash
sudo ./scripts/stack.sh ps
sudo ./scripts/stack.sh logs warpgate --tail=100
sudo ./scripts/stack.sh logs headlamp --tail=100
sudo ./scripts/stack.sh logs cloudflared --tail=100
curl -sk -o /dev/null -w '%{http_code}\n' https://127.0.0.1:8888
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4466/
```

Then open `https://warpgate.nifeup.com` (Cloudflare Access -> Google, then Warpgate local admin or Google SSO) and verify the Cloudflare tunnel shows healthy.

---

## 9. Configure Warpgate Admin UI: roles, targets, SSH keys

Log in to Warpgate at `https://warpgate.nifeup.com` (or via localhost during initial setup) with the local admin account. Exact menu labels may vary slightly by Warpgate version; use `Manage`/`Access` sections.

### 9.1 Roles

Create two roles (in addition to built-ins):
- **`ops`** — access to Warpgate targets `niploy-admin` and SSH targets `pi`, `node-control`, `node-workers` (or wildcard target access as your Warpgate version supports). This is the role for `niployments-acesso@nifeup.com` (everyone with server access).
- **`admins`** — same Warpgate target access (coordinators). `niployments-admins@nifeup.com` gets `ops`, `admins`, and `warpgate:admin` via config mapping. Headlamp is not a Warpgate target; its access is controlled by Cloudflare Access policy `niploy-headlamp-users` (both groups).

There is **no viewer role**.

### 9.2 Kubernetes target `niploy-admin`

`Manage -> Targets -> Add target` -> type **Kubernetes**:
- Name: `niploy-admin`
- Cluster URL: `https://10.11.11.1:6443`
- TLS: verify with cluster CA (paste cluster CA certificate)
- Authentication: **Bearer token** = decoded `warpgate-admin-token` from `access-system` (step 5)
- Allowed roles: `ops`, `admins` (no read-only target)
- Optional later: enable `impersonation: warpgate_username` and grant the SA `impersonate` rights if you need per-user Kubernetes audit; group-based impersonation is not required for initial rollout.

Users open this target in Warpgate to get the target path prefix for kubeconfig (see section 11).

### 9.3 Headlamp — direct via Cloudflare Access (no Warpgate HTTP target)

Do **not** add a Warpgate HTTP target for Headlamp. Headlamp is published directly through the Cloudflare Tunnel route `headlamp.nifeup.com` -> `http://localhost:4466` and protected by the Cloudflare Access application **`Headlamp`** (policy `niploy-headlamp-users`, SAML Groups `niployments-acesso@nifeup.com` + `niployments-admins@nifeup.com` or explicit email list).

- Headlamp has no own auth in standalone mode; Cloudflare Access is its only user gate. All users who pass that policy get the shared write-capable `headlamp-writer` ServiceAccount (`edit` ClusterRole).
- Cloudflare Access logs identify the Google user; Kubernetes audit shows the shared `headlamp-writer` SA; Warpgate is not in the Headlamp path.

### 9.4 Shared `wg-ops` Linux account + SSH targets

Create `wg-ops` on the Pi and control-plane/worker nodes (one shared account, **not** per user):

```bash
sudo useradd --create-home --shell /bin/bash wg-ops
sudo mkdir -p /home/wg-ops/.ssh
sudo chmod 700 /home/wg-ops/.ssh
```

On the Pi, print Warpgate's SSH client public keys:

```bash
cd /opt/niploy-access
sudo ./scripts/stack.sh warpgate exec warpgate warpgate client-keys
```

Add the Warpgate public key(s) to `/home/wg-ops/.ssh/authorized_keys` on each target (optionally restrict source with `from="<Pi IP>"`). If `wg-ops` needs sudo on Pi/control-plane, add a scoped `/etc/sudoers.d/wg-ops` entry (validate with `visudo -cf`).

Add SSH targets in Warpgate (`Manage -> Targets -> Add target`, type **SSH**, public-key auth):
- `pi` — host `127.0.0.1` port `22` (Warpgate in host network) — username `wg-ops` — allowed roles `ops`, `admins`
- `node-control` — host `<control-plane node IP>` port `22` — username `wg-ops` — roles `ops`, `admins`
- `node-workers` / individual worker targets — `<worker IPs>` port `22` — username `wg-ops` — roles `ops`, `admins`

Confirm target host-key fingerprints on first connection.

### 9.5 SSO/role-mapping checkpoint

- `https://warpgate.nifeup.com` loads through Cloudflare Access (if enabled) and Warpgate.
- A member of `niployments-acesso@nifeup.com` logs in with Google -> Warpgate auto-creates user -> receives `ops`; can use the `niploy-admin` k9s target and SSH targets, and can open Headlamp at `https://headlamp.nifeup.com` through Cloudflare Access (SAML-group policy).
- A member of `niployments-admins@nifeup.com` gets `ops`, `admins`, and `warpgate:admin` (sees Warpgate Admin UI) and is also allowed to open Headlamp via Cloudflare Access.
- A Google user in neither group is auto-created with no roles/targets.
- Removing a user from the Google group removes managed roles on next Warpgate login; terminate active Warpgate sessions if immediate revocation is needed.
- Local admin login still works as break-glass (protect with strong password/MFA; hide password login for non-admin SSO users once SSO is confirmed).

---

## 10. Using the access stack (what developers/admins do)

### 10.1 Browser

- **Warpgate portal/Admin:** `https://warpgate.nifeup.com` (Google SSO; coordinators get Admin UI).
- **Headlamp:** `https://headlamp.nifeup.com` -> Cloudflare Access Google login (policy `niploy-headlamp-users`, restricted to the access + admin groups) -> Headlamp on the Pi (no Warpgate SSO in this path).
  - Scale Deployments/StatefulSets, delete pods, edit YAML, view logs in the browser.
  - Everyone who opens Headlamp has the same `edit`-level write access via `headlamp-writer`; Kubernetes audit shows the shared SA, Cloudflare Access logs identify the Google user. Concurrent edits can conflict; coordinate critical changes.

### 10.2 k9s / kubectl on the developer laptop

`kubectl apply` (and `helm`, `k9s`) run **on the developer laptop**, not on the Pi. The kubeconfig points to `https://kube.nifeup.com`; Warpgate proxies to `10.11.11.1:6443`.

1. Log in to `https://warpgate.nifeup.com` with Google SSO.
2. Open target **`niploy-admin`** and copy the generated Kubernetes connection details / target path prefix from its kubeconfig.
3. Create a Warpgate API token in your profile (or Admin UI) and keep it secret.
4. Build the kubeconfig on your laptop using the helper in this folder (copy `access/pi/scripts/make-user-kubeconfig.sh` to your laptop, or run the equivalent commands):

```bash
bash make-user-kubeconfig.sh \
  --path '<TARGET_PATH_FROM_WARPGATE_KUBECONFIG>' \
  --token "$WARPGATE_API_TOKEN" \
  --output ~/.kube/config
```

Use `--force` only if intentionally replacing an existing kubeconfig. The file is written with `chmod 600`; never commit it.

5. Verify and use:

```bash
kubectl auth whoami
kubectl get nodes
kubectl get pods -A
k9s
```

6. Deploy a service with normal manifests (example from repo root):

```bash
kubectl apply -f services/<team>/<service>/
```

Notes:
- If your generated Warpgate kubeconfig instead includes client-certificate fields, remove them; `kube.nifeup.com` uses your Warpgate API token as Bearer token through Cloudflare Tunnel. Do not use `insecure-skip-tls-verify`.
- Streaming features (`kubectl logs -f`, `exec -it`, `port-forward`) should be tested through Cloudflare Tunnel during rollout. If one fails, keep Tailscale as a temporary k9s path and investigate before cutover.

### 10.3 Native SSH via Cloudflare + Warpgate

Install `cloudflared` on the laptop. Add to `~/.ssh/config` (Windows path may be `C:\Program Files (x86)\cloudflared\cloudflared.exe`):

```sshconfig
Host ssh.nifeup.com
    ProxyCommand cloudflared access ssh --hostname %h
```

Connect using Warpgate username format `<warpgate-username>:<target>`:

```bash
ssh '<warpgate-username>:pi@ssh.nifeup.com'
ssh '<warpgate-username>:node-control@ssh.nifeup.com'
```

Flow: `cloudflared` opens browser for Cloudflare Access -> SSH connects through Tunnel to Warpgate SSH listener -> Warpgate asks for OOB SSO browser approval if no SSH key/credential is linked -> open printed link, approve, press Enter -> confirm host key on first connect. Sessions are visible/recorded in Warpgate Admin UI. Browser terminal alternative: `https://warpgate.nifeup.com` -> target tile.

Optional: add an SSH public key to your Warpgate account profile to reduce repeated OOB prompts; Cloudflare Access login is still the transport gate.

---

## 11. Per-feature operations, updates, backups

- Each feature has its own `deployment.yaml` and container; change one without recreating the others:
  ```bash
  sudo ./scripts/stack.sh headlamp up -d            # recreate only Headlamp
  sudo ./scripts/stack.sh cloudflared up -d --force-recreate  # e.g. after changing token in .env
  sudo ./scripts/stack.sh warpgate up -d
  sudo ./scripts/stack.sh logs <feature> --tail=100
  sudo ./scripts/stack.sh ps
  ```
- **Never** run `docker compose down` from a parent directory; there is no root aggregate file. Use `stack.sh <feature> down` only for that feature.
- Config changes: edit `.env`, `warpgate/warpgate.yaml`, or `headlamp/kubeconfig` directly in production, then recreate only the affected stack. `stack.sh` refuses to start a stack if its file still contains `<<FILL-IN:...>>`.
- Backups (encrypted, off-Pi): `/opt/niploy-access/` files/configs, `warpgate/data/` (DB, certs, recordings); store Google OAuth/client/service-account secrets and Cloudflare Tunnel token in password manager. Test restore.
- Secret rotation: delete/recreate K8s token Secrets then update `headlamp/kubeconfig` / Warpgate target; rotate Google client secret/service-account key in Google Cloud + configs; recreate Cloudflare tunnel token and update `.env` + recreate cloudflared; rotate Warpgate API tokens per user from profile.
- `verify.sh` prints pass/fail for placeholders, running containers, HTTP endpoints, loopback-only listeners, and optional kubectl.

---

## 12. Troubleshooting

| Problem | Check / fix |
|---|---|
| Cloudflare 502/1033 on hostname | `sudo ./scripts/stack.sh logs cloudflared --tail=100`; verify route Service URL/port; for `warpgate`/`headlamp`/`kube` origin HTTPS set **No TLS Verify on**; confirm Warpgate/Headlamp containers running |
| OAuth redirect loop / invalid redirect URI | Google OAuth redirect exactly `https://warpgate.nifeup.com/@warpgate/api/sso/return`; `trust_x_forwarded_headers: true`; Cloudflare passes Host/X-Forwarded-Proto; `external_host` matches `warpgate.nifeup.com` |
| Google group roles not applying | Service account delegation scope `admin.directory.group.readonly`; `admin_email` impersonation; group emails exact (`niployments-acesso@nifeup.com`, `niployments-admins@nifeup.com`); Admin SDK API enabled; log out/in after group change; check Warpgate logs. (If using the OAuth-only fallback without group sync, roles are assigned manually in Warpgate Admin UI.) |
| User auto-creation fails | `auto_create_users: true` under Google provider; email verified; check Warpgate logs |
| Headlamp 403/Unauthorized | `headlamp-writer` SA bound to `edit` (or chosen role); `KUBERNETES_CA_DATA`/`HEADLAMP_WRITER_TOKEN` replaced correctly; kubeconfig server `https://10.11.11.1:6443`; container can read `/kc/config` (it runs as root `0:0` in the provided deployment file) |
| Headlamp page loads but cluster data errors | Expected when API `https://10.11.11.1:6443` unreachable from Pi; check API reachability from the Pi and use Warpgate SSH targets to nodes; Headlamp is not an outage-diagnosis tool |
| `k9s`/kubectl 401 or can't connect | Kubeconfig server must be `https://kube.nifeup.com` with target path prefix; use Warpgate API token as Bearer (not client cert), token valid; target `niploy-admin` allows `ops`/`admins`; check `kube.nifeup.com` Tunnel route |
| `exec`/port-forward hangs through Tunnel | Test `logs -f`, exec, port-forward early; ensure modern kubectl/WebSocket; compare direct/Tailscale path; check cloudflared logs before cutover |
| SSH ProxyCommand fails | `cloudflared` in PATH; host alias `ssh.nifeup.com`; `ProxyCommand cloudflared access ssh --hostname %h`; Access app allows user; Tunnel route `ssh://localhost:2222`; Warpgate SSH listener running |
| SSH target missing / rejects | Use `<warpgate-username>:<target>@ssh.nifeup.com`; target exists and role allowed; complete OOB SSO link; confirm host key; `wg-ops` exists and Warpgate public key is in `/home/wg-ops/.ssh/authorized_keys` on target |
| `bootstrap.sh` says placeholders remain | Replace all `<<FILL-IN:...>>` in `.env`, `warpgate/warpgate.yaml`, `headlamp/kubeconfig` on the Pi (not just repo copy) |
| `bootstrap.sh` says TLS certificate/key missing | Run one-time Warpgate setup (section 7) to generate `/opt/niploy-access/warpgate/data/tls.certificate.pem` and `tls.key.pem` |
| Warpgate UI down while Cloudflare is reachable | Check `stack.sh ps`/logs; use Pi local console or Tailscale SSH break-glass; restart only warpgate stack (`stack.sh warpgate up -d`); don't touch other stacks |

---

## 13. Cutover from Tailscale / break-glass

1. Keep Tailscale SSH and a local admin account on the Pi during the pilot.
2. Validate access group + coordinator SSO, Headlamp writes, k9s (`get`, `logs -f`, `exec`, `port-forward`, apply/delete in scratch namespace), SSH + recordings, and secret backups.
3. Migrate users to Warpgate kubeconfigs (`make-user-kubeconfig.sh`) and cloudflared SSH config; uninstall Tailscale from user laptops.
4. Retain one admin break-glass path (local console/local account or Tailscale on an admin device) in case Cloudflare/Warpgate is unavailable.
5. Test outage diagnosis flow: if the cluster API is down, Headlamp only shows a connection error as expected; use Warpgate SSH targets to control-plane nodes (if reachable) to inspect `systemctl status rke2-server`, `journalctl -u rke2-server -n 200` and node health.

> **SD-card caution:** When preparing/inspecting the SD card from Windows, never click **Format** on the unformatted ext4 partition. Existing boot partition `BOOT_MNJRO` must be untouched.
