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

./Scripts/check-concurrency.sh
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
echo "Waiting for CI workflow on commit ${HEAD_SHA}..."

RUN_ID=""
for _ in $(seq 1 30); do
  RUN_ID="$(gh run list --workflow CI --branch main --limit 10 --json databaseId,headSha --jq ".[] | select(.headSha == \"${HEAD_SHA}\") | .databaseId" | head -n 1 || true)"
  if [[ -n "$RUN_ID" ]]; then
    break
  fi
  sleep 2
done

if [[ -z "$RUN_ID" ]]; then
  echo "ERROR: Could not find a CI workflow run for commit ${HEAD_SHA}." >&2
  exit 1
fi

echo "Watching CI run ${RUN_ID}..."
gh run watch "$RUN_ID" --exit-status

EXISTING_TAG_SHA="$(git rev-list -n 1 "$TAG" 2>/dev/null || true)"
if [[ -z "$EXISTING_TAG_SHA" ]]; then
  git tag "$TAG"
elif [[ "$EXISTING_TAG_SHA" != "$HEAD_SHA" ]]; then
  echo "ERROR: Tag ${TAG} already exists at ${EXISTING_TAG_SHA} (HEAD is ${HEAD_SHA})." >&2
  exit 1
fi

git push origin "$TAG"
echo "Released ${TAG}."
