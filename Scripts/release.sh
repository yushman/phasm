#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: ./Scripts/release.sh <version>" >&2
  exit 1
fi

RAW_VERSION="$1"
VERSION="${RAW_VERSION#v}"
TAG="v${VERSION}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

./Scripts/lint.sh --require-all
swift build
swift test

PLIST_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Packaging/Info.plist)"
if [[ "$PLIST_VERSION" != "$VERSION" ]]; then
  echo "ERROR: Packaging/Info.plist CFBundleShortVersionString is '$PLIST_VERSION', expected '$VERSION'." >&2
  exit 1
fi

if ! grep -Fq "## [${VERSION}]" CHANGELOG.md; then
  echo "ERROR: CHANGELOG.md does not contain '## [${VERSION}]'." >&2
  exit 1
fi

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "ERROR: Uncommitted changes detected in tracked files. Commit or stash them before releasing." >&2
  exit 1
fi

git push origin main

HEAD_SHA="$(git rev-parse HEAD)"
EXISTING_TAG_SHA="$(git rev-list -n 1 "$TAG" 2>/dev/null || true)"
if [[ -z "$EXISTING_TAG_SHA" ]]; then
  git tag "$TAG"
elif [[ "$EXISTING_TAG_SHA" != "$HEAD_SHA" ]]; then
  echo "ERROR: Tag ${TAG} already exists at ${EXISTING_TAG_SHA} (HEAD is ${HEAD_SHA})." >&2
  exit 1
fi

git push origin "$TAG"
echo "Released ${TAG}."
