<p align="center">
  <img alt="The Glade app icon" src="docs/assets/hero.png">
</p>

# Glade

Glade is an AI-assisted native Mac, iPad, and iPhone app for **coding interview
transcripts**. It unifies the coding process: turning a recording into a
clean, speaker-labeled transcript, coding it, keeping the codebook up to date,
and working through disagreements with your team.

When a definition changes, Glade lists every excerpt it affects so nothing goes
stale. On request, an AI assistant suggests whether each one still fits and
explains why; the judgment and analysis stay with the researcher. The AI runs
on Apple's **on-device model** by default, or on a model the researcher
chooses. Teams collaborate over iCloud, and Glade never sends un-anonymized
text to the cloud.

## Why

Interview studies in HCI, education, and health end in **coding**. A
researcher reads each transcript and marks passages (excerpts) with labels
(codes), defined in a **codebook** that keeps changing as the analysis goes on.
Every time a definition is narrowed, merged, or rewritten, earlier coding may
no longer fit, and the only way to find out is to re-read every affected
excerpt. Three other costs pile on top:

- **Preparation is a separate job:** transcribing, labeling speakers, and
  fixing errors, usually in a different tool.
- **Team coding is brittle:** coders export files and compare them in
  meetings, where disagreements are easy to miss.
- **AI help conflicts with IRB protocols:** built-in AI features send
  transcripts to the vendor's cloud.

Existing tools cover parts of this. ATLAS.ti has a mature coding interface but
runs its AI in the vendor's cloud; QualCoder is free and local but hard to set
up and offers no help keeping the codebook current; a frontier model such as
Claude is strong but needs the transcript in the cloud and has no shared
codebook. The fast tools also tend to **decide the themes for you**, handing
back a finished-looking codebook from a single interview. No single tool
combines all four of these, which is what Glade does:

1. On-device or self-hosted AI by default, with explicit per-project rules for
   what may leave the device.
2. Collaborative coding on one shared codebook.
3. A review step after a codebook change that lists every affected excerpt.
4. AI that suggests and explains, while the researcher makes every decision.

The full design (goals, privacy architecture, the alternatives considered and
why they lost, and what the platform checks found) is in
**[DESIGN.md](DESIGN.md)**.

## Features

- **Import** a text transcript or an **audio recording**. Audio is transcribed
  on the device by Apple's SpeechAnalyzer, and FluidAudio works out who is
  speaking, both with bundled models; import never downloads anything.
  Because speaker separation is the least reliable step, Glade asks for the
  number of speakers, runs separation three times and keeps the run that best
  matches pauses, and reassigns short stray segments. You then fix errors
  while playing the audio line by line.
- **Anonymize before sharing:** Apple's name tagger, regular-expression
  patterns, and the on-device model flag direct identifiers (names,
  institutions, emails) and indirect ones ("the only statistics lecturer at a
  tribal college"). The uploader reviews every flag, can add missed ones, and
  confirms.
- **Code in one window:** transcript, codebook, notes, and coder views. Code
  suggestions come from a 12-code shortlist picked by Apple's text embeddings
  (`NLContextualEmbedding`), which the on-device model ranks and explains.
- **Keep the codebook current:** merge relabels every coding at once, with no
  model call, and can be undone. Redefine puts every coding of that code into
  a **review queue**; if you ask, the assistant adds "still fits" or "no longer
  fits", an optional better code, and a one-line reason. The assistant never
  codes on its own and never runs unless asked.
- **Collaborate over iCloud (CloudKit):** switch between your codings and
  everyone's, list disagreements, and filter by several codes to see how they
  overlap.
- **Choose the model:** Apple's on-device Foundation Models by default, or, if
  the project's policy allows it, any OpenAI-compatible endpoint (LM Studio,
  Ollama, vLLM, or a hosted API), plugged in through the Foundation Models
  provider API (`LanguageModel`). An outside model only ever receives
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
Max (64 GB RAM), macOS 27.3, Xcode 27.3, and Swift 6.4.4. Every workload is
synthetic and committed, and no IRB-protected data was used. Checks that use
the model ran 3 times, audio import 5 times, and each speed target 20 times;
every figure shows every run. Each check has a non-AI comparison: rule-based
detectors without the model, structured output without Glade's plain-text
retry, a bag-of-words "hashing" embedding, and a deterministic keyword-rule
fake model. The raw per-item measurements, logs, vector PDFs, and full tables
are in [`results/2026-12-07-m4-max/`](results/2026-12-07-m4-max/summary.md)
(see its [notes](results/2026-12-07-m4-max/NOTES.md)). To rerun them, see
**[Reproducing the results](docs/REPRODUCING.md)**.

### Anonymizer: the on-device model is what catches indirect identifiers

![Figure 1: Identifiers caught by each detector, out of 29 (20 direct, 9 indirect).](results/2026-12-07-m4-max/figures/fig1-anonymizer-recall.png)

| Detector | Caught (of 29) | Direct (of 20) | Indirect (of 9) |
| --- | --- | --- | --- |
| Name tagger | 12 | 11 | 1 |
| Patterns | 8 | 8 | 0 |
| Name tagger + patterns (no model) | 20 | 19 | 1 |
| On-device model alone (3 runs) | 22–23 | 14–15 | 8 |
| **All three** (3 runs) | **28** | **20** | **8** |

Neither half is enough alone. The rule-based detectors find almost every
direct identifier but only 1 of 9 indirect ones; the model finds 8 of 9
indirect ones but misses a quarter of the direct ones. One identifier got past
all three in every run: "the converted grain elevator on the north side of
campus."

### Sensitive content: Glade's plain-text retry gets an answer for every excerpt

![Figure 2: Sensitive excerpts the on-device model declined, by topic, with and without Glade's plain-text retry.](results/2026-12-07-m4-max/figures/fig2-safety-declines.png)

Asked for structured output alone, Apple's on-device model declined **9 of
30** sensitive excerpts in each of the three runs, mostly on substance use (5
of 8) and abuse (3 of 7). With Glade's fallback (retry once as plain text,
then check the reply against the same JSON schema), it declined **0 of 30** in
every run, with no invalid replies. The fallback came from a bug found in
early testing: structured-output mode also declined *harmless* review prompts
whenever the shortlist included a definition that mentioned AI.

### Code shortlist: better at the top, about the same at the cutoff

![Figure 3: Share of excerpts whose correct code is at or above each rank, Apple's embedding vs. the hashing baseline.](results/2026-12-07-m4-max/figures/fig3-shortlist-recall.png)

| Embedding | Correct code in top 12 | Median rank (of 20) | Ranked #1 |
| --- | --- | --- | --- |
| `NLContextualEmbedding` | 44/50 | 3 | 11/50 |
| Hashing bag-of-words (baseline) | 43/50 | 6 | 5/50 |

Apple's contextual embeddings put the right code first twice as often, and in
the top 5 for 72% of excerpts against 48% for the baseline. At the 12-code
cutoff Glade actually uses, the two are nearly tied.

### Speed: well under every target

![Figure 4: Time for each performance target over 20 runs, against its limit (log scale).](results/2026-12-07-m4-max/figures/fig4-performance.png)

| Target | Median | Worst of 20 | Limit |
| --- | --- | --- | --- |
| Merge 500 codings, including save | 7 ms | 8 ms | 2 s |
| Review queue after redefining a 500-coding code | 4 ms | 4 ms | 1 s |
| Embed a 300-code codebook | 3.1 s | 3.4 s | 60 s |
| Code suggestion, on-device model | 2.2 s | 2.8 s | 5 s |

### Audio import

![Figure 5: Speaker attribution, words recovered, and import speed across 5 audio-import runs.](results/2026-12-07-m4-max/figures/fig5-audio-import.png)

All 5 runs credited **95.9%** of speech time to the right speaker and
transcribed **166 of 169 words (98.2%)** correctly. Import ran at about 0.04×
real time, so an hour of audio takes under 2.5 minutes against a 15-minute
target. The recording uses two text-to-speech voices, not real interview audio.

### Redefinition review: the suggestions aren't stable

Every model reviewed all 16 codings queued by narrowing "Workarounds":

| Model | Declined | Still fits / No longer fits | Time for 16 items |
| --- | --- | --- | --- |
| Keyword-rule fake model (pipeline check only) | 0 | 7 / 9 | 0.02 s |
| **Apple on-device** (3 runs) | 0 | **7–11 / 5–9** | **21–24 s** (~1.4 s per item) |
| Gemma 4 12B, local server\* | 0 | 7 / 9 | 277 s |
| Qwen 3.8 27B, local server\* | 0 | 6 / 10 | 139 s (needed a 300 s timeout) |

\*Run on 2026-11-15, one run each, on an earlier OS build; not part of the
published results. Rerun with `GLADE_OUTSIDE_URL` and `GLADE_OUTSIDE_MODEL`
(see [Reproducing the results](docs/REPRODUCING.md)).

No model declined an item, but the verdicts aren't stable: on the same 16
codings, the on-device model said "still fits" for 11, then 7, then 9. With no
labeled answers, none of these can be scored, and for a subjective judgment
there may not be a single right answer. A suggestion is one sample of a
model's opinion, which is why Glade attaches a reason to each one and leaves
the decision to the researcher.

### Where Glade did worse, or no better

- **Merging is no better than ATLAS.ti;** both merge codes in one action.
  Glade's advantage is the review queue after a *redefinition*.
- **Review suggestions change from run to run** (7 to 11 "still fits" of the
  same 16), and without labeled answers none can be scored.
- **The contextual embedding doesn't help at the cutoff Glade uses:** it ties
  the hashing baseline at 12, and with 20 codes a 12-code shortlist covers 60%
  of the codebook, which makes this an easy test.
- **The on-device model alone misses direct identifiers** (14–15 of 20, worse
  than the rule-based detectors' 19); it only works in combination.

### Limitations

- **Synthetic data.** Every fixture is synthetic, and the audio is two
  text-to-speech voices; real interviews have crosstalk, accents, and noise,
  and real identifiers are harder to spot than planted ones.
- **No ground truth for review suggestions:** the review check shows that
  each model completes the review, not that its suggestions are right.
- **Small samples, small codebook:** 29 identifiers, 30 sensitive excerpts, 50
  held-out codings, 16 review items, and one 63-second recording. The shortlist
  result needs a rerun on a 100+ code codebook.
- **Model results are a snapshot:** Apple's on-device model changes with OS
  updates and isn't deterministic, and the two local models ran once each.
- **Accepted privacy gaps:** text edited after the first upload isn't
  re-checked for identifiers, and nothing can be redacted after publishing.
- **Sharing between two Apple Accounts is untested,** as is anything on an
  iPad or iPhone device.

## Requirements

- A Mac with Apple silicon on **macOS 27**, and **Xcode 27** (Swift 6.4).
- **Apple Intelligence** turned on for the assistant features. Without it,
  suggestions and "Ask Assistant" are hidden, and imported turns are marked
  "not checked" by the model detector. Everything else works.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to regenerate
  `Glade.xcodeproj` from `project.yml`.

## Build and run

```sh
git clone https://github.com/ritesh-kanchi/Glade.git
cd Glade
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

## AI use policy

This project was developed using AI tools for code generation, debugging, and
refactoring. Additionally, AI assisted the generation of figures and writing
present in this README and the accompanying blog post. The author made all
core design and product decisions and carried out all interactions with the
system. The poster was not generated with AI.
