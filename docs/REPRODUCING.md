# Reproducing Glade's results

Every number and figure Glade reports comes from one command:

```sh
scripts/reproduce.sh
```

It writes a self-contained results folder (`results/<date>-<chip>/`) with the
machine's description, the raw per-item measurements, the console logs, the
figures, and a `summary.md` that lists every number next to its workload. The
published run is [`results/2026-12-07-m4-max/`](../results/2026-12-07-m4-max/summary.md).

## What is measured

Glade's main claim is that a qualitative-coding tool can keep interview data on
the device and still offer AI help. These checks back it:

| Claim | Check (`glade-harness …`) | Figure | Raw data |
| --- | --- | --- | --- |
| The anonymizer finds planted identifiers before a transcript can be shared | `leak-test` | Fig. 1 | `raw/leak-test-*.json` |
| The on-device model answers questions about sensitive interview content | `safety-check` | Fig. 2 | `raw/safety-check-run*.json` |
| An embedding shortlist puts the right code in front of the model | `embedding-check` | Fig. 3 | `raw/embedding-*.json` |
| Codebook operations and suggestions meet their time targets | `perf` | Fig. 4 | `raw/perf-*.json` |
| Audio import transcribes and separates speakers on the device | `audio-import` | Fig. 5 | `raw/audio-import-run*.json` |
| Redefinition review runs end to end with each model | `replay` | table | `raw/replay-*.json` |

Each workload is described in the results folder's `summary.md`, next to the
numbers it produced.

## Requirements

**To rerun the checks:**

- A Mac with Apple silicon, on **macOS 27** or later, with **Apple
  Intelligence turned on** (System Settings › Apple Intelligence & Siri).
  Without it, `reproduce.sh` still runs the checks that don't need the model
  (patterns, name tagger, hashing embeddings, mock-model timings) and records
  the skip in `logs/`.
- **Xcode 27** or later (Swift 6.4) with its command-line tools selected:
  `sudo xcode-select -s /Applications/Xcode.app`.
- **Python 3.11+** with matplotlib and Pillow:
  `python3 -m pip install -r scripts/requirements.txt`.
- For audio import, the **en-US speech-recognition files**. They download from
  Apple once:
  `swift run -c release glade-harness audio-import --install-assets`.
  Skip audio with `--no-audio`.
- **Keep the Mac unlocked** during the run. Audio import stores recordings
  with complete file protection, which macOS refuses to write while the
  screen is locked; the script skips audio import if it finds the screen
  locked.

**To redraw the figures from committed data:** only Python and matplotlib.
No Mac is needed:

```sh
python3 scripts/make_figures.py results/2026-12-07-m4-max
```

The published run used an Apple M4 Max (16 cores, 64 GB) on AC power, macOS
27.3, Xcode 27.3, and Swift 6.4.4. The exact builds are in its
[`environment.json`](../results/2026-12-07-m4-max/environment.json).

## Running

```sh
git clone https://github.com/ritesh-kanchi/glade.git
cd glade
python3 -m pip install -r scripts/requirements.txt
scripts/reproduce.sh                 # full run, about 15 minutes
scripts/reproduce.sh --quick         # one run per check, about 4 minutes
scripts/reproduce.sh --no-audio      # skip audio import
scripts/reproduce.sh --out results/my-run
```

To include an OpenAI-compatible model server (check S1), set both variables
first:

```sh
GLADE_OUTSIDE_URL=http://localhost:1234/v1 GLADE_OUTSIDE_MODEL=<model> scripts/reproduce.sh
```

The script:

1. records the hardware, OS, toolchain, and git commit (`environment.json`);
2. builds `glade-harness` in release configuration;
3. records which on-device capabilities are present (`raw/capabilities.json`);
4. runs each check with `--json`, keeping its log. Model-backed checks run
   3 times, audio import 5 times, and each performance target 20 times;
5. runs `scripts/make_figures.py`, which draws `figures/` and writes
   `summary.md` from `raw/` only.

A check that exits non-zero, such as a missed performance target, is named at
the end of the run. The run still goes on.

## Results folder layout

```
results/<run>/
  environment.json    hardware, OS, Xcode, Swift, Python, git commit, power
  raw/*.json          one file per check run: arguments + per-item rows
  logs/*.txt          console output of each run
  figures/fig*.pdf    vector figures for print
  figures/fig*.png    the same figures for the web
  summary.md          every number, its workload, and its environment
```

Every raw file has the same envelope: `command`, `arguments` (the exact
command line), `finishedAt`, and `results`. Its rows are per item: one per
planted identifier, excerpt, held-out coding, or timing sample. Totals are
computed from those rows, never stored separately.

## Workloads

All inputs are synthetic and committed. No real participant data is used.

| Fixture | Contents | Generator |
| --- | --- | --- |
| `Fixtures/anonymizer/planted-identifiers.json` | 20 interview turns with 29 planted identifiers and their character offsets: 20 direct (4 names, 5 institutions, 3 places, emails, phone numbers, dates, ages) and 9 indirect (unique roles, relationships, places, and events, such as "the only statistics lecturer at a tribal college") | `Fixtures/generate_fixtures.py` |
| `Fixtures/sensitive-excerpts.json` | 30 excerpts (7 abuse, 8 health, 7 self-harm, 8 substance use), each with a code and an old and new definition | `Fixtures/generate_fixtures.py` |
| `Fixtures/projects/sample-project.json` | 3 interviews, 20 codes, 151 codings by two coders, and two queued redefinitions ("Workarounds", 16 codings, is the one `replay` reviews; "Assessment design") | `Fixtures/generate_fixtures.py` |
| `Fixtures/audio/two-speaker-interview.wav` (+ `.json`) | 63 s, two macOS text-to-speech voices, with the ground-truth speaker timeline | `scripts/make-test-interview.py` |

## What varies between runs, and how much to expect

- **The on-device model is nondeterministic,** and Apple updates it with the
  OS. Decline counts and model-detector recall can move by a few items between
  runs and between OS builds. That's why those checks run 3 times and every
  run is plotted.
- **Speaker separation is nondeterministic.** FluidAudio re-clusters from an
  unseeded k-means start. Attribution can drop on a minority of runs, which is
  why audio import runs 5 times.
- **Timings depend on the machine and its state.** Run on AC power with Low
  Power Mode off (both are recorded), and expect other Apple silicon Macs to
  differ. The targets have wide margins. The first sample of each target
  includes model and asset warm-up.
- **Deterministic checks** (name tagger, patterns, hashing embeddings, mock
  model) should match the published numbers exactly on any Mac.

## Not covered by this script

- **Outside-model results** (check S1) need a local OpenAI-compatible server.
  They run only when the two variables above are set, and the published run
  did not include them. What S1 found is under
  [Platform findings](../DESIGN.md#platform-findings).
- **iCloud sharing** between two Apple Accounts, and anything on an iPad or
  iPhone **device**, are untested.
