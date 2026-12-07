#!/usr/bin/env bash
# Reproduce every number and figure Glade reports.
#
#   scripts/reproduce.sh [--out DIR] [--quick] [--no-audio]
#
# Writes into DIR (default results/<date>-<chip>):
#   environment.json   hardware, OS, toolchain, git commit
#   raw/*.json         per-item measurements from glade-harness --json
#   logs/*.txt         the harness's console output for each run
#   figures/*.pdf|png  drawn by scripts/make_figures.py from raw/
#   summary.md         every reported number, with its workload and environment
#
# Needs: macOS 27+, Xcode 27+, Python 3 with matplotlib. The on-device model
# checks need Apple Intelligence; without it they are skipped and noted.
# --quick runs each nondeterministic check once instead of several times.
# --no-audio skips audio import (needs en-US speech files; see docs/REPRODUCING.md).
# Set GLADE_OUTSIDE_URL and GLADE_OUTSIDE_MODEL to also replay against an
# OpenAI-compatible server (check S1).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="" QUICK=0 AUDIO=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --quick) QUICK=1; shift ;;
    --no-audio) AUDIO=0; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

CHIP=$(sysctl -n machdep.cpu.brand_string | tr '[:upper:] ' '[:lower:]-' | sed 's/^apple-//')
OUT=${OUT:-results/$(date +%Y-%m-%d)-$CHIP}
RUNS=$([[ $QUICK == 1 ]] && echo 1 || echo 3)          # model-backed checks
PERF_REPEATS=$([[ $QUICK == 1 ]] && echo 3 || echo 20)
AUDIO_RUNS=$([[ $QUICK == 1 ]] && echo 1 || echo 5)
mkdir -p "$OUT/raw" "$OUT/logs"

echo "==> environment"
python3 scripts/capture_environment.py "$OUT/environment.json"
cat "$OUT/environment.json"

echo "==> build glade-harness (release)"
swift build -c release --product glade-harness
H=$(swift build -c release --show-bin-path)/glade-harness

# run NAME ARGS...: runs the harness, keeps its JSON and log; a failed check
# (for example a missed performance target) is recorded, not fatal.
FAILED=()
run() {
  local name=$1; shift
  echo "==> $name"
  if ! "$H" "$@" --json "$OUT/raw/$name.json" 2>&1 | tee "$OUT/logs/$name.txt"; then
    FAILED+=("$name")
  fi
}

"$H" environment --json "$OUT/raw/capabilities.json" | tee "$OUT/logs/capabilities.txt"
has() { python3 -c "import json,sys; sys.exit(0 if json.load(open('$OUT/raw/capabilities.json'))['results']['$1'] else 1)"; }

run perf-mock perf --mock --repeat "$PERF_REPEATS"
run leak-test-no-model leak-test --no-model
run embedding-hashing embedding-check --hashing
run replay-mock replay --model mock

if has contextualEmbeddings; then
  run embedding-contextual embedding-check
fi
if has appleIntelligence; then
  run perf-ondevice perf --repeat "$PERF_REPEATS"
  for i in $(seq 1 "$RUNS"); do
    run "leak-test-run$i" leak-test
    run "safety-check-run$i" safety-check
    run "replay-ondevice-run$i" replay --model ondevice
  done
else
  echo "Apple Intelligence unavailable: on-device checks skipped" | tee "$OUT/logs/ondevice-skipped.txt"
fi

# Audio import writes the recording's word times with complete file protection,
# which macOS refuses while the screen is locked.
screen_locked() { ioreg -n Root -d1 -a 2>/dev/null | grep -A1 CGSSessionScreenIsLocked | grep -q '<true/>'; }

if [[ $AUDIO == 1 ]] && ! has speechAssets; then
  echo "speech files missing: audio import skipped (run glade-harness audio-import --install-assets once)" \
    | tee "$OUT/logs/audio-skipped.txt"
elif [[ $AUDIO == 1 ]] && screen_locked; then
  echo "screen locked: audio import skipped (it writes protected files, which need the Mac unlocked)" \
    | tee "$OUT/logs/audio-skipped.txt"
elif [[ $AUDIO == 1 ]]; then
  for i in $(seq 1 "$AUDIO_RUNS"); do run "audio-import-run$i" audio-import --speakers 2; done
fi

if [[ -n "${GLADE_OUTSIDE_URL:-}" && -n "${GLADE_OUTSIDE_MODEL:-}" ]]; then
  run replay-outside replay --model outside --outside-url "$GLADE_OUTSIDE_URL" \
    --outside-model "$GLADE_OUTSIDE_MODEL" --timeout 300
fi

echo "==> figures and summary"
python3 scripts/make_figures.py "$OUT"

if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "checks that exited non-zero: ${FAILED[*]} (see $OUT/logs)"
fi
echo "done: $OUT"
