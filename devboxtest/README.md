# devboxtest

Example [Devbox](https://www.jetify.com/devbox) configuration for the niployments
dev environment. It mirrors the tools in the repo's `flake.nix` (Docker, kind,
kubectl, Helm, Cilium CLI, k9s) and adds the ones used by the `dev/` scripts
(Ansible, jq, yq).

This folder only exists as a reference — it is not wired into the repo.

## Usage

```sh
cd devboxtest
devbox install        # creates devbox.lock and installs packages
devbox shell          # enter the environment

devbox run cluster:create
devbox run hosts:update
devbox run cluster:status
```

Use `devbox run <script>` (or `devbox shell` + the commands) rather than calling
the scripts outside Devbox, otherwise the packages won't be on `PATH`.

## Note on paths

The scripts assume this `devbox.json` lives in `devboxtest/`, so they do
`cd "$DEVBOX_PROJECT_ROOT/.."` to reach the repository root.

Devbox does not replace Docker itself: the Docker daemon must already be
running (e.g. `systemctl start docker`). This matches the caveat in
`../devbox.md`.
