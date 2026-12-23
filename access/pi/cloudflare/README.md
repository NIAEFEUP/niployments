# Cloudflare configuration checklist (Tunnel + Access)

Use this with **[../DEPLOYMENT.md](../DEPLOYMENT.md)**. No Cloudflare API token, Global API Key, or Origin CA certificate is required for the dashboard-managed Tunnel; the only Cloudflare credential stored by the stack is the **Tunnel token** (`CLOUDFLARE_TUNNEL_TOKEN`).

## Public hostnames (Cloudflare Tunnel `niploy-pi`)

| Public hostname | Service (origin) | Origin settings | Cloudflare Access app |
|---|---|---|---|
| `warpgate.nifeup.com` | `https://localhost:8888` | No TLS Verify **on**; preserve Host; HTTP2/WebSocket | `Warpgate web` (Allow Google Workspace `@nifeup.com` or SAML-group policy) |
| `headlamp.nifeup.com` | `http://localhost:4466` | Plain HTTP; Headlamp on the Pi (not Warpgate) | `Headlamp` (custom policy `niploy-headlamp-users`: Google Workspace SAML Groups `niployments-acesso@nifeup.com` + `niployments-admins@nifeup.com`, or explicit email allowlist) |
| `ssh.nifeup.com` | `ssh://localhost:2222` (`SSH` service type) | Terminal/browser-rendered SSH **off** for standard flow | `Warpgate SSH` (Allow Google Workspace `@nifeup.com` or access/admin groups if available) |
| `kube.nifeup.com` | `https://localhost:8443` | No TLS Verify **on**; HTTP2/WebSocket | **No Access app initially** (authenticated by Warpgate API token at origin). Optional hardening later: Cloudflare Access service token headers. |

- `warpgate.nifeup.com` routes to Warpgate's HTTP listener (port 8888); `headlamp.nifeup.com` routes directly to the Headlamp container on the Pi (`http://localhost:4466`) and is protected only by Cloudflare Access. Warpgate is not in the Headlamp path, so there is no Headlamp HTTP target in Warpgate. Keep the policy for `headlamp.nifeup.com` restricted to `niploy-headlamp-users` (both groups or explicit email list), because Headlamp has no login of its own and all allowed users share the write-capable `headlamp-writer` ServiceAccount.
- Cloudflare DNS records are created automatically when adding each Public Hostname to the tunnel (CNAME to `<tunnel-id>.cfargotunnel.com`, proxied). Keep existing `*.nifeup.com`/Traefik records untouched.
- `kube.nifeup.com` deliberately has **no** Cloudflare Access browser flow because `kubectl`/`k9s` cannot complete one directly; Warpgate validates the bearer token. Add an Access service token only if you also add the service-token headers to the kubeconfig.
- Cloudflare Access protects Headlamp directly with the SAML-group policy `niploy-headlamp-users`; Warpgate enforces group-based roles for its own targets (`niployments-acesso@nifeup.com` -> `ops`; `niployments-admins@nifeup.com` -> `ops`, `admins`, `warpgate:admin`) using Directory API group lookup. Warpgate Admin UI is available only to `warpgate:admin` (admins group).
- **Double login:** Access and Warpgate both show a Google prompt during first login for `warpgate`/`ssh`; Headlamp only shows the Cloudflare Access Google prompt (no Warpgate in its path). Sessions cache. If unwanted after the pilot, remove/bypass the Access app for `warpgate.nifeup.com` while keeping Warpgate SSO; keep Access on `headlamp.nifeup.com` and never bypass `ssh.nifeup.com` or `kube.nifeup.com` without equivalent protection.

## Credentials needed in Cloudflare / Google / Kubernetes

| What | Where it goes | Notes |
|---|---|---|
| Cloudflare account with Zero Trust org + DNS access for `nifeup.com` | Cloudflare dashboard (browser) | Needed to create Tunnel, DNS records, Access apps; use MFA. |
| Google Workspace IdP setup in Cloudflare Zero Trust | Zero Trust -> Settings -> Authentication -> Login methods | Cloudflare will guide the Google OAuth/Google Workspace IdP setup; requires Google Workspace admin access. |
| Cloudflare Tunnel token | `.env` -> `CLOUDFLARE_TUNNEL_TOKEN` (`<<FILL-IN:CLOUDFLARE_TUNNEL_TOKEN>>`) | Copy from Zero Trust -> Networks -> Tunnels -> `niploy-pi` -> connector token. Secret; chmod 600; never commit. |
| Google OAuth Client ID / secret | `warpgate/warpgate.yaml` | Authorized redirect URI `https://warpgate.nifeup.com/@warpgate/api/sso/return`. |
| Google admin impersonation email + service account email + PEM private key | `warpgate/warpgate.yaml` | Service account has domain-wide delegation for `https://www.googleapis.com/auth/admin.directory.group.readonly`; Admin SDK API enabled. (If service accounts are blocked, use OAuth-only manual roles or the Dex SAML bridge alternative.) |
| Cloudflare API token (optional) | Only if automating Cloudflare via API | Not needed for manual dashboard setup; if used, least-privilege account token for Tunnel/Access/DNS management. Never put it in this repo/SD template. |
| Kubernetes cluster admin kubeconfig | Admin workstation only (not in repo) | Apply `k8s/access-system.yaml`, create tokens, fill `headlamp/kubeconfig`; Warpgate target token `warpgate-admin-token` is entered in Warpgate Admin UI. |

See `../DEPLOYMENT.md` for the full step-by-step sequence.
