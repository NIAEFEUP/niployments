# Excaliself

Excaliself is exposed at `https://draw.nifeup.com`. Before applying these
manifests, replace the `<FILL-IN>` values in `01-secrets.yaml` with the full
CloudNativePG database fields, Google OAuth client ID and secret, and a
generated `BETTER_AUTH_SECRET`. Do not commit real credentials. The database,
role, and credentials must already exist in CloudNativePG. `DATABASE_URL` in
the Secret is the CNPG hostname; the Deployment combines it with the other
`DATABASE_*` values to build the full URI. Use a URL-safe password (for
example, `openssl rand -hex 24`) for the database role and
`DATABASE_PASSWORD`.

The Google Cloud project `nifeup-excaliself` has been created under the
NIFEUP Workspace organization. In Google Auth Platform, set its audience to
**Internal**, then create an OAuth client of type **Web application** with this
authorized redirect URI:

```text
https://draw.nifeup.com/api/auth/callback/google
```

Put the client's ID and secret in `01-secrets.yaml`. If Google Auth Platform
asks for a website link, use `https://nifeup.com`. Google does not enforce the
test-user list for apps that request only the basic `openid`, `email`, and
`profile` scopes.

With `SSO_ONLY=true`, the first person to sign in becomes the admin even if
their email domain is not in `SSO_ALLOWED_DOMAINS`. Sign in first with the
intended `nifeup.com` admin account after deployment.

The current ExternalDNS configuration only manages `niaefeup.pt`, so it will
not create `draw.nifeup.com`. Create or arrange the DNS record in the `nifeup.com`
zone so it points to Traefik. The `letsencrypt-production` issuer uses a
Cloudflare DNS-01 solver; its API token must be able to update that zone.

The app runs its database migrations on startup using `DATABASE_URL`.
