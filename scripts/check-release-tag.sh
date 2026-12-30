#!/usr/bin/env bash
# Checks that a release tag matches VERSION: v<VERSION>, optionally with a suffix (v0.2.0-preview).
# usage: scripts/check-release-tag.sh <tag>
set -euo pipefail
cd "$(dirname "$0")/.."
tag="${1:-}"
version="$(cat VERSION)"
if [[ "$tag" == "v$version" ]]; then
  :
elif [[ "$tag" == "v$version-"* && "${tag#"v$version-"}" =~ ^[0-9A-Za-z][0-9A-Za-z.-]*$ ]]; then
  :
else
  printf 'Tag "%s" does not match VERSION (%s). Use v%s or v%s-<suffix>.\n' "$tag" "$version" "$version" "$version" >&2
  exit 1
fi
echo "Tag $tag matches VERSION $version."
