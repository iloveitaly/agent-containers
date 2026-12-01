#!/usr/bin/env bash
set -euo pipefail

as_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  else
    sudo -n "$@"
  fi
}

run_project_setup() {
  cd "$1"
  local docker_ready="$2"

  case ":${PATH}:" in
    *:/usr/local/bin:*) ;;
    *) export PATH="/usr/local/bin:$PATH" ;;
  esac
  export MISE_ENV=dev,extras

  if [[ -f .envrc ]]; then
    echo "Trusting .envrc in $PWD"
    direnv allow .
  fi

  if [[ -f mise.toml || -f .mise.toml || -d .config/mise || -f .config/mise.toml ]]; then
    mise trust --all --yes
  fi

  if [[ -f justfile || -f Justfile || -f .justfile ]]; then
    if ! mise which just >/dev/null 2>&1; then
      echo "justfile found in $PWD but just is not installed via mise; skipping just setup"
    elif usage="$(mise exec -- just --usage setup 2>/dev/null)"; then
      local setup_cmd=(just setup)
      if [[ "$docker_ready" != "true" ]] && grep -q -- "--skip-services" <<<"$usage"; then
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

  if [[ -z "${REQUIRE_DOCKER:-}" ]]; then
    if [[ -d /opt/codex || -n "${CODEX_CI:-}" ]]; then
      REQUIRE_DOCKER=0
    else
      REQUIRE_DOCKER=1
    fi
  fi

  local docker_ready=false
  if command -v docker >/dev/null 2>&1; then
    if as_root docker info >/dev/null 2>&1; then
      docker_ready=true
    else
      as_root service docker start >/dev/null 2>&1 || true
      local i
      for i in $(seq 1 40); do
        if as_root docker info >/dev/null 2>&1; then
          docker_ready=true
          break
        fi
        echo "waiting for dockerd (${i}/40)" >&2
        sleep 0.25
      done
    fi

    if $docker_ready; then
      # usermod -aG docker from install.sh does not apply until a new login.
      as_root chmod 666 /var/run/docker.sock
    elif [[ "$REQUIRE_DOCKER" == "1" ]]; then
      echo "dockerd did not become ready after waiting" >&2
      exit 1
    else
      echo "dockerd is unavailable in this environment; continuing with --skip-services" >&2
    fi
  fi

  if [[ "$(id -un)" == "$AGENT_USER" ]]; then
    run_project_setup "$project_dir" "$docker_ready"
  else
    sudo -n -E -u "$AGENT_USER" -H env \
      USER="$AGENT_USER" \
      LOGNAME="$AGENT_USER" \
      MISE_ENV=dev,extras \
      bash -euo pipefail -c "$(declare -f run_project_setup); run_project_setup \"\$1\" \"\$2\"" _ "$project_dir" "$docker_ready"
  fi
}

main "$@"
