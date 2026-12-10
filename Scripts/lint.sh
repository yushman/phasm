#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

REQUIRE_ALL=false
RUN_PERIPHERY=false

for arg in "$@"; do
  case "$arg" in
    --require-all)
      REQUIRE_ALL=true
      ;;
    --periphery)
      RUN_PERIPHERY=true
      ;;
    -h|--help)
      cat <<EOF
Usage: ./Scripts/lint.sh [--require-all] [--periphery]

Runs:
  1. ./Scripts/check-concurrency.sh
  2. xcrun swift-format lint (syntax lint rules via .swift-format)
  3. swiftlint lint --strict (via .swiftlint.yml)
  4. periphery scan (only when --periphery is passed, via .periphery.yml)

Options:
  --require-all  Fail if optional local tools (swiftlint) are not installed.
  --periphery    Also run Periphery dead-code scan (requires a Swift build).
EOF
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument '$arg'." >&2
      exit 1
      ;;
  esac
done

echo "==> Concurrency check"
./Scripts/check-concurrency.sh

echo "==> swift-format lint"
if xcrun --find swift-format >/dev/null 2>&1; then
  SWIFT_FORMAT_OUTPUT="$(xcrun swift-format lint --configuration .swift-format --parallel --recursive Sources 2>&1 || true)"
  SWIFT_FORMAT_ISSUES="$(printf '%s\n' "$SWIFT_FORMAT_OUTPUT" | grep -vE '^$|\[(Indentation|AddLines|Spacing|LineLength|TrailingComma|RemoveLines)\]' || true)"
  if [[ -n "$SWIFT_FORMAT_ISSUES" ]]; then
    printf '%s\n' "$SWIFT_FORMAT_ISSUES" >&2
    echo "ERROR: swift-format lint found issues." >&2
    exit 1
  fi
  echo "OK: swift-format lint passed."
else
  if [[ "$REQUIRE_ALL" == true ]]; then
    echo "ERROR: xcrun swift-format not found." >&2
    exit 1
  fi
  echo "SKIP: xcrun swift-format not found."
fi

echo "==> SwiftLint"
if command -v swiftlint >/dev/null 2>&1; then
  swiftlint lint --strict --quiet
  echo "OK: swiftlint passed."
else
  if [[ "$REQUIRE_ALL" == true ]]; then
    echo "ERROR: swiftlint not found. Install with: brew install swiftlint" >&2
    exit 1
  fi
  echo "SKIP: swiftlint not found (install with: brew install swiftlint)."
fi

if [[ "$RUN_PERIPHERY" == true ]]; then
  echo "==> Periphery"
  if ! command -v periphery >/dev/null 2>&1; then
    echo "ERROR: periphery not found. Install with: brew install peripheryapp/periphery/periphery" >&2
    exit 1
  fi
  swift build --build-tests
  if [[ -d ".build/out/v5" ]]; then
    periphery scan --skip-build --index-store-path .build/out
  else
    periphery scan --skip-build
  fi
fi
