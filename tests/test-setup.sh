#!/usr/bin/env bash
set -euo pipefail

IMAGE="${IMAGE:-ubuntu-docker-mise-direnv:local}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p \
  "$tmp/none" \
  "$tmp/nosetup" \
  "$tmp/setup" \
  "$tmp/setup-with-just" \
  "$tmp/setup-skip-services" \
  "$tmp/setup-with-envrc" \
  "$tmp/setup-shim" \
  "$tmp/start-full-setup" \
  "$tmp/codex-app"

# No justfile -> no marker.
# Justfile without `setup` -> no marker.
printf 'default:\n\techo hello\n' > "$tmp/nosetup/Justfile"

# `setup` without `just` in mise -> skipped, no marker.
printf 'setup:\n\techo ran-setup > marker\n' > "$tmp/setup/Justfile"

# `setup` with `just` in mise -> runs `just setup` with OP_INTEGRATION_DISABLED=1 and preserves build secrets.
printf 'setup:\n\tprintf "%%s %%s\\n" "$OP_INTEGRATION_DISABLED" "${BUILD_SECRET-}" > marker\n' > "$tmp/setup-with-just/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/setup-with-just/mise.toml"

# `setup` advertising --skip-services -> install.sh passes --skip-services.
printf '[arg("skip_services", long="skip-services", value="true")]\nsetup skip_services="false":\n\tprintf "%%s %%s\\n" "$OP_INTEGRATION_DISABLED" "{{skip_services}}" > marker\n' > "$tmp/setup-skip-services/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/setup-skip-services/mise.toml"

# `setup` with .envrc outside /workspace -> direnv allow + direnv exec exposes FROM_DIRENV.
printf 'setup:\n\tprintf "%%s %%s\\n" "$FROM_DIRENV" "$OP_INTEGRATION_DISABLED" > marker\n' > "$tmp/setup-with-envrc/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/setup-with-envrc/mise.toml"
printf 'export FROM_DIRENV=from-direnv\n' > "$tmp/setup-with-envrc/.envrc"

# Backwards-compatibility shim test.
printf 'setup:\n\tprintf "%%s\\n" "$OP_INTEGRATION_DISABLED" > marker\n' > "$tmp/setup-shim/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/setup-shim/mise.toml"

# `start.sh` privileged DinD test outside /workspace -> preserves RUNTIME_SECRET, unsets OP_INTEGRATION_DISABLED, skips --skip-services.
printf '[arg("skip_services", long="skip-services", value="true")]\nsetup skip_services="false":\n\tprintf "%%s %%s %%s %%s\\n" "$FROM_DIRENV" "${RUNTIME_SECRET-}" "${OP_INTEGRATION_DISABLED-}" "{{skip_services}}" > marker\n' > "$tmp/start-full-setup/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/start-full-setup/mise.toml"
printf 'export FROM_DIRENV=from-direnv\n' > "$tmp/start-full-setup/.envrc"

# Codex Cloud simulation (root user, /opt/codex, unprivileged container).
printf '[arg("skip_services", long="skip-services", value="true")]\nsetup skip_services="false":\n\tprintf "%%s %%s %%s\\n" "$FROM_DIRENV" "${OP_INTEGRATION_DISABLED-}" "{{skip_services}}" > marker\n' > "$tmp/codex-app/Justfile"
printf '[tools]\njust = "latest"\n' > "$tmp/codex-app/mise.toml"
printf 'export FROM_DIRENV=from-direnv\n' > "$tmp/codex-app/.envrc"

echo "==> Checking base image configuration"
docker run --rm "$IMAGE" zsh -cu '
  for cmd in docker zsh mise direnv certutil uv gh tmux xz python3 jq rg unzip; do
    command -v "$cmd" >/dev/null
  done
  locale -a | grep -qiE "en_US\.(utf8|UTF-8)"
  test -f /home/ubuntu/.pki/nssdb/cert9.db
  test -x /home/ubuntu/.local/share/gh/extensions/gh-ai-pr/gh-ai-pr

  test "$(stat -c "%U:%G %a" /etc/zsh/zshenv)" = "root:root 644"
  test "$(stat -c "%U:%G %a" /etc/zsh/agent-containers.zshenv)" = "root:root 644"
  test "$(stat -c "%U:%G %a" /etc/profile.d/agent-containers.sh)" = "root:root 644"
  test "$(stat -c "%U:%G %a" /etc/environment)" = "root:root 644"

  test -f /etc/mise/config.toml
  test -f /etc/mise/miserc.toml
  test -f /etc/mise/mise.lock
  ! grep -q "lineinfile" /etc/mise/config.toml
  grep -q "trusted_config_paths" /etc/mise/config.toml
  grep -qxF "env = [\"dev\", \"extras\"]" /etc/mise/miserc.toml

  ! find /home/ubuntu -user root 2>/dev/null | grep .

  for f in /etc/environment /etc/zsh/zshenv /etc/zsh/agent-containers.zshenv /etc/profile.d/agent-containers.sh /home/ubuntu/.zshenv /home/ubuntu/.bashrc; do
    ! grep -q "OP_INTEGRATION_DISABLED" "$f"
  done

  test "$(DIRENV_DIR=-/already zsh -c "print -r -- \"\$DIRENV_DIR\"")" = "-/already"
'

docker run --rm "$IMAGE" bash -lc '
  test "$MISE_ENV" = "dev,extras"
  case ":$PATH:" in
    *":/home/ubuntu/.local/share/mise/shims:"*) ;;
    *) echo "missing mise shims in bash -lc PATH: $PATH" >&2; exit 1 ;;
  esac
  command -v uv >/dev/null
  test "$(DIRENV_DIR=-/already bash -lc "printf %s \"\$DIRENV_DIR\"")" = "-/already"
'

echo "==> Checking install.sh no-op / skip fixtures"
docker run --rm \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$tmp/none:/workspace" \
  -w /workspace \
  "$IMAGE" bash /tmp/install.sh
[ ! -e "$tmp/none/marker" ]

docker run --rm \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$tmp/nosetup:/workspace" \
  -w /workspace \
  "$IMAGE" bash /tmp/install.sh
[ ! -e "$tmp/nosetup/marker" ]

docker run --rm \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$tmp/setup:/workspace" \
  -w /workspace \
  "$IMAGE" bash /tmp/install.sh
[ ! -e "$tmp/setup/marker" ]

echo "==> Checking install.sh piped stdin, secrets, .envrc, and --skip-services"
docker run --rm \
  -e BUILD_SECRET=secret-ok \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$tmp/setup-with-just:/workspace" \
  -v "$tmp/setup-with-envrc:/opt/app" \
  -w /workspace \
  "$IMAGE" bash -c '
    set -euo pipefail
    sudo chown -R ubuntu:ubuntu /workspace /opt/app
    cat /tmp/install.sh | bash
    cd /opt/app
    bash /tmp/install.sh
  '
grep -qx '1 secret-ok' "$tmp/setup-with-just/marker"
grep -qx 'from-direnv 1' "$tmp/setup-with-envrc/marker"

docker run --rm \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$tmp/setup-skip-services:/workspace" \
  -w /workspace \
  "$IMAGE" bash -c '
    set -euo pipefail
    sudo chown -R ubuntu:ubuntu /workspace
    bash /tmp/install.sh
  '
grep -qx '1 true' "$tmp/setup-skip-services/marker"

echo "==> Checking cursor/install.sh backwards-compatibility shim"
docker run --rm \
  -v "$REPO_ROOT:/repo:ro" \
  -v "$tmp/setup-shim:/workspace" \
  -w /workspace \
  "$IMAGE" bash -c '
    set -euo pipefail
    sudo chown -R ubuntu:ubuntu /workspace
    bash /repo/cursor/install.sh
  '
grep -qx '1' "$tmp/setup-shim/marker"

echo "==> Checking start.sh privileged DinD + runtime secrets"
docker run --rm --privileged \
  -e RUNTIME_SECRET=op-token-ok \
  -v "$REPO_ROOT/start.sh:/tmp/start.sh:ro" \
  -v "$tmp/start-full-setup:/opt/start-app" \
  -w /opt/start-app \
  "$IMAGE" bash -c '
    set -euo pipefail
    sudo chown -R ubuntu:ubuntu /opt/start-app
    mise install
    bash /tmp/start.sh
    docker info >/dev/null
  '
grep -qx 'from-direnv op-token-ok  false' "$tmp/start-full-setup/marker"

echo "==> Checking Codex Cloud root/unprivileged simulation"
docker run --rm --user root \
  -v "$REPO_ROOT/install.sh:/tmp/install.sh:ro" \
  -v "$REPO_ROOT/start.sh:/tmp/start.sh:ro" \
  -v "$tmp/codex-app:/workspace" \
  -w /workspace \
  "$IMAGE" bash -c '
    set -euo pipefail
    mkdir -p /opt/codex /root/.config/mise
    cat > /root/.config/mise/config.toml <<EOF
[settings]
experimental = true
override_tool_versions_filenames = "none"
idiomatic_version_file_enable_tools = []
disable_backends = ["asdf", "vfox"]
EOF
    bash /tmp/install.sh
    ! grep -q "disable_backends" /root/.config/mise/config.toml
    test -d /root/.local/share/mise/installs/just
    grep -qx "from-direnv 1 true" /workspace/marker

    bash -lc "test \"\$MISE_ENV\" = \"dev,extras\" && test \"\$FROM_DIRENV\" = \"from-direnv\" && command -v just >/dev/null"

    # Unprivileged container has no dockerd; start.sh must succeed and pass --skip-services.
    bash /tmp/start.sh
  '
grep -qx 'from-direnv  true' "$tmp/codex-app/marker"
