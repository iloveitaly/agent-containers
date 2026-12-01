# agent-containers

Unified cloud computer setup for coding agents (**Cursor Cloud** and **OpenAI Codex Cloud**).

## What it configures

- **Docker** — Docker-in-Docker ready (`5:28.5.2` pinned for `fuse-overlayfs` + `iptables-legacy`), started on boot by `start.sh` (with automatic `--skip-services` fallback in unprivileged sandboxes like Codex Cloud)
- **Shell parity (`zsh` + `bash -lc`)** — sets `MISE_ENV=dev,extras`, activates `mise` shims, and runs `direnv export` in `/etc/zsh/agent-containers.zshenv`, `/etc/profile.d/agent-containers.sh`, `/etc/environment`, and BOF of `~/.bashrc` so both Cursor (`zsh`) and Codex (`bash -lc`) sessions get identical tooling and env vars without clobbering by home-directory dotfiles rsync
- **mise** — installs or upgrades `mise` (`>= 2026.11.14`), configures `/etc/mise/config.toml` (`uv`, plus `gh` if missing, and `/workspace` trusted) and `/etc/mise/miserc.toml` (`env = ["dev", "extras"]` for [python-starter-template](https://github.com/iloveitaly/python-starter-template/)), clears `codex-universal` backend restrictions when `/opt/codex` is present, and locks global tools for the host architecture
- **direnv** — whitelists `/workspace` and runs `direnv allow .` when a project `.envrc` exists
- **NSS certs & GitHub CLI** — installs `libnss3-tools` (`certutil`), initializes an empty `~/.pki/nssdb` (`cert9.db`) for `localias`/Chromium, and installs [`iloveitaly/gh-ai-pr`](https://github.com/iloveitaly/gh-ai-pr)
- **Two-phase `just setup`** — if the workspace has a justfile with `setup` and `mise which just` succeeds:
  - `install.sh` sets `OP_INTEGRATION_DISABLED=1` (install-process-only) and runs `just setup --skip-services` (when `--skip-services` is advertised) while building the snapshot
  - `start.sh` starts `dockerd`, leaves `OP_INTEGRATION_DISABLED` unset, preserves runtime secrets via `sudo -E`, and runs `just setup` (or `just setup --skip-services` if `dockerd` is unavailable)

## Layout

```text
install.sh              # Unified OS + user setup overlay (Cursor & Codex)
start.sh                # Boot hook: starts dockerd (when available), runs `just setup`
Dockerfile              # Ubuntu 24.04 base CLIs + RUN install.sh (GHCR / local testing)
.cursor/environment.json
cursor/
  install.sh            # Backwards-compatibility shim -> ../install.sh
  start.sh              # Backwards-compatibility shim -> ../start.sh
tests/test-setup.sh     # End-to-end Docker test suite
Justfile                # Build, lint, and test recipes
```

## Cursor Cloud Agents

Copy [`.cursor/environment.json`](.cursor/environment.json) into your repository (no custom `Dockerfile` needed):

```json
{
  "install": "curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/install.sh | bash",
  "start": "curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/start.sh | bash"
}
```

Existing repositories referencing `cursor/install.sh` and `cursor/start.sh` continue to work through the shims in [`cursor/`](cursor/).

## OpenAI Codex Cloud Agents

### Current Codex Cloud

In **Settings > Codex Cloud > Environments**, configure:

- **Install script:**
  ```bash
  curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/install.sh | bash
  ```
- **Start skill:**
  Run `curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/start.sh | bash` (or `bash start.sh`) at task startup to trust `.envrc` and verify project services.

If public internet access is restricted instead of **Enable all public internet access**, enable the **Package managers** preset and add these **Additional allowed domains**:

- `raw.githubusercontent.com`
- `mise.run`
- `mise.jdx.dev`
- `download.docker.com` (optional; set `INSTALL_DOCKER=0` if skipping Docker install in unprivileged containers)
- `api.github.com`
- `objects.githubusercontent.com`

### Codex Cloud (Legacy / `codex-universal`)

- **Setup script:** `curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/install.sh | bash`
- **Maintenance script:** `curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/start.sh | bash`

`install.sh` automatically targets `root` when `/opt/codex`, `CODEX_CI`, or `CODEX_ENV_PYTHON_VERSION` is present, and `start.sh` automatically sets `REQUIRE_DOCKER=0` in Codex sandboxes so `just setup --skip-services` succeeds without a privileged Docker daemon.

## Docker & Local Testing

Prebuilt multi-arch image (`linux/amd64`, `linux/arm64`) on GHCR:

```bash
docker pull ghcr.io/iloveitaly/ubuntu-docker-mise-direnv:latest
docker run --rm -it ghcr.io/iloveitaly/ubuntu-docker-mise-direnv:latest zsh -l
```

Build and run the full test suite locally:

```bash
just check       # syntax-check all shell scripts
just build       # build ubuntu-docker-mise-direnv:local
just test-setup  # run Cursor, shell parity, DinD, and Codex simulation tests
just test        # run test-setup + clone & build iloveitaly/railpack
```
