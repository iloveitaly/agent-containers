# Agent notes

## Cloud environment architecture

- Unified scripts live at repo root: [`install.sh`](install.sh), [`start.sh`](start.sh), and [`Dockerfile`](Dockerfile).
- Keep [`.cursor/environment.json`](.cursor/environment.json) as `install` + `start` only (no `build.dockerfile`), using `curl -fsSL https://raw.githubusercontent.com/iloveitaly/agent-containers/master/{install,start}.sh | bash`.
- [`cursor/install.sh`](cursor/install.sh) and [`cursor/start.sh`](cursor/start.sh) are real bash shims (not Git symlinks, because `raw.githubusercontent.com` serves symlinks as literal path strings) kept for downstream repos referencing `cursor/{install,start}.sh`.
- [`install.sh`](install.sh) separates `setup_system()` (runs as `root`, never mutates `$HOME`) and `setup_user()` (runs as `AGENT_USER` with `sudo -E` preserving secrets and proxy env vars). No `pypi:lineinfile` or global `python` is used; `/etc/zsh/agent-containers.zshenv`, `/etc/zsh/zshenv`, `/etc/profile.d/agent-containers.sh`, and `/etc/environment` are `root:root 0644`.
- `AGENT_USER` auto-detects: explicit `AGENT_USER`, non-root caller / `SUDO_USER`, `root` when Codex Cloud (`/opt/codex`, `CODEX_CI`, or `CODEX_ENV_PYTHON_VERSION`) is detected, or `ubuntu` otherwise.
- [`Dockerfile`](Dockerfile) installs base CLIs (`ca-certificates`, `curl`, `git`, `jq`, `locales`, `python3`, `ripgrep`, `sudo`, `tmux`, `unzip`, `xz-utils`) and runs `AGENT_USER=ubuntu bash /tmp/install.sh`.
- [`install.sh`](install.sh) installs Docker (`5:28.5.2` with `fuse-overlayfs` + `iptables-legacy` when `INSTALL_DOCKER=1` and missing), `zsh`, `direnv`, `libnss3-tools` (`certutil` + empty `~/.pki/nssdb`), `mise` (`>= 2026.11.14`, with `/etc/mise/config.toml` `uv` + `gh` if missing, `/etc/mise/miserc.toml` `MISE_ENV=dev,extras`), `iloveitaly/gh-ai-pr`, trusts `.envrc` and project mise configs, locks global tools for the host platform, and runs `just setup --skip-services` when `just` is installed via mise and `--skip-services` is advertised (with `OP_INTEGRATION_DISABLED=1` scoped to the install process only).
- [`start.sh`](start.sh) starts `dockerd` and opens `/var/run/docker.sock` (`REQUIRE_DOCKER=1` by default on Cursor; `REQUIRE_DOCKER=0` default when `/opt/codex` or `CODEX_CI` is detected, falling back to `just setup --skip-services` if `dockerd` cannot start), then runs `just setup` as `AGENT_USER` via `mise exec -- direnv exec .` while preserving runtime secrets.

## mise documentation

Markdown source for mise docs: https://github.com/jdx/mise/tree/main/docs
