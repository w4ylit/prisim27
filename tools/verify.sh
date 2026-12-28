#!/usr/bin/env bash
#
# tools/verify.sh — one command, any Mac: build Prism and write a log that is
# small enough to paste back in full.
#
#   ./tools/verify.sh              build for the simulator (no signing, fast)
#   ./tools/verify.sh --test       also run the host-less unit tests
#   ./tools/verify.sh --device     also build for a connected iPhone (needs a team)
#
# The script never modifies sources. It regenerates Prism.xcodeproj from
# project.yml, builds, and prints:
#   1. every distinct compiler error (deduplicated, file:line, no absolute paths)
#   2. the build result
#   3. the path of the full log
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/Prism"
PROJECT="$APP_DIR/Prism.xcodeproj"
SCHEME="Prism"
LOG="${TMPDIR:-/tmp}/prism-verify.log"
ERRLOG="${TMPDIR:-/tmp}/prism-errors.txt"

RUN_TESTS=0
RUN_DEVICE=0
for arg in "$@"; do
  case "$arg" in
    --test)   RUN_TESTS=1 ;;
    --device) RUN_DEVICE=1 ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

say() { printf '\n== %s\n' "$*"; }

say "environment"
sw_vers 2>/dev/null | sed 's/^/   /' || echo "   (not macOS)"
xcodebuild -version 2>/dev/null | sed 's/^/   /' || {
  echo "   Xcode not found. Install it from the App Store (or developer.apple.com/download)."
  exit 1
}

if ! command -v xcodegen >/dev/null 2>&1; then
  echo
  echo "   xcodegen is missing:  brew install xcodegen"
  exit 1
fi

say "static audit (advisory)"
if command -v python3 >/dev/null 2>&1; then
  python3 "$ROOT/tools/audit_api.py" | sed 's/^/   /' || echo "   (audit reported findings — read them, they are heuristic)"
else
  echo "   python3 not found; skipped"
fi

say "generating project"
cd "$APP_DIR" || exit 1
xcodegen generate >/dev/null 2>"$LOG.gen" || {
  echo "   xcodegen failed:"; sed 's/^/   /' "$LOG.gen"; exit 1
}
echo "   $PROJECT"

: > "$LOG"

say "building (simulator, unsigned)"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -skipMacroValidation \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$APP_DIR/Generated/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build >>"$LOG" 2>&1
BUILD_STATUS=$?

if [ "$RUN_TESTS" -eq 1 ]; then
  SIM_NAME="$(xcrun simctl list devices available 2>/dev/null \
    | grep -Eo 'iPhone SE \(1st generation\)[^(]*' | head -1 | sed 's/ *$//')"
  if [ -z "$SIM_NAME" ]; then
    SIM_NAME="$(xcrun simctl list devices available 2>/dev/null \
      | grep -Eo 'iPhone [^(]+' | head -1 | sed 's/ *$//')"
  fi
  if [ -n "$SIM_NAME" ]; then
    say "testing on $SIM_NAME"
    xcodebuild \
      -project "$PROJECT" \
      -scheme "$SCHEME" \
  -skipMacroValidation \
      -destination "platform=iOS Simulator,name=$SIM_NAME" \
      -derivedDataPath "$APP_DIR/Generated/DerivedData" \
      CODE_SIGNING_ALLOWED=NO \
      test >>"$LOG" 2>&1
    echo "   test exit: $?"
  else
    echo "   no simulator available — open Xcode once, then Settings → Platforms to install an iOS runtime"
  fi
fi

if [ "$RUN_DEVICE" -eq 1 ]; then
  say "building (device)"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
  -skipMacroValidation \
    -configuration Debug \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$APP_DIR/Generated/DerivedData" \
    -allowProvisioningUpdates \
    build >>"$LOG" 2>&1
  echo "   device build exit: $?"
fi

say "distinct errors"
# File:line: message — absolute paths stripped, duplicates collapsed.
grep -E '(^|: )(error|fatal error):' "$LOG" \
  | sed -e "s|$ROOT/||g" -e 's|^/.*/Prism/|Prism/|' \
  | sed -E 's/[[:space:]]+/ /g' \
  | sort -u > "$ERRLOG"

ERROR_COUNT=$(wc -l < "$ERRLOG" | tr -d ' ')
if [ "$ERROR_COUNT" -eq 0 ]; then
  echo "   none"
else
  echo "   $ERROR_COUNT unique error line(s):"
  head -80 "$ERRLOG" | sed 's/^/   /'
  if [ "$ERROR_COUNT" -gt 80 ]; then
    echo "   … $((ERROR_COUNT - 80)) more in $ERRLOG"
  fi
fi

say "result"
if grep -q '\*\* BUILD SUCCEEDED \*\*' "$LOG"; then
  echo "   BUILD SUCCEEDED"
elif grep -q '\*\* BUILD FAILED \*\*' "$LOG"; then
  echo "   BUILD FAILED"
else
  echo "   inconclusive — see the log"
fi

say "log"
echo "   $LOG"
echo "   errors-only extract: $ERRLOG"
echo
echo "   Paste these back:  the error list above (plus 'result')."
echo "   If the list is empty but the build failed, attach the log itself."
