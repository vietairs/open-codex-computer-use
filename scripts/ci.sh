#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"${repo_root}/scripts/check-docs.sh"
"${repo_root}/scripts/check-repo-hygiene.sh"
"${repo_root}/scripts/check-action-pinning.sh"

while IFS= read -r file; do
  bash -n "$file"
done < <(find "${repo_root}/scripts" -type f -name '*.sh' | sort)

while IFS= read -r file; do
  node --check "$file"
done < <(find "${repo_root}/scripts" -type f -name '*.mjs' | sort)

node --test "${repo_root}/scripts/ocu-config.test.mjs"
node --test "${repo_root}/scripts/npm/package-manifest.test.mjs"

(
  cd "${repo_root}/apps/OpenComputerUseLinux"
  python3 -m unittest -v runtime_test.py
)

# The shared MCP Go files are copied, not linked, between the Linux and Windows modules; they must not drift.
for shared in mcp_protocol.go mcp_protocol_test.go mcp_era.go mcp_era_test.go mcp_conformance_test.go; do
  cmp "${repo_root}/apps/OpenComputerUseLinux/${shared}" "${repo_root}/apps/OpenComputerUseWindows/${shared}" \
    || { echo "apps/*/${shared} must stay byte-identical in the Linux and Windows modules"; exit 1; }
done

if command -v go >/dev/null 2>&1; then
  (
    cd "${repo_root}/apps/OpenComputerUseWindows"
    go test ./...
  )
  (
    cd "${repo_root}/apps/OpenComputerUseLinux"
    go test ./...
  )
fi

echo "基础 CI 检查通过"
