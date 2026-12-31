# Excaliself

Excaliself is exposed at `https://draw.nifeup.com`. Before applying these
manifests, replace the `<FILL-IN>` values in `01-secrets.yaml` with the full
CloudNativePG `DATABASE_URL`, Google OAuth client ID and secret, and a generated
`BETTER_AUTH_SECRET`. Do not commit real credentials. The database, role, and
credentials must already exist in CloudNativePG.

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

The app runs its database migrations on startup using `DATABASE_URL`.
