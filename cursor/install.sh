#!/usr/bin/env bash
set -euo pipefail

# Backwards-compatibility shim for repos pointing at cursor/install.sh.
if [[ -n "${BASH_SOURCE[0]:-}" && -f "$(dirname "${BASH_SOURCE[0]}")/../install.sh" ]]; then
  exec bash "$(dirname "${BASH_SOURCE[0]}")/../install.sh" "$@"
fi

curl --retry 3 --retry-delay 5 -fsSL \
  https://raw.githubusercontent.com/iloveitaly/agent-containers/master/install.sh | bash -s -- "$@"
