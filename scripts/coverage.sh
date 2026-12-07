#!/bin/zsh
# Runs the test suite with coverage and fails if line coverage of a core module
# is below 80% (Verification Plan, DESIGN.md).
set -euo pipefail
cd "$(dirname "$0")/.."
SCRATCH=${SCRATCH:-.build-tests}
swift test --enable-code-coverage --scratch-path "$SCRATCH" > /dev/null
PROFDATA=$(find "$SCRATCH" -name default.profdata -path "*codecov*" | head -1)
# One test bundle per target (or a single GladeKitPackageTests bundle on older toolchains).
BINS=()
for b in $(find "$SCRATCH" -path "*.xctest/Contents/MacOS/*" -type f -perm -u+x); do BINS+=(-object "$b"); done
if [[ -z "$PROFDATA" || ${#BINS[@]} -eq 0 ]]; then echo "coverage data not found" >&2; exit 2; fi
fail=0
for module in GladeStore GladeShared GladeModels GladeAnonymize GladeCodebook; do
  pct=$(xcrun llvm-cov report "${BINS[@]:1}" -instr-profile "$PROFDATA" "Sources/$module" 2>/dev/null \
    | awk '/^TOTAL/ { print $(NF-3) }' | tr -d '%')
  printf "%-16s %6s%%\n" "$module" "$pct"
  if (( $(echo "$pct < 80" | bc -l) )); then fail=1; fi
done
if (( fail )); then echo "FAIL: a core module is below 80% line coverage"; exit 1; fi
echo "PASS: all core modules at or above 80% line coverage"
