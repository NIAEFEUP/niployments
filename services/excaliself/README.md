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

Create a Google OAuth client of type **Web application** and register this
authorized redirect URI:

```text
https://draw.nifeup.com/api/auth/callback/google
```

Set its client ID and secret in `01-secrets.yaml`. Configure the Google OAuth
audience as **Internal** so only members of the Google Workspace organization
can authorize the app. Google does not enforce the test-user list for apps that
request only the basic `openid`, `email`, and `profile` scopes. The Google
Cloud project must belong to the Workspace organization for the Internal
audience option to be available.

With `SSO_ONLY=true`, the first person to sign in becomes the admin even if
their email domain is not in `SSO_ALLOWED_DOMAINS`. Before applying these
manifests, replace the `127.0.0.1/32` placeholder in
`04-bootstrap-access.yaml` with the intended admin's public egress IP or CIDR.
The IngressRoute uses that middleware during bootstrap. Have the intended
admin complete the first sign-in, then remove the middleware reference from
`05-ingress-route.yaml` and re-apply it to allow public access.

The current ExternalDNS configuration only manages `niaefeup.pt`, so it will
not create `draw.nifeup.com`. Create or arrange the DNS record in the `nifeup.com`
zone so it points to Traefik. The `letsencrypt-production` issuer uses a
Cloudflare DNS-01 solver; its API token must be able to update that zone.

The app runs its database migrations on startup using `DATABASE_URL`.
