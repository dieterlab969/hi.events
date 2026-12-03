#!/usr/bin/env bash
set -euo pipefail

if [[ ${SSH_ORIGINAL_COMMAND:-} =~ ^deploy\ ([0-9a-f]{40})$ ]]; then
    exec "$(dirname -- "$0")/deploy-release.sh" deploy "${BASH_REMATCH[1]}"
fi

echo 'Only release deployment is available with this key.' >&2
exit 2
