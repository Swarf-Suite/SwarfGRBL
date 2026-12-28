#!/bin/bash
# Build all the tests and run them one module at a time.
#
#   scripts/test.sh                            every module
#   scripts/test.sh SGCoreTests SGLibraryTests  only these (all the tests are still compiled)
#
# GitHub (ci.yml, release.yml) runs only the modules that don't drive the simulated machine, the link or the camera in
# real time: its small Macs are too slow for those. The full set runs on the design Mac: scripts/ci.sh before a push,
# and scripts/tag-release.sh, which won't tag a release unless it passes.
set -uo pipefail
cd "$(dirname "$0")/../swift"
modules=("$@")
if ((${#modules[@]} == 0)); then for dir in Tests/*/; do modules+=("$(basename "$dir")"); done; fi
for m in "${modules[@]}"; do [[ -d "Tests/$m" ]] || { echo "No test module $m"; exit 1; }; done
swift build --build-tests || exit 1
failed=()
for m in "${modules[@]}"; do
  echo "== $m"
  swift test --skip-build --filter "^$m\\." || failed+=("$m")
done
if ((${#failed[@]})); then echo "== FAILED: ${failed[*]}"; exit 1; fi
