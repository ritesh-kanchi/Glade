<p align="center">
  <img alt="The Glade app icon" src="docs/assets/hero.png">
</p>

# Glade

Glade is a native app for **qualitative coding of interview studies** on
macOS, iPadOS, and iPhone. Transcript preparation, coding, codebook upkeep, and
team review happen in one window. The AI help runs on Apple's **on-device
model** by default, so transcripts protected by an IRB protocol don't have to
leave the researcher's machine.

## Why

Interview analysis ends in *coding*: marking passages ("excerpts") with labels
("codes") defined in a codebook that keeps changing. Each time a definition
changes, earlier coding may no longer fit, and the only way to know is to
re-read every excerpt. Commercial tools add AI help by sending transcripts to
a cloud provider, which many IRB protocols don't allow. Team coding usually
means exporting files and comparing them in meetings.

Glade combines three things no single tool offered:

1. **On-device AI by default,** with an explicit per-project rule for what may
   leave the device.
2. **Team coding on one shared codebook,** with disagreements shown in place
   instead of exported files.
3. **A review queue after every codebook change** that lists each affected
   excerpt. An assistant can suggest "still fits" or "no longer fits" with a
   reason; the researcher decides.

The full design (goals, privacy architecture, the alternatives considered and
why they lost, and what the platform checks found) is in
**[DESIGN.md](DESIGN.md)**.

## Features

- **Import** a text transcript (`Speaker: text` lines) or an **audio
  recording**. Audio is transcribed and split by speaker on the device
  (SpeechAnalyzer + FluidAudio, with bundled models; it never downloads).
- **Anonymize before sharing:** a name tagger, patterns, and the on-device
  model flag direct and indirect identifiers. The uploader reviews them and
  confirms before anything can sync.
- **Code** excerpts, write notes, and get **code suggestions** ranked by an
  on-device embedding shortlist.
- **Merge, rename, and redefine** codes with full undo. A redefinition queues
  every affected excerpt for review, with optional model verdicts.
- **Compare coders:** an individual / all-coders view, disagreements, and
  resolution.
- **Optional outside model:** any OpenAI-compatible endpoint (for example, a
  model on a lab server), only if the project's policy allows it and only for
  anonymized text.

## Privacy boundary

Audio, original transcripts, and the placeholder list live only in a local
store that never syncs and is excluded from backup. Only a transcript the
uploader has reviewed and confirmed as anonymized is written to the shareable
store. Model requests can be built only from `SharedText` values created from
that anonymized data, never from notes or raw text. Only
`OpenAICompatibleExecutor` opens a network connection to a model, and it
re-checks the project's policy first.

## Results

All numbers below come from one run of `scripts/reproduce.sh` on an Apple M4
Max (64 GB, macOS 27.3, Xcode 27.3). Every workload is synthetic and committed.
Model-backed checks ran 3 times, audio import 5 times, and each timing 20
times; the figures show every run. The raw measurements, logs, vector PDFs, and
full tables are in
[`results/2026-12-07-m4-max/`](results/2026-12-07-m4-max/summary.md) (see its
[notes](results/2026-12-07-m4-max/NOTES.md)). To rerun them, see **[Reproducing the results](docs/REPRODUCING.md)**.

**Anonymizer.** The name tagger and patterns together catch 20 of 29 planted
identifiers but only 1 of the 9 indirect ones: unique roles, relationships, and places
that identify someone without naming them. Adding the on-device model raises this to 28 of 29 in each of
3 runs, including every direct identifier. The one miss, in every run, is
"the converted grain elevator on the north side of campus".

![Figure 1: Anonymizer recall by detector](results/2026-12-07-m4-max/figures/fig1-anonymizer-recall.png)

**Sensitive content.** With guided generation alone, the on-device model
declines 9 of 30 synthetic sensitive excerpts, mostly about substance use and
abuse. Glade retries a declined request once as text generation, validated
against the same schema, and gets an answer for all 30, in all 3 runs, with no
invalid replies.

![Figure 2: On-device declines on sensitive excerpts](results/2026-12-07-m4-max/figures/fig2-safety-declines.png)

**Code shortlist.** The model sees 12 of the codebook's codes, picked by
embedding similarity. With `NLContextualEmbedding`, the correct code is in that
shortlist for 44 of 50 held-out excerpts (median rank 3 of 20). A hashing
baseline gets 43 of 50 (median rank 6). With only 20 codes the shortlist is
easy; a 100-code codebook is the real test.

![Figure 3: Code shortlist recall](results/2026-12-07-m4-max/figures/fig3-shortlist-recall.png)

**Speed.** Merging 500 codings takes 7 ms, and the review queue after
redefining a 500-coding code appears in 4 ms. Embedding a 300-code codebook
takes 3.1 s, and an on-device code suggestion 2.2 s (median; 2.8 s at worst
against a 5 s target).

![Figure 4: Performance targets](results/2026-12-07-m4-max/figures/fig4-performance.png)

**Audio import.** On a 63-second two-voice recording, every one of 5 runs
attributes 95.9% of spoken time to the right speaker and recovers 166 of 169
words. Import runs at about 0.04× real time: under 2.5 minutes for an hour of
audio. The voices are text-to-speech, not real interview audio.

![Figure 5: Audio import](results/2026-12-07-m4-max/figures/fig5-audio-import.png)

## Requirements

- A Mac with Apple silicon on **macOS 27**, and **Xcode 27** (Swift 6.4).
- **Apple Intelligence** turned on for the assistant features. Without it,
  suggestions and "Ask Assistant" are hidden, and imported turns are marked
  "not checked" by the model detector. Everything else works.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to regenerate
  `Glade.xcodeproj` from `project.yml`.

## Build and run

```sh
git clone https://github.com/ritesh-kanchi/glade.git
cd glade
xcodegen generate
xcodebuild -project Glade.xcodeproj -scheme Glade -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

An unsigned build (`CODE_SIGNING_ALLOWED=NO`) needs no Apple developer
account. It keeps everything on disk and turns off iCloud, which traps without
the entitlement. For a signed build with iCloud sync, create
`Config/Local.xcconfig` (git-ignored) with your team ID and a bundle prefix you
own, as described in [`Config/Signing.xcconfig`](Config/Signing.xcconfig), and
run `xcodegen generate` again. Run a signed build once with
`-initializeCloudKitSchema` to push the schema to your iCloud container.

In the app, choose **Open Sample Project** to load a synthetic project (3
interviews, 20 codes, 151 codings by you and a sample second coder), or create
a project and **Import** a transcript.

Other targets:

```sh
xcodebuild -project Glade.xcodeproj -scheme GladeiPad   -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Glade.xcodeproj -scheme GladeiPhone -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Debug builds accept `-GladeDemo`: the app loads the sample, steps through the
main panels, writes PNG snapshots to its temp folder, and quits. iPad and
iPhone also take `-GladeDemoUndo` (an apply / undo / redo round trip) and
`-GladeDemoPosture columns|stacked|propped`. The last one fakes an iPhone Duo
fold, since the simulator has no hinge control.

## Tests and checks

```sh
swift test                              # 251 tests (Swift Testing); mock model, in-memory stores
swift test --skip GladeImportTests      # without the audio and speech import tests
scripts/coverage.sh                     # fails if a core module is below 80% line coverage
scripts/reproduce.sh                    # every reported number and figure (docs/REPRODUCING.md)
```

`glade-harness` runs each check on its own. Add `--json <file>` to any of
them to keep the per-item measurements:

```sh
swift run glade-harness environment                # which on-device capabilities this Mac has
swift run glade-harness leak-test                  # anonymizer recall per detector
swift run glade-harness safety-check               # on-device declines on sensitive excerpts
swift run glade-harness embedding-check            # code shortlist recall
swift run glade-harness perf --repeat 20           # performance targets (exit 1 if missed)
swift run glade-harness audio-import --speakers 2  # transcription + speaker separation vs. ground truth
swift run glade-harness replay --model mock        # redefinition review; or ondevice / outside
swift run glade-harness replay --merge "AI trust" --into "Trust in AI"
```

`Fixtures/generate_fixtures.py` regenerates the synthetic fixtures.
`scripts/make-test-interview.py` regenerates the synthetic two-speaker
recording. `scripts/fetch-diarization-models.sh` (developer-time only)
downloads the bundled speaker-separation models.

## Repository layout

| Path | Contents |
| --- | --- |
| `Sources/GladeStore` | Core Data model in code, local / private / shared stores, store assignment, policy, identity, remote changes |
| `Sources/GladeShared` | `SharedText` and `SharedPrompt`, the only way text enters a model request |
| `Sources/GladeModels` | Output types, model provider, OpenAI-compatible executor, schema validator, on-device text fallback, Keychain |
| `Sources/GladeAnonymize` | Detectors, flag merging, placeholders, review session, publish check, `Publisher` |
| `Sources/GladeImport` | Text and audio import (transcriber, diarizer, aligner, cleanup), asset installer |
| `Sources/GladeCodebook` | Codings, turn edits and anchoring, notes, merge / undo / remap, redefinition, review queue |
| `Sources/GladeEmbeddings` | Embedding providers, in-memory code vector index |
| `Sources/GladeAssistant` | Redefinition pipeline, code suggestions, instructions |
| `Sources/GladeCollab` | Projects, sharing, disagreements and resolution, notices |
| `Sources/GladeTestSupport` | Mock language model, fixture loader |
| `Sources/glade-harness` | Command-line checks behind every reported number |
| `Glade/`, `GladeiPad/`, `GladeiPhone/` | SwiftUI apps for macOS, iPadOS, and iPhone |
| `Fixtures/` | Synthetic transcripts, projects, identifiers, sensitive excerpts, audio |
| `results/` | Published result runs: environment, raw data, logs, figures |
| `scripts/` | Reproduction, figures, hero image, coverage, fixture tools |
| `DESIGN.md` | The design document: goals, architecture, alternatives considered, platform findings |
| `docs/REPRODUCING.md` | How to rerun every reported number and figure |

## Dependencies and licenses

Glade is released under the [MIT License](LICENSE). It uses:

- [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.9.1 (Apache 2.0)
  for offline speaker separation, in `GladeImport` only.
- Core ML speaker-diarization models from FluidInference
  (pyannote segmentation, WeSpeaker embeddings, PLDA), **CC-BY-4.0**, bundled
  unmodified. Attribution is in
  [`Glade/Resources/Licenses.md`](Glade/Resources/Licenses.md) and
  `Sources/GladeImport/Resources/DiarizationModels/`.
- [swift-argument-parser](https://github.com/apple/swift-argument-parser)
  (Apache 2.0), in `glade-harness` only.

No third-party code is on any path that sends data off the device.
