#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MATCHES="$(grep -rnE 'Task\.detached.*\[([^]]*[^A-Za-z0-9_])?self([^A-Za-z0-9_]|$)' Sources/ || true)"

if [[ -n "$MATCHES" ]]; then
  cat >&2 <<EOF
ERROR: Found Task.detached closure capturing self:
$MATCHES

Capturing self (including [weak self]) inside Task.detached fails on macOS 15 CI
(Swift 6.0-6.2) with: error: sending 'self' risks causing data races.

Use an outer @MainActor Task that awaits a detached task capturing only Sendable values:
    Task { [weak self] in
        let value = await Task.detached(priority: .userInitiated) {
            // Sendable values only - no self capture
        }.value
        guard let self, !Task.isCancelled else { return }
        // update UI on @MainActor
    }
EOF
  exit 1
fi

echo "OK: no Task.detached self captures found."
