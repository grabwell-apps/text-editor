#!/bin/zsh
# Unit tests plus the app's off-screen self-test, in a scratch folder (never the user's settings or session).
set -euo pipefail
cd "$(dirname "$0")/.."
# Every interface string the sources use is in the String Catalog.
python3 scripts/localize.py check
swift test -j "${BUILD_JOBS:-2}" 2>&1 | grep -E "Executed|error|failed" | tail -3
swift build -j "${BUILD_JOBS:-2}" 2>&1 | grep -E "error" || true
SCRATCH=$(mktemp -d /tmp/text-editor-selftest.XXXXXX)
trap 'rm -rf "$SCRATCH"; defaults delete texteditor.selftest >/dev/null 2>&1 || true' EXIT
TEXT_EDITOR_SUPPORT_DIR="$SCRATCH" TEXT_EDITOR_DEFAULTS_SUITE=texteditor.selftest "$(swift build --show-bin-path)/MacApp" --selftest 2>&1 | grep -v "cursor is invalid"
