# Excaliself

Excaliself is exposed at `https://draw.nifeup.com`. Before applying these
manifests, replace the `<FILL-IN>` values in `01-secrets.yaml` and
`../databases/postgresql/cnpg-secrets.yaml` with locally generated credentials.
Use the same database password in both files. Do not commit real credentials.

Create a Google OAuth client of type **Web application** and register this
authorized redirect URI:

```text
https://draw.nifeup.com/api/auth/callback/google
```

Set its client ID and secret in `01-secrets.yaml`. Publish the Google OAuth app
for users across the Workspace domain; while it is in Testing, only configured
test users can sign in. The app uses Google's basic `openid`, `email`, and
`profile` scopes.

With `SSO_ONLY=true`, the first person to sign in becomes the admin even if
their email domain is not in `SSO_ALLOWED_DOMAINS`. Have the intended
`nifeup.com` admin complete the first sign-in after deployment.

The CNPG role is provisioned from `services/databases/postgresql/cnpg-cluster.yaml`.
The database Job creates the `excaliself` database as that role before the app
starts. The deployment waits for the database to be ready.
