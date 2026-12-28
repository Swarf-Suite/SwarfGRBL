#!/bin/bash
# Tag a release and push it, which starts .github/workflows/release.yml. Every test must pass on this Mac first: GitHub
# only runs some of them (scripts/test.sh).
#
#   scripts/tag-release.sh 2.8
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?usage: scripts/tag-release.sh VERSION}"; tag="v${version#v}"
stop() { echo "Not tagged: $1"; exit 1; }
[[ "$tag" =~ ^v[0-9]+(\.[0-9]+)+$ ]] || stop "$version isn't a version like 2.8"
[[ "$(git branch --show-current)" == main ]] || stop "switch to main first"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || stop "there are uncommitted changes"
[[ -z "$(git ls-remote origin "refs/tags/$tag")" ]] || stop "$tag is already on GitHub"
commit="$(git rev-parse HEAD)"
scripts/ci.sh || stop "the tests failed"
[[ "$(git rev-parse HEAD)" == "$commit" ]] || stop "main changed while the tests ran"
git push origin main
git tag "$tag" "$commit"
git push origin "$tag"
echo "$tag is building: gh run list --workflow release.yml"
