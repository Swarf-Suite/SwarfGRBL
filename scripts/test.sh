#!/bin/bash
# Every test, one module at a time, for GitHub's small Macs (ci.yml, release.yml). Run all together there, the heavy
# tests (stock simulation, a large library) starve the ones that drive the simulated machine in real time.
set -uo pipefail
cd "$(dirname "$0")/../swift"
swift build --build-tests || exit 1
failed=()
for dir in Tests/*/; do
  module="$(basename "$dir")"
  echo "== $module"
  swift test --skip-build --filter "^$module\\." || failed+=("$module")
done
if ((${#failed[@]})); then echo "== FAILED: ${failed[*]}"; exit 1; fi
