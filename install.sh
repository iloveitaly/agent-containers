#!/usr/bin/env bash
set -euo pipefail

# Self-contained helpers so `declare -f` can pass them into sudo subshells.
ensure_line() {
  local line="$1" file="$2"
  touch "$file"
  grep -qxF "$line" "$file" || printf '%s\n' "$line" >> "$file"
}

prepend_line() {
  local line="$1" file="$2" tmp
  touch "$file"
  if grep -qxF "$line" "$file"; then
    return 0
  fi
  tmp="$(mktemp "${file}.XXXXXX")"
  {
    printf '%s\n' "$line"
    cat "$file"
  } > "$tmp"
  mv "$tmp" "$file"
}

setup_system() {
  export DEBIAN_FRONTEND=noninteractive

  cat > /etc/apt/apt.conf.d/99-install-retries <<'EOF'
// Retry dropped connections or HTTP 5xx; HTTP 400 is retried in the loop below.
Acquire::Retries "5";
Acquire::http::Timeout "30";
// Cloud images already have /etc/fuse.conf. Keep it; never prompt.
Dpkg::Options { "--force-confdef"; "--force-confold"; };
EOF

  local packages=()
  local need_docker=false

  if [[ "${INSTALL_DOCKER:-1}" == "1" ]] && ! command -v docker >/dev/null 2>&1; then
    need_docker=true
    install -m 0755 -d /etc/apt/keyrings
    curl --retry 3 --retry-delay 5 -fsSL https://download.docker.com/linux/ubuntu/gpg \
      -o /etc/apt/keyrings/docker.asc
    chmod 0644 /etc/apt/keyrings/docker.asc
    local version_id codename
    version_id="$(. /etc/os-release && echo "$VERSION_ID")"
    codename="$(. /etc/os-release && echo "$VERSION_CODENAME")"
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${codename} stable" \
      > /etc/apt/sources.list.d/docker.list
    # Pin Docker 28.5.2: Docker 29 defaults to containerd-snapshotter, which breaks DinD fuse-overlayfs.
    packages+=(
      "docker-ce=5:28.5.2-1~ubuntu.${version_id}~${codename}"
      "docker-ce-cli=5:28.5.2-1~ubuntu.${version_id}~${codename}"
      containerd.io
      docker-buildx-plugin
      docker-compose-plugin
      fuse-overlayfs
      iptables
    )
  fi

  if [[ ! -d /etc/ssl/certs ]]; then
    packages+=(ca-certificates)
  fi

  local cmd
  for cmd in curl git zsh direnv; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      packages+=("$cmd")
    fi
  done

  # NSS cert tools (certutil) are needed by localias / mkcert / Chromium trust stores.
  if ! command -v certutil >/dev/null 2>&1; then
    packages+=(libnss3-tools)
  fi

  if ((${#packages[@]})); then
    apt-get update
    local attempt=1
    until apt-get install -y --no-install-recommends -- "${packages[@]}"; do
      if ((attempt >= 5)); then
        echo "apt-get install failed after ${attempt} attempts: ${packages[*]}" >&2
        exit 1
      fi
      attempt=$((attempt + 1))
      sleep 2
    done
    rm -rf /var/lib/apt/lists/*
  fi

  if $need_docker; then
    install -d -m 0755 /etc/docker
    cat > /etc/docker/daemon.json <<'EOF'
{
  "storage-driver": "fuse-overlayfs"
}
EOF
    if [[ -x /usr/sbin/iptables-legacy ]]; then
      update-alternatives --set iptables /usr/sbin/iptables-legacy
    fi
    if [[ -x /usr/sbin/ip6tables-legacy ]]; then
      update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy
    fi
  fi

  if [[ "$AGENT_USER" != "root" ]]; then
    id -u "$AGENT_USER" &>/dev/null || useradd -m -s /bin/zsh "$AGENT_USER"
    groupadd -f docker
    usermod -s /bin/zsh -aG docker,sudo "$AGENT_USER"
    printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$AGENT_USER" > "/etc/sudoers.d/${AGENT_USER}"
    chmod 0440 "/etc/sudoers.d/${AGENT_USER}"
  fi

  # Install or upgrade mise to >= 2026.11.14 (required by python-starter-template).
  local mise_ver="" need_mise=false
  if ! command -v mise >/dev/null 2>&1; then
    need_mise=true
  else
    mise_ver="$(mise --version 2>/dev/null | tail -n 1 | awk '{print $1}')"
    if ! printf '%s\n' "$mise_ver" | awk -F. '($1 > 2026) || ($1 == 2026 && $2 > 11) || ($1 == 2026 && $2 == 11 && $3 >= 14) {ok=1} END {exit !ok}'; then
      need_mise=true
    fi
  fi
  if $need_mise; then
    curl --retry 3 --retry-delay 5 -fsSL https://mise.run | MISE_INSTALL_MUSL=1 MISE_INSTALL_PATH=/usr/local/bin/mise sh
  fi

  local agent_group
  agent_group="$(id -gn "$AGENT_USER")"
  install -d -m 0775 -o root -g "$agent_group" /etc/mise
  {
    cat <<'EOF'
[settings]
trusted_config_paths = ["/workspace"]

[tools]
uv = "latest"
EOF
    if ! PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" command -v gh >/dev/null 2>&1 \
      && ! command -v gh >/dev/null 2>&1; then
      echo 'gh = "latest"'
    fi
  } > /etc/mise/config.toml

  cat > /etc/mise/miserc.toml <<'EOF'
# Tied to https://github.com/iloveitaly/python-starter-template/ (.config/mise.{dev,extras}.toml)
env = ["dev", "extras"]
EOF
  chmod 0644 /etc/mise/config.toml /etc/mise/miserc.toml

  touch /etc/environment
  sed -i -E '/^(export )?(MISE_ENV|OP_INTEGRATION_DISABLED)=/d' /etc/environment
  printf '%s\n' 'MISE_ENV=dev,extras' >> /etc/environment
  chmod 0644 /etc/environment

  install -d -m 0755 /etc/zsh /etc/profile.d
  cat > /etc/zsh/agent-containers.zshenv <<'EOF'
# Sourced from /etc/zsh/zshenv on every zsh invocation (including non-interactive).
export MISE_ENV=dev,extras
eval "$(mise activate zsh --shims)"

if [[ ! -o interactive && -z "${DIRENV_DIR:-}" && -z "${DIRENV_IN_ENVRC:-}" ]] && command -v direnv >/dev/null 2>&1; then
  eval "$(direnv export zsh)"
fi
EOF
  chmod 0644 /etc/zsh/agent-containers.zshenv
  ensure_line 'source /etc/zsh/agent-containers.zshenv' /etc/zsh/zshenv
  chmod 0644 /etc/zsh/zshenv

  # POSIX-safe profile for bash -lc / sh -lc sessions (used by Codex Cloud and login bash).
  cat > /etc/profile.d/agent-containers.sh <<'EOF'
export MISE_ENV=dev,extras
case ":${PATH}:" in
  *":${HOME}/.local/share/mise/shims:"*) ;;
  *) PATH="${HOME}/.local/share/mise/shims:${PATH}" ;;
esac
export PATH

if [ -n "${BASH_VERSION:-}" ]; then
  case "$-" in
    *i*) ;;
    *)
      if [ -z "${DIRENV_DIR:-}" ] && [ -z "${DIRENV_IN_ENVRC:-}" ] && command -v direnv >/dev/null 2>&1; then
        eval "$(direnv export bash)"
      fi
      ;;
  esac
fi
EOF
  chmod 0644 /etc/profile.d/agent-containers.sh
}

setup_user() {
  cd "$1"

  if [[ "$AGENT_USER" != "root" && "$(id -u)" -eq 0 ]]; then
    echo "setup_user must not run as root when AGENT_USER=$AGENT_USER" >&2
    exit 1
  fi

  case ":${PATH}:" in
    *:/usr/local/bin:*) ;;
    *) export PATH="/usr/local/bin:$PATH" ;;
  esac

  rm -f "$HOME/.config/mise/miserc.toml"
  if [[ -d /opt/codex && -f "$HOME/.config/mise/config.toml" ]]; then
    # Remove restrictive/deprecated codex-universal settings before newer mise parses the file.
    sed -i -E '/^[[:space:]]*(disable_backends|override_tool_versions_filenames|idiomatic_version_file_enable_tools)[[:space:]]*=/d' \
      "$HOME/.config/mise/config.toml"
    mise settings add trusted_config_paths /workspace 2>/dev/null || true
  else
    rm -f "$HOME/.config/mise/config.toml"
  fi

  mkdir -p "$HOME/.config/direnv" "$HOME/.local/state/mise" "$HOME/.local/share/mise"
  cat > "$HOME/.config/direnv/direnv.toml" <<'EOF'
[whitelist]
prefix = ["/workspace"]
EOF

  touch "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.zshenv"
  sed -i -E '/^(export )?OP_INTEGRATION_DISABLED=/d' "$HOME/.bashrc" "$HOME/.zshenv"
  sed -i -E '/^export MISE_ENV=/d' "$HOME/.bashrc"
  prepend_line 'source /etc/profile.d/agent-containers.sh' "$HOME/.bashrc"
  ensure_line 'eval "$(mise activate bash)"' "$HOME/.bashrc"
  ensure_line 'eval "$(direnv hook bash)"' "$HOME/.bashrc"
  ensure_line 'eval "$(mise activate zsh)"' "$HOME/.zshrc"
  ensure_line 'eval "$(direnv hook zsh)"' "$HOME/.zshrc"

  # Initialize shared NSS DB for localias / Chromium trust stores.
  mkdir -p "$HOME/.pki/nssdb"
  if [[ ! -f "$HOME/.pki/nssdb/cert9.db" ]]; then
    certutil -d "sql:$HOME/.pki/nssdb" -N --empty-password
  fi

  if [[ -f .envrc ]]; then
    echo "Trusting .envrc in $PWD"
    direnv allow .
  fi

  if [[ -f mise.toml || -f .mise.toml || -d .config/mise || -f .config/mise.toml ]]; then
    mise trust --all --yes
  fi

  local mise_platform=""
  case "$(uname -m)" in
    x86_64) mise_platform=linux-x64 ;;
    aarch64|arm64) mise_platform=linux-arm64 ;;
  esac

  local lock_tools=(uv)
  if grep -q '^gh ' /etc/mise/config.toml; then
    lock_tools+=(gh)
  fi
  if [[ -n "$mise_platform" ]]; then
    mise lock -g --platform "$mise_platform" "${lock_tools[@]}"
  else
    mise lock -g "${lock_tools[@]}"
  fi
  mise install --yes

  local gh_ai_pr_dir="$HOME/.local/share/gh/extensions/gh-ai-pr"
  if [[ ! -d "$gh_ai_pr_dir" ]]; then
    mise exec -- gh extension install iloveitaly/gh-ai-pr
  fi

  if [[ -f justfile || -f Justfile || -f .justfile ]]; then
    if ! mise which just >/dev/null 2>&1; then
      echo "justfile found in $PWD but just is not installed via mise; skipping just setup"
    elif usage="$(mise exec -- just --usage setup 2>/dev/null)"; then
      local setup_cmd=(just setup)
      if grep -q -- "--skip-services" <<<"$usage"; then
        setup_cmd+=(--skip-services)
      fi
      echo "Running ${setup_cmd[*]} in $PWD"
      mise exec -- direnv exec . "${setup_cmd[@]}"
    else
      echo "justfile found in $PWD but no setup recipe; skipping"
    fi
  fi
}

main() {
  # Headless installs have no 1Password desktop app; keep this install-process-only.
  export OP_INTEGRATION_DISABLED=1
  local project_dir="$PWD"

  if [[ -z "${AGENT_USER:-}" ]]; then
    if [[ "$(id -u)" -ne 0 ]]; then
      AGENT_USER="$(id -un)"
    elif [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
      AGENT_USER="$SUDO_USER"
    elif [[ -d /opt/codex || -n "${CODEX_CI:-}" || -n "${CODEX_ENV_PYTHON_VERSION:-}" ]]; then
      AGENT_USER="root"
    else
      AGENT_USER="ubuntu"
    fi
  fi
  export AGENT_USER

  if [[ "$(id -u)" -eq 0 ]]; then
    setup_system
  else
    if ! sudo -n true 2>/dev/null; then
      echo "install.sh must run as root or with passwordless sudo" >&2
      exit 1
    fi
    sudo -n -E env \
      AGENT_USER="$AGENT_USER" \
      INSTALL_DOCKER="${INSTALL_DOCKER:-1}" \
      OP_INTEGRATION_DISABLED=1 \
      bash -euo pipefail -c "$(declare -f ensure_line setup_system); setup_system"
  fi

  if [[ "$(id -un)" == "$AGENT_USER" ]]; then
    MISE_ENV=dev,extras OP_INTEGRATION_DISABLED=1 setup_user "$project_dir"
  else
    sudo -n -E -u "$AGENT_USER" -H env \
      USER="$AGENT_USER" \
      LOGNAME="$AGENT_USER" \
      AGENT_USER="$AGENT_USER" \
      MISE_ENV=dev,extras \
      OP_INTEGRATION_DISABLED=1 \
      bash -euo pipefail -c "$(declare -f ensure_line prepend_line setup_user); setup_user \"\$1\"" _ "$project_dir"
  fi
}

main "$@"
