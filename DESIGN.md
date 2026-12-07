# Glade: Local-First Collaborative Qualitative Coding

*   **Author:** Ritesh Kanchi
*   **Date:** 2026-11-15, with implementation notes through 2026-12

--------------------------------------------------------------------------------

## Overview

Glade is a macOS app (iPadOS to follow) for coding interview transcripts in
qualitative research. Coding means marking passages of a transcript
("excerpts") with labels ("codes") collected in a list of definitions (the
"codebook"). Glade is for small research teams in HCI, education, and health
who code interviews together and work under an Institutional Review Board (IRB)
protocol.

**Context.** Glade is a course project, built by several AI coding agents
working in parallel from this document. It is designed for one research team at
a time. Statements in this document about speed or size assume these limits per
project: at most 30 transcripts of up to 90 minutes each, 5 coders, 300 codes,
and 5,000 codings.

Glade does four things in one window:

1.  **Turns interview audio into a transcript on the device.** It transcribes
    the recording, separates interviewer from interviewee, and lets the
    uploader fix errors while listening to each line.
2.  **Keeps identifying data on the uploader's device.** Before a transcript is
    shared, an on-device check flags possible identifiers (names, places, job
    titles, unique events) and replaces them with placeholders. Speaker names
    are replaced with generated labels. The uploader confirms the result. Only
    this anonymized transcript is synced or sent by Glade. Audio, the original
    transcript, and the list of which placeholder stands for which real name are
    never synced or sent by Glade (see Risks & Mitigations for device backups).
3.  **Lets a team code the same transcripts together.** Anonymized transcripts,
    codings, notes, and one shared codebook are shared between coders through
    iCloud, usually within seconds to a few minutes (iCloud does not guarantee a
    delivery time). Each coder can view only their own codings or everyone's. A
    disagreement view lists places where coders applied different codes to the
    same passage. Coders can attach notes to any passage.
4.  **Helps with codebook upkeep without taking over.** When codes are merged,
    every affected coding is relabeled at once. When a code's definition is
    narrowed or rewritten, every coding whose code changed since its coder last
    reviewed it appears in a review queue. On request, an assistant adds a
    suggestion to queued codings: whether each still fits and, if not, which
    code might fit better, with a short reason. The researcher decides every
    item. The assistant can also suggest codes for a passage the researcher
    selects. It never codes on its own.

The assistant runs on Apple's on-device language model by default. A project
can allow outside models; each coder can then choose one on their own device
(for example a lab server running Ollama, or a hosted API). An outside model
only ever receives anonymized text.

### Glossary

*   **Speaker turn:** one uninterrupted stretch of speech by one speaker, the
    unit a transcript is split into.
*   **Code / codebook:** a label with a name and definition / the project's
    list of codes, shared by all coders.
*   **Coding:** one coder's application of one code to a character range in one
    speaker turn.
*   **Excerpt:** not stored. It is the set of codings and notes that share a
    speaker turn and character range. Two coders marking the same words create
    two codings on the same excerpt; one coder applying two codes to the same
    words creates two codings.
*   **Note:** free text a coder attaches to an excerpt.
*   **Owner / participant / uploader:** the person who created the project /
    anyone the project is shared with (the owner is also a participant) / the
    participant who imported and published a given transcript.
*   **Review queue:** the codings whose code's definition changed since their
    coder last reviewed them.
*   **Group:** all codings in the review queue that belong to one code.
*   **Assistant suggestion:** the assistant's verdict, optional suggested code,
    and reason for one queued coding.

## The Problem

Coding interviews is slow, and much of the time goes to work that repeats.

*   **Codebook changes make earlier coding stale.** Researchers revise the
    codebook as they code. When a definition changes, every excerpt already
    coded with it may no longer fit, and the only way to know is to re-read
    them all. When two codes turn out to mean the same thing, they must be
    combined everywhere.
*   **Preparing transcripts is a separate, manual pass.** Before coding starts,
    someone transcribes the audio, labels who is speaking, and fixes errors,
    often in a different tool from the one used for coding.
*   **Team coding is awkward.** The author's team shares one ATLAS.ti license.
    Coders work separately, then compare work by exporting files and meeting.
    In the author's experience, disagreements are easy to miss this way.
*   **AI help conflicts with privacy rules.** Interview data is usually
    protected under an IRB protocol. The built-in AI features of the tools the
    author's team uses send transcripts to the vendor's chosen cloud provider.
    Researchers either go without AI help or risk breaking their protocol.
*   **The interface is spread out.** The codebook, the transcript, and review
    tasks sit in separate panels and dialogs, and AI features add more.

**Proposed solution.** Glade keeps preparation, coding, codebook upkeep, and
team review in one window. It draws one privacy line: identifying data stays on
the uploader's device, and only a confirmed anonymized transcript is shared
with collaborators or sent to any outside model. The assistant suggests and the
researcher decides.

**What sets Glade apart, stated plainly.** In the author's observation of the
version the team uses, ATLAS.ti merges codes in one action, may offer a manual
code-splitting tool (check the team's version), and offers cloud AI coding.
CollabCoder covers AI-assisted reconciliation between coders, and PaTAT covers
interactive code suggestions. Glade's case rests on the combination, not on any
one feature:

1.  On-device AI by default, with an explicit rule for what may leave the
    device.
2.  Team coding on a shared codebook in one window, without exporting files.
3.  After a definition changes, every coding it affects appears in a review
    queue, and an assistant can, on request, suggest and explain a decision for
    each one. The researcher makes every decision.

Code splitting with proposed reassignments was part of the original concept and
was dropped (see Non-Goals). Without it, item 3 covers only definition changes.

## Goals

Each goal states what must be true when the feature is done.

*   **G1. One window.** These actions are available in one window without
    opening a separate dialog: create, edit, or remove a coding; add or edit a
    note; merge codes; edit a definition; decide a review item; resolve a
    disagreement.
*   **G2. On-device transcript preparation.** A user can import an audio file
    and get a transcript split into speaker turns, labeled interviewer or
    interviewee, with start and end times for each turn. Interview audio and
    text are never sent during import. The user can play the audio for any line
    and correct the text.
*   **G3. Upload privacy check.** Before a transcript is shared, Glade flags
    possible identifiers and replaces them with placeholders, and replaces
    speaker names with generated labels. Each detector is set to flag a span
    when it is uncertain. The uploader sees the flagged spans, any turns the
    check could not process ("not checked"), and the full text; must
    acknowledge every "not checked" turn; can add, remove, or edit flags; and
    confirms. Nothing is shared until the uploader confirms, and confirmation is
    blocked if any original identifier text remains in the anonymized text.
*   **G4. Two kinds of storage.** Raw audio, the original transcript, and the
    placeholder list live in storage that never syncs and is excluded from
    device backup. Only confirmed anonymized transcripts, codings, notes, and
    the codebook live in storage that syncs. Only the confirmation step in G3
    copies data from the first to the second.
*   **G5. Outbound data controls.** Two rules, one per path out of the device:
    *   **Outside model requests** are built only from shared-text values that
        can be created from synced records, never from raw data or notes. A
        single executor sends them and refuses any request whose content the
        project policy does not allow. No other code in Glade opens a network
        connection to a model.
    *   **iCloud sync** is controlled by where data is stored, because Apple's
        sync container uploads anything saved in a synced store without passing
        through Glade code. Raw entities exist only in a configuration that is
        never attached to iCloud. A test fails if any raw entity appears in an
        iCloud-backed configuration. This is weaker than a check at send time:
        a wrong save into a synced store would be uploaded, and the test cannot
        catch it while the app runs.
*   **G6. Shared coding.** Coders on the same project see each other's codings,
    notes, and codebook changes after iCloud delivers them. Any coder can
    create codes, which then appear for everyone on every transcript. An
    excerpt can carry several codes. Excerpts can cover part of a speaker turn.
    A coder can add codes to any existing excerpt (one with codes, a note, or
    both, including excerpts other coders created); selecting the excerpt and
    adding a code creates a new coding with exactly that turn and range, owned
    by that coder.
*   **G7. Shared transcript fixes.** Any coder can correct a transcription
    error in the shared anonymized text, and the fix reaches all coders. An
    edit inside an excerpt stays part of that excerpt. An edit outside an
    excerpt does not change which words the excerpt covers.
*   **G8. View toggle.** Each coder starts in "Individual" view and can switch
    to "All" at any time. The toggle filters codings and notes.
*   **G9. Disagreement view.** Glade lists every place where two coders coded
    overlapping text in the same speaker turn with different sets of codes.
    Resolving an item sets every involved coder's codes on that text to the
    agreed set, and records who resolved it and when.
*   **G10. Direct merge.** Merging codes relabels every affected coding in one
    action, with no model call and no review queue. A coder who had more than
    one of the merged codes on the same range ends up with the new code once.
    Undo restores the codings this merge changed or removed, as they were at
    merge time, and is refused with an explanation if any of them has since
    been edited or removed. Merges that would form a cycle are refused.
*   **G11. Redefinition review queue.** When a code's definition is narrowed or
    rewritten, every coding with that code whose coder has not reviewed it
    against the new definition appears in the review queue. The queue is
    computed by a query on every device, so no device writes queue records and
    a coding made offline under an old definition appears once the new
    definition arrives. Each item shows the excerpt, the definition its coder
    last reviewed it against, and the current definition. The reviewer keeps
    the code, changes it to another code, or removes it. A "clarification only"
    option saves a definition's wording without queuing anything (for example a
    typo fix).
    *   **Assistant on request.** "Ask assistant" on a group sends each of its
        queued codings, one at a time, to the model and records a suggestion:
        still fits or no longer fits, optionally a suggested code from the
        12-code shortlist, and a reason. If the model declines a coding, the
        suggestion is "model declined." "Apply suggestions in group" is
        available after the group's items are shown; it keeps codings marked
        "still fits," changes codings marked "no longer fits" that have a
        suggested code, and leaves every other item in the queue.
*   **G12. Suggestions on request.** For a passage the researcher selects, the
    assistant suggests up to 3 codes from the 12-code shortlist, each with a
    short reason. Suggestions are never applied without the researcher's
    action.
*   **G13. Model choice under a project policy.** The on-device model is the
    default. Only the project owner can change the policy level in Glade (see
    Trust model and roles). The policy has three levels:
    *   `onDeviceOnly`: nothing is sent to an outside model.
    *   `codebookOnly`: an outside model may receive code names and definitions,
        but no transcript text. This level is kept to match IRB protocols that
        distinguish codebook text from interview excerpts. No current feature
        sends codebook text alone, so it currently behaves like
        `onDeviceOnly`.
    *   `outsideModelAllowed`: an outside model may receive code names,
        definitions, and confirmed anonymized transcript text.

    When the policy allows an outside model, each coder may choose one on their
    own device. A coder with no outside model configured uses the on-device
    model. Notes and raw data are never sent under any level.
*   **G14. Notes.** Any coder can attach a note to an excerpt, with or without
    codes. Notes are visible to every coder and any coder can edit them; each
    note records its author and last editor. If the last coding on a note's
    excerpt is removed, the note stays on the same words. Notes are never sent
    to any model.

## Non-Goals

*   **Code splitting.** Splitting one code into several, with or without
    proposed reassignments, is out of scope. It may return in a later phase.
*   **Shared text formatting.** Bold, italic, lists, and other formatting are
    deferred (see Future Improvements).
*   **Privacy checks after the first upload.** Edits to shared text and notes
    after confirmation are not checked. Keeping identifiers out of later edits
    is the researcher's responsibility. The app says so where users edit shared
    text and notes.
*   **Independent double coding.** No hiding of other coders' work until a
    coder finishes, no logging of view switches, and no agreement statistics
    (Cohen's kappa, Krippendorff's alpha). Glade supports collaborative coding,
    where the team builds one interpretation together. It does not support
    studies whose protocol requires coders to work blind to each other.
*   **Automatic coding.** The assistant does not code whole transcripts, does
    not apply codes on its own, does not run unless asked, and does not scan
    uncoded text for new matches after a definition is broadened.
*   **Themes.** No theme verification, interrogation, or prescription. Grouping
    codes into themes may come later.
*   **Audio for collaborators.** Only the uploader can play audio. Other coders
    work from text.
*   **File export and import as the way to collaborate.** Collaboration is
    through iCloud.
*   **Platforms other than macOS and iPadOS,** and any collaborator without an
    Apple device and Apple Account.
*   **Redaction after publishing.** There is no tool to remove an identifier
    from synced records after confirmation. Glade keeps few copies of excerpt
    text instead (see Risks & Mitigations).
*   **Evaluation and study design.** The user study, its metrics, and the time
    savings claim in the original writeup are handled in a separate document.
*   **Scale beyond the limits in the Overview.**

## Risks & Mitigations

| Risk | Consequence | Mitigation or "Accepted" |
| --- | --- | --- |
| Identifiers typed into shared text or notes after upload | Synced to all participants | Accepted. The app shows a notice where shared text and notes are edited. |
| The detectors miss an identifier at upload, or the uploader's light confirmation misses it | Synced to all participants | Detectors flag when uncertain; every "not checked" turn must be acknowledged; the publish-time check blocks any remaining original text; the uploader confirms. Remaining risk accepted. |
| The owner's iCloud storage quota is exceeded | Sync stops for the project | Audio never syncs; text-only records fit at the Overview limits. Otherwise accepted. |
| The owner's account is lost or the share is revoked | Participants lose the project at their next sync | Accepted. |
| Destructive edits with no backup | Lost codings or text | Merge undo only. Otherwise accepted. |
| Two coders edit the same speaker turn's text at the same moment | One edit is lost without notice | Accepted (TD1). |
| A managed or institutional Apple Account has iCloud turned off | No collaboration for that person | Glade works unshared. Accepted. |
| Device backups copy raw data | Raw data in iCloud Backup or Time Machine | Raw files and the local store are excluded from backup (covers iCloud Backup). Time Machine copies to the user's own disk; accepted. |
| The team's IRB does not approve storing anonymized transcripts in iCloud | Collaboration not allowed | IRB gate before the Phase 2 exit (see Build order). If not approved, Glade ships unshared. |
| CloudKit encrypted fields do not work with shared records on OS 27 | Transcript text readable by Apple in iCloud | Checked in S4. If so, accepted under the IRB gate. |
| The on-device model refuses sensitive content | No suggestion for that coding | "Model declined" suggestion; check S2 measures the rate. |
| Apple's provider protocol differs from this plan | Model layer must change | Check S4; fallback to Alt-E1 (internal interface). |
| A participant modifies the app to change the policy or exfiltrate text | Anonymized text reaches a destination the owner did not approve | Accepted under the trust model: participants already hold the anonymized text. |

## Open Questions

*   **Glade's contribution without splitting.** Is the combination described
    in "What sets Glade apart" enough for the course project, or should code
    splitting return in a later phase?
*   **A use for `codebookOnly`.** No current feature sends codebook text
    alone. Candidate features: help rewriting a definition, or finding
    near-duplicate codes by name and definition.
*   **Model policy and sync as separate switches.** Can a project sync through
    iCloud while forbidding all outside models? (Assumed yes.)
*   **Facts to confirm in Phase 0 checks** (see Build order):
    *   S1: which of the team's intended outside servers support JSON Schema
        output.
    *   S2: how often Apple's on-device model declines sensitive interview
        content.
    *   S3: whether `NLContextualEmbedding` shortlists codes well enough.
    *   S4: the on-device model's context window; the exact
        `LanguageModelExecutor` signatures (the WWDC26 Session 339 samples are
        not consistent with each other); Core Data sharing and the macOS share
        sheet for `CKShare`; CloudKit encrypted fields on shared records;
        SpeechAnalyzer language coverage; whether SwiftData supports sharing
        between accounts on OS 27 (Alt-A1); how many codes fit in one on-device
        prompt (Alt-D6).

## Critical User Journeys (CUJs)

### CUJ 1: Import an interview and share it

*   **Given**: A project owner on macOS 27 has created a project whose policy
    is `onDeviceOnly`. The speech and language files Glade needs were installed
    at first launch. The owner has an interview recording.
*   **When**: The owner imports the audio, waits for transcription and speaker
    separation, labels which speaker is the interviewer, fixes a few
    transcription errors while playing the audio line by line, reviews the
    flagged identifiers, acknowledges one "not checked" turn, flags one missed
    name by hand, and confirms.
*   **Then**: The anonymized transcript, split into speaker turns labeled
    "Interviewer" and "Participant 1," appears for every collaborator after
    iCloud delivers it. The audio, the original text, the speakers' real names,
    and the placeholder list remain only on the owner's Mac. The Glade process
    opened no network connection carrying project data before the owner
    confirmed.

### CUJ 2: Join a project and code alongside others

*   **Given**: A second researcher with an Apple Account has received an iCloud
    share invitation for the project.
*   **When**: They accept the invitation, open a transcript, select part of an
    interviewee's turn, and apply two codes, one existing and one they create.
    They then select an excerpt the owner coded and add a third code to it.
*   **Then**: The codings and the new code appear for the other coders after
    iCloud delivers them. The new researcher starts in "Individual" view and
    sees only their own codings and notes until they switch to "All." They
    cannot play the audio.

### CUJ 3: Merge two codes

*   **Given**: The shared codebook has "AI trust" and "Trust in AI," each used on
    several excerpts; some coders applied both to the same range.
*   **When**: A coder merges "AI trust" into "Trust in AI."
*   **Then**: Every coding of "AI trust" now carries "Trust in AI." A coder who
    had both on the same range now has it once. No model call is made and
    nothing is queued. Undo, if no affected coding has changed since, restores
    the original codings. A coding of "AI trust" that arrives later from an
    offline coder is relabeled to "Trust in AI" when it syncs.

### CUJ 4: Narrow a code's definition

*   **Given**: The code "Workarounds" has 40 codings across 6 transcripts.
*   **When**: A coder rewrites its definition to cover only workarounds for
    software limits, not for policy limits, then chooses "Ask assistant" on the
    "Workarounds" group.
*   **Then**: All 40 codings appear in the review queue as soon as the
    definition is saved. The assistant adds a suggestion to each, such as "no
    longer fits: describes a policy workaround; suggested code: Policy
    friction." The coder keeps, changes, or removes each, or applies the
    suggestions for the group after viewing it. A coding the model declines
    shows "model declined" and stays in the queue until the coder decides it.

### CUJ 5: Get code suggestions for a selection

*   **Given**: A shared codebook of 120 codes and the on-device model.
*   **When**: A coder selects a sentence and asks for suggestions.
*   **Then**: Within 5 seconds (see Non-Functional Requirements), up to three
    codes from the shortlist appear, each with a one-line reason. Nothing is
    applied until the coder picks one.

### CUJ 6: Resolve a disagreement

*   **Given**: Two coders coded overlapping text in the same interviewee turn,
    one with "Workarounds" and one with "Policy friction."
*   **When**: The team opens the disagreement view and agrees the passage
    carries both codes.
*   **Then**: Both coders' codings on that text now carry both codes. The item
    is recorded as resolved by whom and when, and no longer appears in the
    list.

### CUJ 7: Leave a note

*   **Given**: A published transcript and two coders in the project.
*   **When**: One coder adds a note to one of their excerpts ("ambivalent;
    revisit after interview 4") and another note to a passage with no codes.
*   **Then**: In "All" view, the other coder sees both notes and their author.
    The other coder adds a code to the passage with only a note. No note text
    is sent to any model.

## Technical Plan (Architecture)

### Architecture decisions

| # | Decision | Chosen option | Main consequence |
| --- | --- | --- | --- |
| TD1 | Storage and sync | Core Data with Apple's iCloud sharing container (`NSPersistentCloudKitContainer`) | iCloud privacy is enforced by which store an entity lives in (G5), not by a send-time check. Apple's mirroring resolves conflicts; Glade cannot show a coder an edit that was lost. |
| TD2 | Model layer | Glade's own `LanguageModel` and `LanguageModelExecutor` for OpenAI-compatible servers, on Apple's Foundation Models protocol | One `LanguageModelSession` API for all models. Minimum OS is macOS 27 and iPadOS 27. The executor is the only network path to a model. |
| TD3 | Transcription and speaker separation | Apple SpeechAnalyzer for words; FluidAudio's offline pyannote pipeline for who spoke when, with models bundled | Two timelines aligned into speaker turns by Glade. Glade sends no interview data during import. |
| TD4 | Suggestion shortlist | On-device embeddings, computed in memory | No stored vectors; recomputed after changes. |
| TD5 | Redefinition review | A review queue computed by query from `seenRevision`; a fixed per-item model pipeline adds suggestions when the reviewer asks | Every affected coding is in the queue on every device, with nothing to duplicate. Each model call is small and the same shape; no tool calling is needed. |

**Apple's provider types, in brief.** In Apple's Foundation Models framework
(macOS 27 and later), a `LanguageModel` describes a model and what it can do; a
`LanguageModelExecutor` performs requests for that model; a
`LanguageModelSession` is what app code uses to send prompts and receive text
or structured output, the same way for Apple's on-device model or any provider
that implements the two protocols. Source: Apple, WWDC26 Session 339, "Bring an
LLM provider to the Foundation Models framework."

### Components

Glade is one Swift package (`GladeKit`) used by the macOS app and by a
command-line harness. The package is split into modules so each can be built
and tested on its own, and so module boundaries can enforce privacy rules
(see Models and the outside-model executor).

```text
 ┌──────────────────────────── macOS app (SwiftUI) ────────────────────────────┐
 │  Transcript + codebook + review queue + disagreements + notes in one window  │
 └───────┬──────────────┬───────────────┬───────────────┬──────────────────────┘
         │              │               │               │
   ┌─────▼─────┐  ┌─────▼──────┐  ┌─────▼──────┐  ┌─────▼────────┐
   │  Import   │  │ Anonymizer │  │  Codebook  │  │ Collaboration│
   │ Speech +  │─►│ detect,    │  │ merge,     │  │ share, view  │
   │ FluidAudio│  │ replace,   │  │ redefine,  │  │ toggle,      │
   │ + aligner │  │ confirm,   │  │ queue,     │  │ disagreements│
   │           │  │ publish    │  │ turn edits │  │ notices      │
   └─────┬─────┘  └─────┬──────┘  └──┬──────┬──┘  └─────┬────────┘
         │              │ publish    │      │ group     │
         │              │ (only path │      ▼           │
         │              │  raw→cloud)│  ┌───────────┐   │
         │              │            │  │ Assistant │◄──┼── Embeddings
         │              │            │  │ pipeline +│   │   (in memory)
         │              │            │  │ suggester │   │
         │              │            │  └─────┬─────┘   │
         ▼              ▼            ▼        ▼ SharedText only
 ┌──────────────────────────────────────┐  ┌──────────────────────────────┐
 │ Store (Core Data container)          │  │ Models                       │
 │  Local config: never synced,         │  │  SystemLanguageModel         │
 │   excluded from backup               │  │  (default, on-device)        │
 │   raw audio, original text, names,   │  │  OpenAICompatibleModel +     │
 │   placeholder list, device settings  │  │  Executor: policy check,     │
 │  Cloud config: private + shared      │  │  only network path to a model│
 │   iCloud stores (anonymized only)    │  │                              │
 └──────────────────┬───────────────────┘  └──────────────┬───────────────┘
                    │ Apple mirroring                     │ HTTPS, only if
                    ▼                                     ▼ policy allows
                 iCloud (CKShare per project)       Coder's chosen server
```

### Trust model and roles

*   **Owner.** Creates the project, sets the model policy level, and invites or
    removes participants. In an unshared project, the owner is the only
    participant.
*   **Participant (coder).** Any participant can import and publish transcripts
    and becomes the uploader of the transcripts they publish. Any participant
    can code, edit transcript text, add notes, merge or redefine codes, decide
    review items, and resolve disagreements.
*   **Trust.** Participants are trusted with confirmed anonymized text: they can
    read and copy it. Raw data is never synced or sent by Glade. The model
    policy prevents an unmodified Glade app from sending text to an outside
    model by accident. It does not stop a participant who modifies the app,
    because that participant already holds the text. Each coder's outside-model
    endpoint lives on their own device, so a change to a shared record cannot
    redirect where any other coder's text is sent.

### Data flow: from audio to shared transcript

0.  **First launch.** Glade asks macOS to install the speech-recognition files
    for the chosen language and the `NLContextualEmbedding` files. Import is
    disabled until they are installed. The screen says "Downloading language
    files from Apple (no interview data is sent)."
1.  **Import (local only).** The audio file is copied into the app container's
    raw-media folder and recorded as a `RawMedia` entity in the local store.
    Text transcripts can be imported instead (Phase 1; see item 32).
2.  **Transcription.** SpeechAnalyzer with SpeechTranscriber produces words
    with time ranges.
3.  **Speaker separation.** FluidAudio's offline diarizer, using models bundled
    with the app and never downloading, produces speaker segments with time
    ranges.
4.  **Alignment.** Each word goes to the speaker segment containing the word's
    midpoint time. A word whose midpoint is in no segment goes to the nearest
    segment. A word in overlapping segments goes to the segment with the larger
    overlap; ties go to the earlier segment. Consecutive words from one speaker
    form a speaker turn. The result is stored as a `RawTranscript` (local
    only).
5.  **Cleanup.** The uploader labels the interviewer, plays any turn's audio by
    seeking to its start time, fixes text, and can move a word to the previous
    or next turn.
6.  **Anonymization.** Three detectors run on each turn:
    *   Apple's NaturalLanguage name tagger (people, places, organizations).
    *   Pattern rules (email addresses, phone numbers, URLs, dates, ages, runs
        of 6 or more digits).
    *   One structured on-device model call per turn asking for indirect
        identifiers (job titles, specific places, unique events, named
        relationships), instructed to flag when unsure. A refusal or error
        marks the turn "not checked."

    Overlapping flags are combined into one span; its category is the first of
    person, place, organization, other that any detector gave. Each flagged
    span is replaced by a placeholder numbered per category per transcript in
    order of first appearance (`[PERSON_1]`, `[PLACE_2]`); the same original
    text always gets the same placeholder. The original speaker labels are added
    to the placeholder list as `person` entries. The list is stored in the
    local store.
7.  **Confirmation.** The review screen moves through three states: unreviewed,
    reviewing, confirmed. The uploader sees flagged spans with categories,
    "not checked" turns, and the full anonymized text; can remove, add, or
    edit flags; and must open and acknowledge every "not checked" turn before
    Confirm is enabled.
8.  **Publish.** `Publisher` searches the anonymized text and generated speaker
    labels for every original text in the placeholder list (case-insensitive).
    Any match blocks confirmation and is shown. Otherwise it creates
    `Transcript` and `SpeakerTurn` records in the project's cloud store with
    the anonymized text and generated speaker labels ("Interviewer",
    "Participant 1", "Participant 2", numbered by first appearance), records
    who confirmed and when, and links the local raw records to the transcript
    by ID. Glade opens no network connection carrying project data before this
    step.

### Data model

The model is defined in Swift code (`GladeModel.swift`), not a `.xcdatamodeld`
file, so `swift test` can build it. Core Data cannot hold relationships between
entities in different stores, so local records point to cloud records by a
stored UUID, not a relationship.

**Attribute types and defaults.** UUID for every `id` and every `…ID`
attribute; String with default `""` for text; Integer 64 with default `0` for
offsets, indexes, and revisions; Double with default `0` for times; Date for
timestamps (default: insertion time); String for enums, defaulting to the first
listed value; Binary for JSON payloads. Every attribute is optional or has a
default, as CloudKit mirroring requires.

**Cloud configuration** (mirrored to iCloud; the owner's private store holds
projects they created, and the shared store holds projects shared with them):

| Entity | Attributes | Relationships (inverse) |
| --- | --- | --- |
| `Project` | id, name, modelPolicy (`onDeviceOnly`, `codebookOnly`, `outsideModelAllowed`) | transcripts (project), codes (project), changes (project), resolutions (project), removals (project) |
| `Transcript` | id, title, confirmedAt, confirmedByCoderID | project (transcripts), turns (transcript) |
| `SpeakerTurn` | id, index, speakerRole (`interviewer`, `interviewee`, `other`), speakerLabel (generated), startTime, endTime, text, textRevision | transcript (turns), codings (turn), notes (turn) |
| `Code` | id, name, definition, definitionRevision, createdByCoderID, mergedIntoCodeID | project (codes), codings (code) |
| `Coding` | id, coderID (creator), lastEditedByCoderID, lastEditedAt, startOffset, endOffset, quotedText, seenRevision, createdAt, needsReanchor | turn (codings), code (codings), suggestions (coding) |
| `Note` | id, startOffset, endOffset, quotedText, body, authorCoderID, lastEditedByCoderID, createdAt, lastEditedAt, needsReanchor | turn (notes) |
| `CodebookChange` | id, kind (`merge`, `redefine`), codeID, revision, authorCoderID, createdAt, oldDefinition, newDefinition, undoPayload (JSON), undone | project (changes) |
| `Proposal` (assistant suggestion) | id, verdict (`stillFits`, `noLongerFits`, `modelDeclined`), suggestedCodeID, reason, forRevision, createdByCoderID, createdAt | coding (suggestions) |
| `DisagreementResolution` (log) | id, turnID, agreedCodeIDs (JSON), coderIDs (JSON), resolvedByCoderID, resolvedAt, note | project (resolutions) |
| `CodingRemoval` | id, codingID, codeID, turnID, startOffset, endOffset, creatorCoderID, removedByCoderID, removedAt | project (removals) |

**Delete rules.** Cascade from `Project` to every child, from `Transcript` to
`SpeakerTurn`, from `SpeakerTurn` to `Coding` and `Note`, and from `Coding` to
`Proposal`. Nullify from `Code` to `Coding` (a merge remaps codings before a
code could be deleted). CloudKit mirroring does not allow the "Deny" rule.

**Encrypted fields.** `SpeakerTurn.text`, `Note.body`, `Coding.quotedText`,
and `Proposal.reason` are stored as encrypted CloudKit fields
(`allowsCloudEncryption`), with keys held in the user's iCloud Keychain. Check
S4 confirms this works for shared records on OS 27.

**Local configuration** (never attached to iCloud; the store file is excluded
from backup):

| Entity | Attributes |
| --- | --- |
| `RawMedia` | id, transcriptID, relativePath (within the app container's raw-media folder), duration |
| `RawTranscript` | id, transcriptID, turnsJSON (original text, times, original speaker labels) |
| `PlaceholderEntry` | id, transcriptID, placeholder, category, originalText |
| `AgentRunLog` | id, codeID, revision, model, startedAt, endedAt, itemsAnnotated, stopReason |
| `DeviceSettings` | id, outsideModelBaseURL, outsideModelName, supportsGuidedGeneration, capabilitiesTestedAt, viewMode (`individual`, `all`), localCoderID |

**CloudKit mirroring rules** (from Apple's documented requirements; check S4 for
OS 27): no uniqueness constraints; every attribute optional or defaulted; every
relationship optional with an inverse; no "Deny" delete rule; once the schema
is deployed to production, entities and attributes can only be added.

**Coder identity.** A coder ID is the CloudKit user record name of the signed-in
account, fetched once and cached; coding actions wait until it is available.
With no iCloud account, Glade works unshared and uses `DeviceSettings.localCoderID`.
If the user signs out, sharing pauses and the project stays readable on the
device. Display names come from the project's `CKShare` participants.

### Excerpt anchoring and transcript edits

A coding or note stores its speaker turn, a start and end offset in UTF-16 code
units within that turn's text, and `quotedText`, a copy of the covered words.

`TurnEditService` is the only code that saves `SpeakerTurn.text`. On every edit
it finds the changed range by comparing the longest common prefix and suffix of
the old and new text, then, in the same save, updates every coding and note on
the turn:

*   Edit entirely before the excerpt: shift both offsets by the length change.
*   Edit entirely inside the excerpt: move the end offset by the length change.
*   Edit entirely after the excerpt: no change.
*   Edit crossing an excerpt boundary: the excerpt grows to include the edited
    text.
*   Insertion exactly at an excerpt's start goes before it; insertion exactly
    at its end goes after it.

`quotedText` is then refreshed. When a turn, coding, or note arrives from
iCloud and the text at the stored offsets no longer equals `quotedText` (for
example, another coder coded the old text while this edit was in flight), Glade
searches the turn for `quotedText`. If it finds exactly one match, it moves the
offsets there. Otherwise it sets `needsReanchor`, and the item appears in the
**Needs attention** list in the Notices tab for its creator, with a "place
again" action to select the new range.

Two coders editing the same turn's text at the same time: Apple's mirroring
keeps one version and the other edit is lost without notice (TD1).

### Notes

A `Note` is anchored like a coding and moves by the same rules. A note
belongs to its excerpt (turn and range), not to a coding, so removing codings
never removes notes. Notes appear as margin markers in the transcript and in a
Notes tab, filterable by code (codings on the same excerpt) and by author. No
model request is ever built from note text (see Models).

### Sharing and collaboration

*   **Sharing a project.** The owner shares the `Project` object with
    `NSPersistentCloudKitContainer`'s share call, which moves the project and
    everything related to it into a shared iCloud zone. Shares are
    invitation-only, with read-write permission for participants. Invitations go
    out through the macOS share sheet. A participant accepts and the project
    appears in their shared store. Creating a project syncs only its name and
    policy level; no transcript data exists in iCloud until a transcript is
    confirmed.
*   **New records go to the right store.** Every insert goes through
    `StoreAssignment`, which assigns the record to the store holding its
    project. In debug builds and tests it asserts the store matches the
    entity's configuration.
*   **View toggle.** `DeviceSettings.viewMode`, default `individual`, filters
    displayed codings and notes by creator.
*   **Editing permissions.** Any coder can edit or remove any coding. Each edit
    sets `lastEditedByCoderID` and `lastEditedAt`. Removing another coder's
    coding writes a `CodingRemoval` record (ids and offsets, no text) so the
    creator can see it. Core Data sharing grants write access per share, not
    per record (see Trust model and roles).
*   **Notices.** Each coder's Notices tab lists: their codings currently in the
    review queue for a change made by someone else; `CodingRemoval` records for
    their codings; their codings edited by someone else since they last opened
    the tab; and the Needs attention list.
*   **Disagreement view.** For each speaker turn, for each pair of coders,
    Glade finds every overlap between one coder's excerpts and the other's. If
    the two coders' sets of codes on that overlap differ, it is a disagreement.
    Resolving one sets every involved coder's codes on the overlapping text to
    the agreed set: codings for codes not agreed are removed (with
    `CodingRemoval` records), and agreed codes a coder lacks are added as new
    codings owned by that coder. A `DisagreementResolution` log entry records
    the turn, agreed codes, coders, resolver, and time. Because the codings
    change, a resolved disagreement no longer appears.

### Codebook changes

*   **Merge.** In one save: every coding of a source code is relabeled to the
    target code; if the same coder already has the target code on the same
    turn and range, the duplicate is deleted instead; each source code gets
    `mergedIntoCodeID`. The `CodebookChange` stores the undo payload:
    `{"relabeled":[{"codingID","fromCodeID"}],"deleted":[{"codingID","turnID","codeID","coderID","startOffset","endOffset","quotedText","createdAt"}]}`.
    A merge is refused if the target is a source, or if the target was itself
    merged (directly or through a chain) into a source.
*   **Merge undo.** Restores the codings in the payload as they were at merge
    time, and clears `mergedIntoCodeID` on the source codes. Refused, with an
    explanation, if any relabeled coding has since been edited or removed, or
    if any deleted coding's turn has since been edited.
*   **Late codings of merged codes.** When a coding referring to a merged code
    arrives from iCloud, `MergedCodeRemapper` relabels it to the end of the
    `mergedIntoCodeID` chain (at most 50 links).
*   **Redefinition.** Saving a new definition increments `definitionRevision`
    and writes a `CodebookChange` (`redefine`) with old and new text and the new
    revision. A coding is in the review queue when its `seenRevision` is lower
    than its code's `definitionRevision`. The queue is this query; no device
    writes queue records. A new coding starts with `seenRevision` equal to the
    code's `definitionRevision` as known on that device, so a coding made
    offline under an old definition enters the queue when the new definition
    arrives. Deciding an item (keep, change, remove) sets `seenRevision` to the
    current revision and deletes the item's `Proposal` reason text. "Clarification
    only" saves the wording without incrementing the revision.
*   **Who reviews.** A group's items are listed first in the review queue of the
    coder who made the latest change to that code; any participant can decide
    any item. Each item shows the definition at the coding's `seenRevision` and
    the current definition.

### Assistant: redefinition suggestions (TD5)

"Ask assistant" on a group runs a fixed pipeline on the reviewer's device. For
each queued coding in the group that has no suggestion for the current
revision, in order, it makes one structured model call whose input is built
only from `SharedText` values: the old and new definitions, the coding's text,
the previous and next speaker turns, and the 12-code shortlist (names and
definitions). The output type is:

```text
RedefinitionVerdict {
  verdict: stillFits | noLongerFits
  suggestedCodeID: optional, must be one of the 12 shortlisted code IDs
  reason: string, at most 200 characters
}
```

The result is saved as a `Proposal` for that coding and revision. A reply that
fails validation (unknown code ID, reason too long) is retried once, then
recorded as `modelDeclined`. A `refusal` or `guardrailViolation` error is
recorded as `modelDeclined`. Other errors stop the run; items not reached keep
no suggestion and stay in the queue. Each run writes an `AgentRunLog` (local)
with the number of items annotated and why it stopped. A run can be cancelled
from the review panel.

The instructions for this call are written in Phase 1 and must: state the two
definitions' difference as the question; forbid suggesting codes outside the
shortlist; ask for a reason that quotes no more than 10 words of the excerpt;
and allow "still fits" when unsure. They are checked against the fixture
project before Phase 1 exits.

### Assistant: code suggestions (TD4)

When a coder asks for suggestions on a selection, the selection is embedded,
the 12 nearest non-merged codes by cosine similarity are shortlisted, and one
structured model call returns:

```text
CodeSuggestions { items: up to 3 × { codeID: one of the 12, reason: at most 120 characters } }
```

A failed request shows an error in the suggestion popover and creates nothing.

**Embeddings.** Vectors are computed with `NLContextualEmbedding` (mean of its
token vectors), unless check S3 selects a bundled Core ML model. A code's vector
is the mean of its definition's vector and the vectors of its 10 most recently
created codings. Code vectors are computed in memory at launch and recomputed
for a code when its definition or codings change, including changes arriving
from iCloud. Nothing is stored. At the Overview limits (5,000 codings, 300
codes), comparing a selection against every code vector directly is fast
enough; no index is used.

### Models and the outside-model executor (TD2, G5)

*   **On-device.** `SystemLanguageModel` is the default for all assistant work
    and the only model used for identifier detection (which sees raw text).
*   **Without Apple Intelligence.** On a device without Apple Intelligence
    available: code suggestions and "Ask assistant" are hidden; the anonymizer
    runs the name tagger and pattern rules only and marks every turn "not
    checked"; import, coding, merging, the review queue, notes, and sync work
    normally.
*   **`SharedText` (module `GladeShared`).** A value type with a label
    (`codebook` or `transcript`) and no public initializer. Its only public
    creators take synced entities: `SharedText.turn(SpeakerTurn)` →
    `transcript`; `SharedText.code(Code)` → `codebook`. No creator accepts a
    `String`, a `Note`, or any local entity. Raw text can reach a model only
    after `Publisher` has written it into a `SpeakerTurn`.
*   **Request building.** Assistant code builds every outside request from
    `SharedText` values and passes the highest label in the request
    (`transcript` outranks `codebook`) in the model's configuration.
*   **Outside model.** Each coder configures at most one outside model on their
    own device (`DeviceSettings`: base URL and model name; API key in the
    Keychain under service `glade.outside-model`, marked this-device-only and
    not synchronizable). `OpenAICompatibleModel` conforms to `LanguageModel`.
    Its executor is the only code in Glade that opens a network connection to
    a model. Before each request it re-reads the project policy and refuses
    unless the policy allows the request's label: `onDeviceOnly` allows
    nothing, `codebookOnly` allows `codebook`, `outsideModelAllowed` allows
    both. It maps Apple's request to the chat completions format, passes the
    output type as JSON Schema, checks the reply against the schema, and
    retries once. Transport: 60-second timeout; one retry on HTTP 429 or 5xx
    after the `Retry-After` interval or 2 seconds; 401/403 map to an
    authentication error, 429 to `rateLimited`, timeouts to `timeout`, and a 400
    reply that mentions context length to `contextSizeExceeded`. HTTPS is
    required except for `localhost`.
*   **Capabilities.** The settings screen's "Test" button sends one structured
    request and stores `supportsGuidedGeneration` in `DeviceSettings`. Until a
    test succeeds, Glade uses the on-device model for that coder.
*   **Choosing a model.** `ModelProvider` returns the outside model only when
    the policy allows every label the task sends (both current tasks send
    `transcript`, so this means `outsideModelAllowed`), the coder has
    configured one, and it supports guided generation. Otherwise it returns
    `SystemLanguageModel`.
*   **Hosted providers.** The settings screen states that a hosted provider may
    keep the text it receives under its own terms.
*   **Apple Private Cloud Compute** runs Apple's model on Apple servers and
    would count as an outside model. Glade does not use it.

### Command-line harness

`glade-harness`, built from the same package, has three commands:

1.  **`replay`**: load a fixture project, apply a scripted merge or
    redefinition, run the assistant pipeline on the resulting group with the
    on-device model, an outside server, or the mock model, and report items
    queued, items annotated, `modelDeclined` count, and time taken.
2.  **`leak-test`**: run the anonymizer on the planted-identifier fixture and
    report, per detector, which planted identifiers were missed. It reports and
    does not fail; no recall threshold is required.
3.  **`perf`**: time each performance target in Non-Functional Requirements on
    the fixture project and exit with failure if any is missed.

The mock model returns scripted replies and simulates refusal,
`guardrailViolation`, timeout, and context overflow, so the harness and unit
tests run on machines without Apple Intelligence.

## Alternatives Considered

Source tags: **(brainstorm)** means decided during ideation;
**(drafting)** means decided while writing this document;
**(review)** means decided while resolving the design review of this
document; **(reviewer option)** means proposed by a reviewer during ideation.
Study-design alternatives are left to the separate evaluation document.

### A. Storage and sync

#### Alt-A1: SwiftData with built-in iCloud sync (drafting)

*   **Pros**: Least code; current Swift style.
*   **Cons**: Sync is opaque. Through the 2025 releases, SwiftData synced only
    to each user's private iCloud database (check S4 for OS 27).
*   **Reason for Rejection**: It could not share data between iCloud accounts,
    so it cannot support multiple coders.

#### Alt-A2: GRDB with Point-Free's sqlite-data (drafting)

*   **Pros**: One explicit list of synced tables, testable in a unit test;
    field-by-field "last edit wins" merging; SQL that can be inspected.
*   **Cons**: Shared records must form a chain with exactly one foreign key per
    table; no uniqueness constraints; conflict handling cannot be changed.
*   **Reason for Rejection**: Its sharing rule would force code links into
    columns the database does not check, and it puts a third-party library on
    the sync path.

#### Alt-A3: Glade's own database with CKSyncEngine written directly (drafting)

*   **Pros**: Glade decides exactly what is sent, so iCloud sync could go through
    a send-time check; custom conflict handling, including showing a coder a
    lost edit.
*   **Cons**: The most code to write and test: record mapping, conflicts,
    sharing setup, account changes, deleted zones.
*   **Reason for Rejection**: Core Data's sharing container gives cross-account
    sharing that Apple maintains, with natural relationships between entities.
    The cost is that G5 enforces iCloud privacy through storage layout.

#### Alt-A4: Exchange project files instead of syncing (brainstorm)

*   **Pros**: No iCloud; data moves only when a person sends it.
*   **Cons**: Repeats the export-and-meet workflow the team uses today.
*   **Reason for Rejection**: The team needs to code together without
    exchanging files.

#### Alt-A5: Sync codebook and codings only; move transcripts through IRB-approved storage (reviewer option)

*   **Pros**: Transcript text never enters iCloud.
*   **Cons**: Each transcript reaches each coder through a second channel and is
    matched by content hash.
*   **Reason for Rejection**: Syncing confirmed anonymized transcripts, behind
    the IRB gate, removes the second channel.

#### Alt-A6: Encrypt synced content with a project key shared outside iCloud (reviewer option)

*   **Pros**: iCloud stores only scrambled bytes.
*   **Cons**: Distributing and recovering the key becomes the hard problem.
*   **Reason for Rejection**: CloudKit encrypted fields (see Data model) give
    the same protection for the text fields with keys managed by iCloud
    Keychain.

### B. Privacy boundary

#### Alt-B1: Sync raw transcripts and audio (brainstorm, original concept)

*   **Pros**: Every coder gets audio and full text.
*   **Cons**: Puts IRB-protected data, including voices, in personal iCloud.
*   **Reason for Rejection**: Replaced by syncing only confirmed anonymized text.

#### Alt-B2: Automatic de-identification on every outside model call (brainstorm, original concept)

*   **Pros**: No step for the uploader.
*   **Cons**: Detectors miss indirect identifiers while reporting high
    confidence, so "keep uncertain excerpts local" never triggers for them.
*   **Reason for Rejection**: Replaced by one anonymization at import with the
    uploader's confirmation.

#### Alt-B3: Sync automatically once the detectors finish (brainstorm)

*   **Pros**: Faster import.
*   **Cons**: Same weakness as Alt-B2.
*   **Reason for Rejection**: The uploader must confirm before anything syncs.

#### Alt-B4: Full read-through review at upload (brainstorm)

*   **Pros**: A person reads every line, the strongest check against indirect
    identifiers.
*   **Cons**: Slow for long interviews.
*   **Reason for Rejection**: Judged too slow for long interviews; flagged
    spans, acknowledged "not checked" turns, and the publish-time check are
    used instead.

#### Alt-B5: Check every edit for identifiers, or allow only the uploader to edit (brainstorm)

*   **Pros**: Keeps identifiers out of text edited after upload.
*   **Cons**: Adds a step to every correction, or blocks other coders from
    fixing errors.
*   **Reason for Rejection**: The team wants any coder to fix errors directly;
    later edits are the researcher's responsibility (see Risks & Mitigations).

#### Alt-B6: Two model policy levels, without `codebookOnly` (drafting)

*   **Pros**: Simpler; no current feature uses `codebookOnly`.
*   **Cons**: Does not match IRB protocols that distinguish codebook text from
    interview excerpts.
*   **Reason for Rejection**: Three levels are kept to match that IRB
    distinction.

#### Alt-B7: Allow only same-device or local-network model servers (reviewer option)

*   **Pros**: No text leaves the lab network.
*   **Cons**: Rules out hosted APIs.
*   **Reason for Rejection**: The project policy decides whether any outside
    model is allowed; the server's location is the coder's choice.

#### Alt-B8: One outside-model endpoint per project, stored on the shared record (drafting)

*   **Pros**: Every coder uses the same outside model.
*   **Cons**: Any participant with write access could change where every
    coder's text is sent; collaborators without the API key are stuck.
*   **Reason for Rejection** (review): Endpoints are per device, so a shared
    record cannot redirect anyone's data.

#### Alt-B9: A redaction tool for identifiers found after publishing (review)

*   **Pros**: Lets a team remove an identifier everywhere it was copied.
*   **Cons**: Must find every copy across records and devices.
*   **Reason for Rejection**: Glade keeps few copies instead: no stored
    embeddings, no text in `CodingRemoval`, suggestion reasons deleted once
    decided.

#### Alt-B10: Check every save to the synced store for identifiers (review)

*   **Pros**: Catches a wrong save at run time.
*   **Cons**: Runs on every save on every device.
*   **Reason for Rejection**: Raw text becomes synced text only at publish, so
    the publish-time check covers it.

### C. Collaboration model

#### Alt-C1: Independent coding with blind-until-submit, logged view switches, or hidden per-coder layers (brainstorm)

*   **Pros**: Keeps coders independent, so agreement statistics mean something.
*   **Cons**: Slows collaboration; needs storage-level hiding to be real.
*   **Reason for Rejection**: The team wants to see each other's codings while
    coding, so coding is collaborative, not blind.

#### Alt-C2: Separate reconciliation pass with agreement statistics (brainstorm)

*   **Pros**: Familiar to researchers who report Cohen's kappa.
*   **Cons**: Misleading when coders can see each other's work.
*   **Reason for Rejection**: Replaced by the disagreement view.

#### Alt-C3: Separate codebook per coder, reconciled later (brainstorm)

*   **Pros**: Each coder's interpretation stays distinct.
*   **Cons**: Aligning codebooks is extra work.
*   **Reason for Rejection**: Codes created by any coder should be available to
    all coders on all transcripts.

#### Alt-C4: Uploader codes on the original text while others code on the anonymized copy (brainstorm)

*   **Pros**: The uploader sees real names while coding.
*   **Cons**: Every excerpt must be mapped between two texts.
*   **Reason for Rejection**: Everyone codes on the anonymized text.

#### Alt-C5: Whole speaker turn as the smallest excerpt (brainstorm)

*   **Pros**: No character positions to keep up to date.
*   **Cons**: Cannot code part of a long answer.
*   **Reason for Rejection**: Coders need to code part of a turn. The turn
    remains the unit for synced records and the disagreement view.

#### Alt-C6: Store a resolution as an anchored range that hides the disagreement (drafting)

*   **Pros**: Leaves codings unchanged.
*   **Cons**: The range must be re-anchored on every edit, and a stale range
    hides the wrong text.
*   **Reason for Rejection** (review): Resolving applies the agreed codes to the
    codings, so the resolution is only a log entry.

### D. Codebook changes and the assistant

#### Alt-D1: Apply codebook changes automatically, with undo (brainstorm)

*   **Pros**: Fewest steps.
*   **Cons**: Takes the researcher out of the decision.
*   **Reason for Rejection**: Redefinitions go to the review queue. Merges, a
    pure relabel the user asked for, apply directly with undo.

#### Alt-D2: Code splitting with queued reassignment proposals (brainstorm)

*   **Pros**: The operation where suggestions would save the most re-reading.
*   **Cons**: More interface and model work.
*   **Reason for Rejection**: Matches the merge-only workflow the team already
    uses in ATLAS.ti. It may return later; see Open Questions.

#### Alt-D3: Assistant re-checks automatically after every definition change (drafting)

*   **Pros**: No step to start the check.
*   **Cons**: Coverage depended on the model; codings it did not reach kept
    their codes with no sign they were never reviewed. Model work ran whether
    or not the researcher wanted it.
*   **Reason for Rejection**: Replaced by the review queue, computed by query,
    with the assistant run on request.

#### Alt-D4: Tool-calling agent loop over the review queue (drafting)

*   **Pros**: The model can choose to read more context; new tasks can be added
    by adding tools.
*   **Cons**: Tool results accumulate in the session and can fill the on-device
    model's context after a few items; outside servers must support tool
    calling; tool outputs enter the request outside the request builder.
*   **Reason for Rejection** (review): Coverage now comes from the queue, so a
    loop adds context pressure and tool-calling requirements without improving
    coverage. Replaced by the fixed per-item pipeline.

#### Alt-D5: Agent loop with a coverage guard (drafting)

*   **Pros**: Keeps the agent while guaranteeing every item gets a result.
*   **Cons**: More orchestration code around the loop.
*   **Reason for Rejection**: Superseded by the query-based queue.

#### Alt-D6: Whole codebook in the prompt, or a word-overlap shortlist (drafting)

*   **Pros**: Nothing extra to compute.
*   **Cons**: The whole codebook stops fitting once it exceeds the on-device
    prompt budget (roughly 50 to 80 short codes at a 4,096-token window; check
    S4); word overlap misses codes that share meaning but not words.
*   **Reason for Rejection**: On-device embeddings chosen.

#### Alt-D7: Write a review record for every affected coding when a definition is saved (drafting)

*   **Pros**: The queue is a simple list of records.
*   **Cons**: Every device that receives the change by sync writes its own
    records, CloudKit cannot prevent the duplicates, and codings made offline
    under the old definition are missed.
*   **Reason for Rejection** (review): The queue is computed from
    `seenRevision`, so no device writes queue records.

#### Alt-D8: Store embedding vectors and refresh them on every sync change (drafting)

*   **Pros**: No recomputation at launch.
*   **Cons**: Another stored copy of excerpt meaning; refresh logic on every
    sync event.
*   **Reason for Rejection** (review): At the Overview limits, computing code
    vectors in memory is fast enough.

### E. Model layer

#### Alt-E1: Glade-defined interface with separate on-device and HTTP backends (drafting)

*   **Pros**: Does not depend on Apple's new provider protocol for outside
    models; might allow macOS 26.
*   **Cons**: Two code paths for prompts, output checking, and errors.
*   **Reason for Rejection**: One code path for on-device and outside models.
    This remains the fallback if check S4 finds the provider protocol
    unusable.

#### Alt-E2: Community package such as AnyLanguageModel (drafting)

*   **Pros**: Least code for outside servers.
*   **Cons**: Third-party code on the path that sends data off the device.
*   **Reason for Rejection**: No third-party code on the path that sends data
    off the device.

#### Alt-E3: Apple Private Cloud Compute model (drafting)

*   **Pros**: Apple's larger model with Apple's privacy design.
*   **Cons**: Data leaves the device.
*   **Reason for Rejection**: It would count as an outside model; not used.

### F. Speech

#### Alt-F1: Import pre-cleaned transcripts only (brainstorm)

*   **Pros**: Removes the whole speech pipeline.
*   **Cons**: Leaves transcript preparation, a large share of the work, in other
    tools.
*   **Reason for Rejection**: Transcription and speaker separation are in scope.
    Plain-text import is still offered (Phase 1).

#### Alt-F2: FluidAudio for both transcription and speaker separation (drafting)

*   **Pros**: One library and one timing source.
*   **Cons**: Hundreds of MB bundled; a 0.x third-party SDK for all of import.
*   **Reason for Rejection**: Apple's SpeechAnalyzer adds no app size and is
    maintained by Apple.

#### Alt-F3: Interviewer voice match instead of general speaker separation (drafting)

*   **Pros**: Lightest option.
*   **Cons**: Works only for two-person interviews.
*   **Reason for Rejection**: Focus groups and multi-participant interviews need
    general speaker separation.

### G. Scope

#### Alt-G1: Prototype the assistant as a script over QualCoder's database (reviewer option)

*   **Pros**: Tests whether suggestions help, in days, before building an app.
*   **Cons**: Does not test the native app or collaboration.
*   **Reason for Rejection**: The course project's deliverable is the app.

#### Alt-G2: Mac only for the course project (reviewer option)

*   **Pros**: Halves interface work.
*   **Cons**: No iPad.
*   **Reason for Rejection**: Partly adopted: macOS first (Phases 0-3), iPadOS
    in Phase 4, from one package.

### H. Notes

#### Alt-H1: Private notes visible only to their author (drafting)

*   **Pros**: Coders can write freely without others seeing.
*   **Cons**: Hides reasoning from the team.
*   **Reason for Rejection**: Notes are part of the team's shared reasoning,
    like codings.

#### Alt-H2: Pass notes to the assistant as context (drafting)

*   **Pros**: Could improve suggestions.
*   **Cons**: Notes are written after the privacy check and may contain
    identifiers; sending them to a model would break G5.
*   **Reason for Rejection**: Notes are never sent to any model.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security and privacy.**
    *   Raw audio, original transcripts, original speaker labels, and
        placeholder lists exist only in the local configuration and the app
        container's raw-media folder. Both are excluded from device backup. A
        unit test fails if any local entity appears in a cloud configuration.
    *   Only `OpenAICompatibleExecutor` opens network connections to a model.
        A test scans the package's source files and fails if `URLSession`,
        `URLRequest`, or `NWConnection` appears outside `GladeModels`.
    *   No model request can be built from note text or local entities
        (`SharedText` has no creator for them).
    *   API keys live in this device's Keychain, marked this-device-only and not
        synchronizable.
    *   Logging uses `os.Logger` with every interpolated value marked
        `.private`. No transcript, excerpt, note, code name, or definition text
        is logged. No third-party analytics or crash reporting.
    *   Shares are invitation-only. Plain HTTP is allowed only to `localhost`.
    *   The app states, where coders edit shared text and notes, that edits
        after the first upload are not checked for identifiers.
*   **Performance.** Targets on an M1 Mac with 16 GB of memory using the
    on-device model, at the Overview limits. Each is timed by `glade-harness
    perf`.
    *   Code suggestions appear within 5 seconds of the request.
    *   A merge affecting 500 codings completes, including the save, within 2
        seconds.
    *   The review queue for a code with 500 codings appears within 1 second of
        saving the definition.
    *   All code vectors are computed within 60 seconds of launch, in the
        background.
    *   Import of a 60-minute interview (transcription, speaker separation,
        alignment) completes within 15 minutes.
    *   The main thread is never blocked for more than 100 ms during import or
        vector computation.
    *   An assistant run can be cancelled within 2 seconds.
*   **Rollout and rollback.**
    *   All development uses the CloudKit development environment. The schema is
        deployed to production once, after the Phase 2 exit check and the IRB
        gate. From then on, entities and attributes are only added.
    *   Merges are undone through the stored undo payload, within the limits in
        G10. A redefinition is reversed by editing the definition back; the old
        text stays in its `CodebookChange` record.
    *   Minimum OS: macOS 27 (Phases 0-3), iPadOS 27 (Phase 4).

--------------------------------------------------------------------------------

## Additional Resources

*   This document went through a brainstorm, an original concept, and six
    review rounds (scope, comprehension, design, implementation readiness)
    before implementation; those working drafts are not published.
*   Apple, *Bring an LLM provider to the Foundation Models framework*, WWDC26
    Session 339: <https://developer.apple.com/videos/play/wwdc2026/339>.
*   Apple documentation: `NSPersistentCloudKitContainer` sharing; CloudKit
    schema requirements for Core Data; SpeechAnalyzer and SpeechTranscriber;
    `NLTagger`; `NLContextualEmbedding`.
*   FluidAudio (FluidInference), Apache 2.0:
    <https://github.com/FluidInference/FluidAudio>.
*   Prior work: ATLAS.ti; QualCoder; CollabCoder (Gao et al., CHI 2024); PaTAT
    (Gebreegziabher et al., CHI 2023); LLM-in-the-loop (Dai et al., 2023);
    Braun and Clarke (2006).

## Future Improvements

*   **Shared text formatting** (bold, italic, underline, strikethrough, lists),
    stored as ranges beside plain text so excerpts, models, and embeddings are
    unaffected. Deferred during review.
*   **Code splitting** with suggestions that sort each affected coding into the
    new codes (see Alt-D2).
*   **Near-duplicate code alerts** using the code vectors already computed for
    suggestions, proposing merges such as "AI trust" and "Trust in AI."
*   **A codebook-only assistant feature** (for example, help rewriting a
    definition), which would give `codebookOnly` a use.
*   **Theme grouping** of codes.
*   **Export to REFI-QDA** (`.qdpx`), the exchange format ATLAS.ti and other
    tools read, for archiving and moving projects.
*   **Edit-time identifier check** for text and notes edited after the first
    upload.
*   **Showing a coder an edit that iCloud discarded**, which would require
    moving off Apple's automatic mirroring (Alt-A3).

--------------------------------------------------------------------------------

## Implementation Notes (Phases 0–1, 2026-11-15)

Changes made to frozen interfaces while building, and known gaps. What the
platform checks found is under [Platform findings](#platform-findings); current
measurements are in [`results/`](results/2026-12-07-m4-max/summary.md).

**Interface changes (frozen as built):**

*   **Shortlist keys, not code IDs.** Model output types refer to shortlisted
    codes by short keys (`c1`…`c12`) shown in the prompt:
    `RedefinitionVerdict.suggestedCodeKey`, `CodeSuggestions.Item.codeKey`.
    GladeAssistant maps keys back to code IDs and rejects keys outside the
    shortlist. Small on-device models copy short keys reliably; UUIDs they do
    not.
*   **`IdentifierSpans` returns span text, not offsets.**
    `spans: [{text, category}]`; the detector locates every occurrence in the
    turn. Models count characters poorly.
*   **More `SharedText` creators, all from synced entities:** `codeName(Code)`,
    `definition(Code)`, `changeDefinition(CodebookChange, old:)`,
    `excerpt(Coding)`, `selection(in: SpeakerTurn, range:)`. Plus
    `SharedPrompt`, whose fixed text must be a `StaticString` literal, so
    dynamic text can enter a prompt only as `SharedText`.
*   **The redefinition prompt also includes the full turn containing the
    excerpt.** Coded sentences often state the action ("So I split the
    files…") while the reason (software vs. policy limit) is earlier in the
    same turn.
*   **On-device text fallback (`StructuredResponder`).** Check S2 found that
    guided generation is declined for benign prompts whose codebook text
    mentions AI. When the on-device model declines a guided request, Glade
    retries once as text generation and validates the reply against the same
    schema. See [Platform findings](#platform-findings).
*   **Fixture format** adds an optional `"changes"` array
    (`{id, kind, codeID, revision, oldDefinition, newDefinition, authorCoderID}`)
    so fixtures can carry codings behind the current revision with their old
    definitions.
*   **Coder IDs are Strings** (CloudKit user record names), not UUIDs.
*   **Confirmation is also blocked in `AnonymizationSession.confirm()`** when
    original text remains, in addition to the check in `Publisher`.
*   **Publish check uses whole-word matching** where the original text begins
    and ends with a letter or digit, so a name like "Ana" does not block on
    "analysis". The transcript title is also checked.
*   **Speaker names in text.** A `SpeakerNameDetector` flags the original
    speaker labels and their name parts in turn text, sharing the label's
    placeholder.
*   **Disagreement view and notices** were built in Phase 1 (logic only), as
    the sample project has two coders.

**Phase 3 (audio and outside models), 2026-11-15:**

*   **Speaker count at import.** The uploader picks the number of speakers
    (default 2; "Detect automatically" available). FluidAudio's automatic
    clustering merged two voices on the test recording.
*   **Alignment additions** (after the Data flow step 4 rules, which are kept):
    utterance smoothing — words are grouped at pauses ≥ 0.5 s and minority
    runs shorter than 3 s inside an utterance take the utterance's majority
    speaker; and best-of-3 speaker separation chosen by agreement with pauses.
*   **Cleanup adds "split turn after a sentence"** (scissors menu), needed when
    a short question is folded into the other speaker's turn.
*   **Speech locale reservation.** `Transcriber` calls
    `AssetInventory.reserve(locale:)` (no download) before checking status.
*   **Outside-model timeout is a device setting** (`DeviceSettings.outsideModelTimeout`,
    default 60 s), and the executor validates replies against the strict
    (all-required, nullable-optional) schema it sends.
*   **Codebook and Filter tabs** (macOS and iPadOS): a code's page lists every
    excerpt it covers; the Filter tab finds excerpts with any, or all, of
    several codes (`ExcerptQuery` in GladeCodebook).

**Known gaps and simplifications:**

*   Disagreements compare each coder's code set per exact excerpt range, and
    resolution applies the agreed set to each coder's whole excerpt. Nested
    excerpts by one coder can show a disagreement that is not real.
*   Merge undo detects "edited since" by comparing `lastEditedAt` to the merge
    time; a turn-text edit that only moves a relabeled coding's offsets does not
    block undo.
*   A `stillFits` reply carrying an unknown code key is accepted and the key
    ignored, rather than retried.
*   Phase 2 sharing (share sheet, two-account testing, encrypted fields on
    shared records) is not finished.

### Platform findings

What checks S1–S4 and the audio and anonymizer checks found, and how each
finding changed the design. The measurements themselves, with their
environment and raw data, are in [`results/`](results/2026-12-07-m4-max/summary.md)
and are regenerated by `scripts/reproduce.sh`.

*   **Outside servers (S1).** Servers that enforce JSON Schema strictly require
    every property in `required`, so the executor sends optional fields as
    nullable. It must then validate the reply against the schema it *sent*:
    validating against the original schema rejected a correct
    `"suggestedCodeKey": null`. The executor now drops nulls before decoding.
    Large local models that reason before answering need more than a minute per
    item, so the request timeout is a per-device setting. Two models on a local
    OpenAI-compatible server annotated all 16 queued items.
*   **On-device declines (S2).** Guided generation declined about 30% of the
    synthetic sensitive excerpts. It also declined *benign* prompts whenever
    the shortlist held a code definition that mentions AI ("AI trust", "Policy
    friction … rules about AI use"); removing those lines made the same prompt
    pass. `permissiveContentTransformations` did not change guided generation,
    but plain-text generation with that guardrail accepted the same prompt.
    This is why `StructuredResponder` retries a declined guided request once as
    text generation and validates the reply against the same schema.
*   **Embeddings (S3).** `NLContextualEmbedding` passes the 40-of-50 shortlist
    bar, but the fixture has only 20 codes, so a 12-code shortlist covers 60%
    of the codebook. Rerun on a real codebook of 100+ codes before relying on
    it. No Core ML model is bundled.
*   **Platform facts (S4).** `LanguageModel` and `LanguageModelExecutor` exist in
    `FoundationModels` (macOS 27) and were used as planned (TD2): an executor
    replies with `.response(action: .appendText(_:tokenCount:))`, and the session
    decodes its JSON into `@Generable` types. `GenerationSchema` is `Codable` and
    encodes to JSON Schema (with an `x-order` key, stripped before sending).
    Errors come as `LanguageModelError` (`guardrailViolation`, `refusal`,
    `contextSizeExceeded`, `timeout`, …). One redefinition prompt with a 12-code
    shortlist fits the on-device context. Not checked: Core Data sharing with
    `CKShare` and encrypted fields on shared records (needs two Apple
    Accounts), SpeechAnalyzer language coverage, SwiftData cross-account
    sharing.
*   **Speech files are reserved per app.** The en-US files were installed
    system-wide but reported `.supported`, not `.installed`, until the process
    called `AssetInventory.reserve(locale:)`, which downloads nothing.
    `Transcriber` reserves; only `AssetInstaller` may download.
*   **Speaker separation.** The macOS 27.3 Speech framework has none, so Glade
    uses FluidAudio. FluidAudio's `prepareModels()` and
    `OfflineDiarizerModels.load` download missing files; Glade never calls them.
    It loads the four bundled `.mlmodelc` files and the PLDA parameters itself
    (21.6 MB, CC-BY-4.0), so import cannot download. Segment boundaries are
    accurate; clustering is not. Without a speaker count, the two synthetic
    voices were clustered as one speaker. With `numSpeakers = 2`, FluidAudio
    re-clusters with k-means from an unseeded start, and 4 of 10 runs collapsed
    both voices into one. Glade therefore asks for the number of speakers at
    import, runs separation 3 times and keeps the run whose speaker changes
    best match pauses (`TurnAligner.pauseConsistency`), and relabels short
    (< 3 s) minority runs inside a pause-free utterance. The remaining errors
    sit on the diarizer's 2-second analysis-window edges, mid-sentence. The
    test recording uses text-to-speech voices; a benchmark on real meeting
    audio (such as the AMI corpus) has not been run.
*   **Anonymizer.** The name tagger and patterns find most direct identifiers
    but almost no indirect ones ("the only night nurse in that town"); the
    on-device model finds most of those. Without the model, imported turns are
    marked "not checked" so the uploader knows to read them.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

The plan is built by several AI coding agents working in parallel. Phase 0
fixes the shared interfaces so that agents in later phases build against them
without changing them. Any change to a frozen interface after Phase 0 requires
updating this document first.

### Build order

| Phase | Contents | Exit check |
| --- | --- | --- |
| 0 | Package and app skeleton; data model in code; persistence controller; `SharedText`; model provider interface with the mock model; output types; fixtures and fixture loader; harness skeleton; checks S1-S4 | `swift test` passes; S1-S4 results recorded (see Platform findings) |
| 1 | Text import; first-launch asset install; anonymizer, confirmation, and publish; coding workspace on one device; codebook (merge, undo, redefinition, review queue); notes; embeddings; assistant pipeline and suggestions on the on-device model; `replay`, `leak-test`, `perf` commands | On one Mac: CUJ 3 (one coder), CUJ 4, CUJ 5, CUJ 7 (one coder); `glade-harness replay` and `leak-test` run on the fixtures; suggestion, merge, and queue targets in `perf` pass; redefinition instructions checked against the fixture project |
| 2 | Project sharing; multi-coder editing; view toggle; disagreement view; notices; CloudKit schema deployed to production | On two Macs with two Apple Accounts: CUJ 2, CUJ 3 (two coders, including a late offline coding), CUJ 6, CUJ 7 (two coders); IRB gate met; schema deployed |
| 3 | Audio import (SpeechAnalyzer, FluidAudio, alignment, cleanup with playback); outside-model executor and device model settings | CUJ 1; import target in `perf` passes; executor unit tests pass against a local stub server |
| 4 | iPadOS target | CUJ 1-7 on iPad |

**IRB gate.** Before the Phase 2 exit and before the CloudKit schema is
deployed to production, the team's IRB has confirmed in writing that confirmed
anonymized transcripts may be stored in participants' personal iCloud accounts.
If not, Glade ships without sharing and Phase 2 stops.

**CloudKit schema procedure.** In development builds, a launch argument
(`-initializeCloudKitSchema`) calls `initializeCloudKitSchema()` after every
model change. After the Phase 2 exit and the IRB gate, the schema is deployed
from development to production in the CloudKit Console. After that, only
additive changes are allowed.

### Interfaces frozen at the end of Phase 0

1.  The data model in `GladeModel.swift` (entities, attributes, types, defaults,
    relationships, configurations, encrypted fields).
2.  `SharedText` and its creators.
3.  The `ModelProvider` interface, the output types (`RedefinitionVerdict`,
    `CodeSuggestions`, `IdentifierSpans`), and `MockLanguageModel`.
4.  The fixture JSON format (item 58) and `AgentRunLog` fields.

### Module dependencies

| Module | Depends on |
| --- | --- |
| `GladeStore` | (none) |
| `GladeShared` | `GladeStore` |
| `GladeModels` | `GladeShared` |
| `GladeAnonymize` | `GladeStore`, `GladeModels` (on-device detection only) |
| `GladeImport` | `GladeStore`, FluidAudio |
| `GladeCodebook` | `GladeStore` |
| `GladeEmbeddings` | `GladeStore` |
| `GladeAssistant` | `GladeShared`, `GladeModels`, `GladeCodebook`, `GladeEmbeddings` |
| `GladeCollab` | `GladeStore`, `GladeCodebook` |
| `GladeTestSupport` | `GladeModels`, `GladeStore` |
| `glade-harness`, app | all of the above |

`GladeAnonymize` and `GladeImport` do not depend on `GladeShared`, so the code
that handles raw text cannot create `SharedText`.

### Phase 0 checks

*   **S1. Outside servers.** Send one `RedefinitionVerdict` request with JSON
    Schema output to Ollama and to one hosted OpenAI-compatible API through a
    throwaway script. **Pass:** each reply validates against the schema.
    **Otherwise:** record which servers fail (see Platform findings); Glade treats
    them as not supporting guided generation and uses the on-device model.
*   **S2. Safety filter.** Run the on-device model on the 30 synthetic
    sensitive excerpts in `Fixtures/sensitive-excerpts.json` (health,
    self-harm, substance use, abuse) with `RedefinitionVerdict`. **Record** the
    refusal rate. **If above 20%:** add the rate to Risks & Mitigations; no
    fallback is built.
*   **S3. Embeddings.** Using 50 excerpts the team has already coded, check
    whether the correct code appears in the 12-code shortlist built with
    `NLContextualEmbedding`. **Pass:** at least 40 of 50. **Otherwise:** bundle
    a small Core ML sentence-embedding model (at most 130 MB) behind the same
    `EmbeddingProvider` protocol and repeat.
*   **S4. Platform facts on the OS 27 SDK.** Confirm: the on-device model's
    context window; the `LanguageModel` and `LanguageModelExecutor` signatures
    and error cases; Core Data sharing and the macOS share sheet for `CKShare`;
    CloudKit encrypted fields on shared records; SpeechAnalyzer support for the
    team's interview languages; SwiftData cross-account sharing (Alt-A1); how
    many codes fit in one on-device prompt (Alt-D6). **If the provider protocol
    differs:** adapt items 18-21. **If it is unusable:** switch to Alt-E1 (a
    Glade interface with an HTTP backend) behind the same `ModelProvider`.
    **If encrypted fields fail for shared records:** add the accepted risk to
    Risks & Mitigations.

### Target Files to Create/Modify

All paths are relative to the repository root (`glade/`). The phase in which
each file is built is shown in brackets.

#### Repository and package

##### 1. `Package.swift` (Create) [Phase 0]

*   **Type / Scope**: Swift package manifest for `GladeKit`.
*   **Proposed Changes**: Platforms macOS 27 and iOS 27. Library targets:
    `GladeStore`, `GladeShared`, `GladeModels`, `GladeAnonymize`, `GladeImport`,
    `GladeCodebook`, `GladeEmbeddings`, `GladeAssistant`, `GladeCollab`,
    `GladeTestSupport`, with dependencies as in Module dependencies.
    Executable target `glade-harness`. One test target per library. FluidAudio
    is pinned with `exact:` to the latest release at the start of Phase 3 and
    used only by `GladeImport`. swift-argument-parser 1.x is used only by
    `glade-harness`. Swift 6 language mode, strict concurrency, and
    `-warnings-as-errors` in `unsafeFlags` for debug builds.
*   **Why**: The app and the harness share all logic, and module boundaries
    keep raw-text code from creating `SharedText`.

##### 2. `Glade.xcodeproj` (Create) [Phase 0; iPad destination in Phase 4]

*   **Type / Scope**: Xcode project with the macOS app target `Glade`, depending
    on the local package. Bundle identifier `edu.<org>.glade`.
*   **Proposed Changes**: App Sandbox, iCloud with CloudKit (container
    `iCloud.edu.<org>.glade`), push notifications for remote change delivery,
    outgoing network connections, user-selected read-only file access.
*   **Why**: Required for Core Data iCloud mirroring and sharing, file import,
    and outside models.

##### 3. `Glade/Glade.entitlements` (Create) [Phase 0]

*   **Type / Scope**: Entitlements.
*   **Proposed Changes**: `com.apple.developer.icloud-container-identifiers`,
    `com.apple.developer.icloud-services` (CloudKit),
    `com.apple.developer.aps-environment` (the macOS key),
    `com.apple.security.app-sandbox`, `com.apple.security.network.client`,
    `com.apple.security.files.user-selected.read-only`.
*   **Why**: Matches the capabilities in item 2.

##### 4. `Glade/Info.plist` (Create) [Phase 0]

*   **Type / Scope**: App configuration.
*   **Proposed Changes**: Speech recognition usage text ("Glade transcribes
    interviews on this Mac"); `CKSharingSupported` set to true;
    `NSAppTransportSecurity` with `NSAllowsLocalNetworking` true and no other
    exceptions.
*   **Why**: Speech permission, share acceptance, and plain HTTP to `localhost`
    only.

##### 5. `README.md` (Create) [Phase 0]

*   **Type / Scope**: Documentation.
*   **Proposed Changes**: What Glade is; build requirements (Xcode for OS 27;
    an Apple Intelligence-capable Mac for on-device model tests); how to run the
    app, `swift test`, the harness, and `scripts/coverage.sh`; pinned
    dependency versions; the privacy boundary in three sentences.
*   **Why**: Entry point for coding agents and collaborators.

##### 6. Original concept document (Modify) [Phase 0]

*   **Type / Scope**: Documentation (not published).
*   **Proposed Changes**: Add a first line stating the document is superseded by
    this design document.
*   **Why**: Agents could otherwise build rejected features from the original
    writeup.

##### 7. Check results (Create) [Phase 0]

*   **Type / Scope**: Documentation.
*   **Proposed Changes**: Results of checks S1-S4 with dates and OS build
    numbers. (Now the Platform findings section of this document, with
    measurements in `results/`.)
*   **Why**: Records the platform facts this design depends on.

##### 8. `scripts/coverage.sh` (Create) [Phase 0]

*   **Type / Scope**: Script.
*   **Proposed Changes**: Runs `swift test --enable-code-coverage`, then
    `llvm-cov report` on the test binary, and fails if line coverage of
    `GladeStore`, `GladeShared`, `GladeModels`, `GladeAnonymize`, or
    `GladeCodebook` is below 80%.
*   **Why**: Enforces the coverage target in the Verification Plan.

##### 9. `Resources/Licenses.md` (Create) [Phase 3]

*   **Type / Scope**: Documentation shown in the app's About window.
*   **Proposed Changes**: License text for FluidAudio (Apache 2.0) and each
    bundled model.
*   **Why**: Bundled models carry license terms that require attribution.

#### `GladeStore` [Phase 0]

##### 10. `Sources/GladeStore/GladeModel.swift` (Create)

*   **Type / Scope**: Core Data model built in code.
*   **Proposed Changes**: Builds the `NSManagedObjectModel` exactly as in the
    Data model section: entities, attribute types and defaults, relationships
    and inverses, delete rules, `Cloud` and `Local` configurations, and
    `allowsCloudEncryption` on `SpeakerTurn.text`, `Note.body`,
    `Coding.quotedText`, and `Proposal.reason`.
*   **Why**: The schema every module depends on; building it in code lets
    `swift test` use it.

##### 11. `Sources/GladeStore/PersistenceController.swift` (Create)

*   **Type / Scope**: Container setup.
*   **Proposed Changes**: Builds an `NSPersistentCloudKitContainer` with three
    store descriptions: local (`Local`, no CloudKit options), private (`Cloud`,
    private database scope), shared (`Cloud`, shared database scope). Enables
    persistent history tracking and remote change notifications. Sets the view
    context's merge policy to property-object-trump and its transaction author
    to `glade-local`. Sets the exclude-from-backup flag on the local store file
    and the raw-media folder. Calls `initializeCloudKitSchema()` when launched
    with `-initializeCloudKitSchema`. Offers an in-memory variant without
    CloudKit for tests and the harness. Exposes `store(for:)` to find the store
    holding a project.
*   **Why**: One place decides where data lives.

##### 12. `Sources/GladeStore/StoreAssignment.swift` (Create)

*   **Type / Scope**: Helper.
*   **Proposed Changes**: `insert(_:in:)`, the only way modules insert records.
    Assigns cloud entities to their project's store and local entities to the
    local store; in debug builds and tests, asserts the target store matches
    the entity's configuration.
*   **Why**: A record in the wrong store is the main way data could leak to
    iCloud in this design.

##### 13. `Sources/GladeStore/CoderIdentity.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Fetches and caches the CloudKit user record name as
    the current coder ID; coding actions wait until it is available; with no
    iCloud account, uses `DeviceSettings.localCoderID`; on sign-out, pauses
    sharing; maps coder IDs to display names from share participants; a fixed
    ID for tests.
*   **Why**: Every coding, note, change, and resolution records who made it.

##### 14. `Sources/GladeStore/RemoteChangeObserver.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: On remote change notifications, reads persistent
    history since the last token (stored per store in `UserDefaults`), skips
    transactions authored `glade-local`, and publishes the IDs of changed turns,
    codings, notes, and codes. Subscribers may only make writes that give the
    same result on every device (merged-code relabeling, re-anchoring), never
    create records.
*   **Why**: Several rules run when data arrives from iCloud, and creating
    records here would duplicate them on every device.

##### 15. `Sources/GladeStore/Policy.swift` (Create)

*   **Type / Scope**: Types and service.
*   **Proposed Changes**: `ModelPolicy` (`onDeviceOnly`, `codebookOnly`,
    `outsideModelAllowed`); read and write the project's policy; writing is
    allowed only when the current coder is the share owner, or the project is
    unshared.
*   **Why**: G13 and the trust model.

##### 16. `Sources/GladeStore/DeviceSettingsStore.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Reads and writes the single `DeviceSettings` record
    (outside model URL and name, capability result, view mode, local coder ID).
*   **Why**: Per-device settings that must never sync.

#### `GladeShared` [Phase 0]

##### 17. `Sources/GladeShared/SharedText.swift` (Create)

*   **Type / Scope**: Types.
*   **Proposed Changes**: `SharedText` with `label` (`codebook`, `transcript`)
    and `text`; no public initializer; public creators `turn(_: SpeakerTurn)`
    and `code(_: Code)` only.
*   **Why**: Makes "only synced, anonymized text reaches an outside model" a
    rule the compiler checks.

#### `GladeModels`

##### 18. `Sources/GladeModels/ModelProvider.swift` (Create) [Phase 0]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Given a project and a task (`redefinition`,
    `suggestion`, `identifierDetection`), returns the `LanguageModel` to use as
    described in "Choosing a model"; always `SystemLanguageModel` for
    `identifierDetection`. Reports whether Apple Intelligence is available.
*   **Why**: Central choice of model.

##### 19. `Sources/GladeModels/OutputTypes.swift` (Create) [Phase 0]

*   **Type / Scope**: `@Generable` output types.
*   **Proposed Changes**: `RedefinitionVerdict`, `CodeSuggestions`, and
    `IdentifierSpans` (`[{start, end, category}]`) exactly as in the Technical
    Plan.
*   **Why**: The same types are used for the on-device model, outside models,
    and the mock.

##### 20. `Sources/GladeModels/OpenAICompatibleModel.swift` (Create) [Phase 3]

*   **Type / Scope**: `LanguageModel` conformance.
*   **Proposed Changes**: Configuration: base URL and model name from
    `DeviceSettings`, Keychain service name, project ID, and the request's
    highest `SharedText` label. Capabilities: guided generation from
    `DeviceSettings.supportsGuidedGeneration`; no tool calling.
*   **Why**: TD2.

##### 21. `Sources/GladeModels/OpenAICompatibleExecutor.swift` (Create) [Phase 3]

*   **Type / Scope**: `LanguageModelExecutor` conformance; the only network path
    to a model.
*   **Proposed Changes**: Policy and label check, request mapping, schema
    validation with one retry, transport timeout and retry rules, and error
    mapping, all as in "Outside model."
*   **Why**: G5.

##### 22. `Sources/GladeModels/WireFormat.swift` (Create) [Phase 3]

*   **Type / Scope**: Codable types.
*   **Proposed Changes**: Request and response types for the chat completions
    format with `response_format` JSON Schema.
*   **Why**: Keeps wire details out of the executor.

##### 23. `Sources/GladeModels/SchemaValidator.swift` (Create) [Phase 3]

*   **Type / Scope**: Utility.
*   **Proposed Changes**: Checks a reply against the output type: required
    fields, types, enum values, allowed code IDs, and length limits.
*   **Why**: Outside servers differ in how strictly they follow schemas, and
    decoding alone does not check enum values or limits.

##### 24. `Sources/GladeModels/KeychainCredentialStore.swift` (Create) [Phase 3]

*   **Type / Scope**: Utility.
*   **Proposed Changes**: Save, read, and delete the API key under service
    `glade.outside-model`, account = base URL, accessible after first unlock
    this-device-only, not synchronizable.
*   **Why**: Keys never enter Core Data or iCloud.

#### `GladeAnonymize` [Phase 1]

##### 25. `Sources/GladeAnonymize/NameTaggerDetector.swift` (Create)

*   **Type / Scope**: Detector.
*   **Proposed Changes**: `NLTagger` with the name type scheme; returns spans
    tagged personal name, place name, or organization name.
*   **Why**: Finds direct names.

##### 26. `Sources/GladeAnonymize/PatternDetector.swift` (Create)

*   **Type / Scope**: Detector.
*   **Proposed Changes**: Patterns for email addresses, phone numbers, URLs,
    dates, ages ("I'm 34", "34 years old"), and runs of 6 or more digits.
*   **Why**: Finds identifiers with fixed shapes.

##### 27. `Sources/GladeAnonymize/IndirectIdentifierDetector.swift` (Create)

*   **Type / Scope**: Detector.
*   **Proposed Changes**: One on-device call per turn returning
    `IdentifierSpans`; instructions ask it to flag job titles, specific places,
    unique events, and named relationships, and to flag when unsure. A refusal,
    error, or unavailable model marks the turn "not checked."
*   **Why**: Covers what name taggers miss.

##### 28. `Sources/GladeAnonymize/FlagMerger.swift` (Create)

*   **Type / Scope**: Logic.
*   **Proposed Changes**: Combines overlapping spans into one; category is the
    first of person, place, organization, other given by any detector.
*   **Why**: One list for the uploader to review.

##### 29. `Sources/GladeAnonymize/PlaceholderAssigner.swift` (Create)

*   **Type / Scope**: Logic.
*   **Proposed Changes**: Numbers placeholders per category in order of first
    appearance; the same original text always gets the same placeholder; adds
    original speaker labels as `person` entries; writes `PlaceholderEntry`
    records to the local store.
*   **Why**: Consistent placeholders keep text readable for coding.

##### 30. `Sources/GladeAnonymize/AnonymizationSession.swift` (Create)

*   **Type / Scope**: State machine.
*   **Proposed Changes**: States unreviewed, reviewing, confirmed; actions to
    add, remove, and edit flags and to acknowledge "not checked" turns; Confirm
    is available only when every "not checked" turn is acknowledged.
*   **Why**: G3.

##### 31. `Sources/GladeAnonymize/Publisher.swift` (Create)

*   **Type / Scope**: Service; the only path from raw to synced data.
*   **Proposed Changes**: Runs the publish-time check (every placeholder's
    original text, case-insensitive, against the anonymized text and generated
    labels); on success creates `Transcript` and `SpeakerTurn` records with
    anonymized text and generated speaker labels, sets `confirmedAt` and
    `confirmedByCoderID`, and links raw records by `transcriptID`. Refuses
    unless the session is confirmed.
*   **Why**: G3 and G5.

#### `GladeImport`

##### 32. `Sources/GladeImport/TextImporter.swift` (Create) [Phase 1]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Reads a UTF-8 `.txt` file; any other encoding is
    rejected with an error naming the file. A line matching
    `^([^:]{1,40}):\s` starts a new turn with that speaker label; a line
    without a match is added to the previous turn after a line break; text
    before the first labeled line becomes one turn labeled "Unknown"; blank
    lines are dropped. Produces a `RawTranscript` with no times.
*   **Why**: Lets Phase 1 proceed before audio import exists.

##### 33. `Sources/GladeImport/AssetInstaller.swift` (Create) [Phase 1]

*   **Type / Scope**: Service.
*   **Proposed Changes**: At first launch, asks macOS to install the
    `NLContextualEmbedding` assets and (from Phase 3) the speech-recognition
    assets for the chosen language; reports progress; import is disabled until
    done.
*   **Why**: Keeps system downloads out of the import path (G2).

##### 34. `Sources/GladeImport/Transcriber.swift` (Create) [Phase 3]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Runs SpeechAnalyzer with SpeechTranscriber and returns
    words with time ranges. If the language assets are missing, returns an
    error and does not start a download.
*   **Why**: TD3.

##### 35. `Sources/GladeImport/Diarizer.swift` (Create) [Phase 3]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Wraps FluidAudio's offline diarization in
    offline-only mode, loading models from `Bundle.module`; returns speaker
    segments with times.
*   **Why**: TD3; no downloads.

##### 36. `Sources/GladeImport/TurnAligner.swift` (Create) [Phase 3]

*   **Type / Scope**: Logic.
*   **Proposed Changes**: The alignment rules in Data flow step 4.
*   **Why**: Produces the speaker turns everything else uses.

##### 37. `Sources/GladeImport/Resources/DiarizationModels/` (Create) [Phase 3]

*   **Type / Scope**: Bundled model files, declared as resources of
    `GladeImport` in `Package.swift`.
*   **Proposed Changes**: FluidAudio's offline diarization model files at the
    pinned version.
*   **Why**: Offline mode needs local models.

#### `GladeCodebook` [Phase 1]

##### 38. `Sources/GladeCodebook/CodingEditor.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Create codings (including adding a code to an
    existing excerpt's exact range), edit, and remove; new codings start with
    `seenRevision` equal to the code's current revision; sets
    `lastEditedByCoderID`; writes `CodingRemoval` (no text) when the remover is
    not the creator.
*   **Why**: G6 and editing permissions.

##### 39. `Sources/GladeCodebook/TurnEditService.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: The only code that saves `SpeakerTurn.text`; computes
    the changed range by common prefix and suffix; applies the anchoring rules
    to codings and notes in the same save; refreshes `quotedText`.
*   **Why**: G7.

##### 40. `Sources/GladeCodebook/Reanchorer.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: On remote change, checks codings and notes whose
    offsets no longer match `quotedText`; moves them to a unique match or sets
    `needsReanchor`; provides "place again."
*   **Why**: Handles edits and codings that crossed in sync.

##### 41. `Sources/GladeCodebook/NoteService.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Create, edit, and remove notes on any excerpt range;
    record author and last editor.
*   **Why**: G14.

##### 42. `Sources/GladeCodebook/MergeService.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Merge, cycle refusal, undo payload, and undo with its
    refusal conditions, as in Codebook changes.
*   **Why**: G10.

##### 43. `Sources/GladeCodebook/MergedCodeRemapper.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: On remote change, relabels codings that point to a
    merged code to the end of its `mergedIntoCodeID` chain (at most 50 links).
*   **Why**: Codings made offline before a merge still end up on the merged
    code. The write gives the same result on every device.

##### 44. `Sources/GladeCodebook/RedefinitionService.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Saves a new definition; for a normal save, increments
    `definitionRevision` and writes a `CodebookChange`; for "clarification
    only," saves the wording only. Writes no queue records.
*   **Why**: G11.

##### 45. `Sources/GladeCodebook/ReviewQueue.swift` (Create)

*   **Type / Scope**: Query and actions.
*   **Proposed Changes**: The queue query (`seenRevision` below the code's
    `definitionRevision`), grouped by code; ordering with the current coder's
    changes first; keep, change, and remove decisions that set `seenRevision`
    and delete the item's suggestion reason; "apply suggestions in group" with
    the mapping in G11.
*   **Why**: G11.

#### `GladeEmbeddings` [Phase 1]

##### 46. `Sources/GladeEmbeddings/EmbeddingProvider.swift` (Create)

*   **Type / Scope**: Protocol and `NLContextualEmbedding` implementation (mean
    of token vectors); a Core ML implementation only if S3 fails.
*   **Proposed Changes**: `embed(_ text: String) -> [Float]` and `modelID`.
*   **Why**: TD4.

##### 47. `Sources/GladeEmbeddings/CodeVectorIndex.swift` (Create)

*   **Type / Scope**: In-memory service.
*   **Proposed Changes**: Computes code vectors (definition plus the 10 most
    recent codings, merged codes excluded) at launch in the background and per
    code after changes; `nearest(to:limit:)` by cosine similarity. Stores
    nothing.
*   **Why**: Shortlists for suggestions and the redefinition pipeline.

#### `GladeAssistant` [Phase 1]

##### 48. `Sources/GladeAssistant/RedefinitionPipeline.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: The fixed per-item pipeline in "Assistant:
    redefinition suggestions": builds input only from `SharedText`, validates
    output, retries once, records `Proposal`s and an `AgentRunLog`, stops on
    non-refusal errors, supports cancellation.
*   **Why**: G11 and TD5.

##### 49. `Sources/GladeAssistant/SuggestionService.swift` (Create)

*   **Type / Scope**: Service.
*   **Proposed Changes**: Embeds the selection, takes 12 nearest codes, makes
    one call returning `CodeSuggestions`, and validates code IDs against the
    shortlist.
*   **Why**: G12.

##### 50. `Sources/GladeAssistant/Instructions.swift` (Create)

*   **Type / Scope**: Instruction text for each task.
*   **Proposed Changes**: Instructions written to the rules in "Assistant:
    redefinition suggestions," plus suggestion instructions that forbid codes
    outside the shortlist and cap reasons at 120 characters.
*   **Why**: Keeps model instructions in one reviewed place.

#### `GladeCollab`

##### 51. `Sources/GladeCollab/ProjectService.swift` (Create) [Phase 1]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Create, rename, list, and delete projects; delete
    removes the project from every store on this device and, for the owner,
    from iCloud.
*   **Why**: Projects need a lifecycle before sharing exists.

##### 52. `Sources/GladeCollab/ProjectSharing.swift` (Create) [Phase 2]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Create or fetch the invitation-only `CKShare` for a
    project with read-write participant permission; accept share metadata into
    the shared store; list participants; owner removes participants.
*   **Why**: Collaboration.

##### 53. `Sources/GladeCollab/DisagreementFinder.swift` (Create) [Phase 2]

*   **Type / Scope**: Logic.
*   **Proposed Changes**: The disagreement algorithm in Sharing and
    collaboration.
*   **Why**: G9.

##### 54. `Sources/GladeCollab/ResolutionService.swift` (Create) [Phase 2]

*   **Type / Scope**: Service.
*   **Proposed Changes**: Applies the agreed codes to every involved coder's
    codings on the overlapping text through `CodingEditor`, and writes the
    `DisagreementResolution` log entry.
*   **Why**: G9.

##### 55. `Sources/GladeCollab/NoticeFeed.swift` (Create) [Phase 2]

*   **Type / Scope**: Query.
*   **Proposed Changes**: The four notice lists in Sharing and collaboration.
*   **Why**: Each coder sees what others did to their work.

#### `GladeTestSupport`, fixtures, and harness

##### 56. `Sources/GladeTestSupport/MockLanguageModel.swift` (Create) [Phase 0]

*   **Type / Scope**: `LanguageModel` test double.
*   **Proposed Changes**: Returns scripted outputs for each output type;
    simulates `refusal`, `guardrailViolation`, `timeout`, and
    `contextSizeExceeded`.
*   **Why**: Tests and the harness run without Apple Intelligence.

##### 57. `Sources/GladeTestSupport/FixtureLoader.swift` (Create) [Phase 0]

*   **Type / Scope**: Utility.
*   **Proposed Changes**: Loads a fixture JSON file into an in-memory store.
*   **Why**: Shared by unit tests and the harness.

##### 58. `Fixtures/projects/sample-project.json` (Create) [Phase 0]

*   **Type / Scope**: Fixture.
*   **Proposed Changes**: Format: `{"project":{name, modelPolicy},
    "codes":[{id, name, definition, definitionRevision}], "transcripts":[{id,
    title, turns:[{id, index, speakerRole, speakerLabel, text}]}],
    "codings":[{id, turnID, codeID, coderID, startOffset, endOffset,
    seenRevision}], "notes":[{id, turnID, startOffset, endOffset, body,
    authorCoderID}]}`. Content: three anonymized transcripts, 20 codes, about
    150 codings by two coders, including overlapping ranges, duplicate codes on
    one range, and codings behind the current revision.
*   **Why**: Replay, `perf`, and unit tests.

##### 59. `Fixtures/anonymizer/planted-identifiers.json` (Create) [Phase 0]

*   **Type / Scope**: Fixture.
*   **Proposed Changes**: 20 synthetic turns with labeled direct and indirect
    identifiers: `[{text, identifiers:[{start, end, category, kind: direct |
    indirect}]}]`.
*   **Why**: `leak-test` reports detector misses.

##### 60. `Fixtures/sensitive-excerpts.json` (Create) [Phase 0]

*   **Type / Scope**: Fixture.
*   **Proposed Changes**: 30 synthetic excerpts on health, self-harm,
    substance use, and abuse, each with two definitions.
*   **Why**: Check S2.

##### 61. `Sources/glade-harness/` (Create) [skeleton Phase 0; commands Phase 1]

*   **Type / Scope**: Command-line tool: `main.swift`, `ReplayCommand.swift`,
    `LeakTestCommand.swift`, `PerfCommand.swift`.
*   **Proposed Changes**: The three commands in "Command-line harness," with a
    `--model mock|ondevice|outside` flag for `replay`.
*   **Why**: Repeatable checks of the assistant, the anonymizer, and the
    performance targets.

#### App (`Glade/`)

##### 62. `Glade/GladeApp.swift` (Create) [Phase 1]

*   **Type / Scope**: App entry.
*   **Proposed Changes**: Creates the persistence controller and services; runs
    the first-launch asset step; handles share acceptance (Phase 2); one window
    per project.
*   **Why**: Wiring.

##### 63. `Glade/Views/ProjectListView.swift` (Create) [Phase 1; share button Phase 2]

*   **Type / Scope**: SwiftUI view.
*   **Proposed Changes**: Own and shared projects; create, rename, delete; share
    button using the macOS share sheet for `CKShare`.
*   **Why**: Entry point.

##### 64. `Glade/Views/Import/` (Create) [Phase 1 text; Phase 3 audio]

*   **Type / Scope**: SwiftUI views: `ImportFlowView.swift` (progress and
    steps), `CleanupView.swift` (turn list, play per turn, speaker labels, text
    editing, move word; Phase 3), `AnonymizeReviewView.swift` (flags with
    categories, add/remove/edit flags, "not checked" turns with acknowledge,
    full text, Confirm, publish-check result).
*   **Why**: CUJ 1 and G3.

##### 65. `Glade/Views/Workspace/WorkspaceView.swift` (Create) [Phase 1]

*   **Type / Scope**: SwiftUI view.
*   **Proposed Changes**: One window: codebook sidebar, transcript center, right
    panel with tabs Review, Notes, Disagreements (Phase 2), and Notices (Phase
    2); view toggle in the toolbar.
*   **Why**: G1.

##### 66. `Glade/Views/Workspace/TranscriptView.swift` (Create) [Phase 1]

*   **Type / Scope**: `NSTextView` wrapped in `NSViewRepresentable`.
*   **Proposed Changes**: Speaker turns with highlighted codings (colored by
    code; in "All" view, marked by coder) and note markers; select text or an
    existing excerpt to add a code or note; edit text through
    `TurnEditService`, with the notice that edits are not checked for
    identifiers; per-turn audio playback for the uploader (Phase 3).
*   **Why**: G6, G7, G8, G14.

##### 67. `Glade/Views/Workspace/CodebookSidebar.swift` (Create) [Phase 1]

*   **Type / Scope**: SwiftUI view.
*   **Proposed Changes**: Codes with counts and queue counts; create, rename,
    edit definition (with "clarification only"), merge (select sources, then
    target), undo merge with refusal message.
*   **Why**: G10, G11.

##### 68. `Glade/Views/Workspace/ReviewPanel.swift` (Create) [Phase 1]

*   **Type / Scope**: SwiftUI view.
*   **Proposed Changes**: Review queue by group (current coder's changes first),
    items listed by suggestion verdict; per item keep, change code, or remove;
    "Ask assistant" per group; "apply suggestions in group" enabled once the
    group's items are shown; cancel run.
*   **Why**: G11.

##### 69. `Glade/Views/Workspace/NotesPanel.swift`, `NoticesPanel.swift`, `DisagreementsPanel.swift`, `SuggestionPopover.swift` (Create)

*   **Type / Scope**: SwiftUI views.
*   **Proposed Changes**:
    *   `NotesPanel.swift` [Phase 1]: notes list filterable by code and author.
    *   `SuggestionPopover.swift` [Phase 1]: up to three codes with reasons, or
        an error.
    *   `NoticesPanel.swift` [Phase 2]: the four notice lists, including Needs
        attention with "place again."
    *   `DisagreementsPanel.swift` [Phase 2]: disagreements with a resolve
        action that picks the agreed codes.
*   **Why**: G14, G12, notices, G9.

##### 70. `Glade/Views/Settings/` (Create)

*   **Type / Scope**: SwiftUI views.
*   **Proposed Changes**:
    *   `ProjectSettingsView.swift` [Phase 1]: model policy level, editable only
        by the owner.
    *   `DeviceModelSettingsView.swift` [Phase 3]: outside model URL, name, API
        key, "Test" button, and the note that hosted providers may keep data.
*   **Why**: G13.

##### 71. `Glade/iPad/` (Create) [Phase 4]

*   **Type / Scope**: iPadOS scene and layout: `GladeiPadScene.swift`,
    `CompactWorkspaceView.swift`, and a `UITextView`-based
    `TranscriptViewiOS.swift`.
*   **Proposed Changes**: Same features as the macOS views, with a two-column
    layout and touch selection.
*   **Why**: Phase 4.

#### Tests

##### 72. `Tests/GladeStoreTests/` (Create) [Phase 0]

*   **Type / Scope**: Unit tests (Swift Testing).
*   **Proposed Changes**: Exact entity list per configuration; CloudKit rules
    (optional or defaulted attributes, inverses, no uniqueness constraints, no
    Deny rule); encrypted attribute flags; `StoreAssignment` assertions; policy
    write allowed only for the owner or an unshared project.
*   **Why**: The iCloud half of G5.

##### 73. `Tests/GladeSharedTests/` and `Tests/GladeModelsTests/` (Create) [Phase 0; executor tests Phase 3]

*   **Type / Scope**: Unit tests; executor tests use a local stub server.
*   **Proposed Changes**: `SharedText` creators and labels; executor refuses
    everything under `onDeviceOnly`, refuses `transcript` under
    `codebookOnly`, allows `codebook` under `codebookOnly`; schema validation
    and one retry; transport retry and error mapping; source scan for
    `URLSession`, `URLRequest`, `NWConnection` outside `GladeModels`.
*   **Why**: The model half of G5.

##### 74. `Tests/GladeAnonymizeTests/` (Create) [Phase 1]

*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: Pattern cases; flag merging and category priority;
    consistent placeholders; original speaker labels replaced; Confirm blocked
    until "not checked" turns are acknowledged; publish check blocks remaining
    original text; `Publisher` refuses without confirmation.
*   **Why**: G3.

##### 75. `Tests/GladeCodebookTests/` (Create) [Phase 1]

*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: Merge with duplicates; undo and its refusal cases;
    cycle refusal; remap through chains; each anchoring rule including
    insertions at excerpt edges; re-anchoring with zero, one, or several
    matches; review queue query including a coding created under an old
    revision; "clarification only" queues nothing; two in-memory stores
    applying the same change produce no duplicate records; notes survive coding
    removal; adding a code to an existing excerpt's range.
*   **Why**: G6, G7, G10, G11, G14.

##### 76. `Tests/GladeAssistantTests/` (Create) [Phase 1]

*   **Type / Scope**: Unit tests with `MockLanguageModel`.
*   **Proposed Changes**: Inputs built only from `SharedText` (no note text);
    invalid replies retried once then `modelDeclined`; `refusal` and
    `guardrailViolation` become `modelDeclined`; other errors stop the run and
    leave remaining items without suggestions; `AgentRunLog` counts;
    suggestions limited to the shortlist.
*   **Why**: G11, G12.

##### 77. `Tests/GladeImportTests/` and `Tests/GladeEmbeddingsTests/` (Create) [Phase 1; alignment Phase 3]

*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: Text import rules (labels, continuation lines,
    "Unknown," blank lines, non-UTF-8 rejection); alignment rules (midpoint,
    nearest segment, overlap, ties); code vector composition and merged-code
    exclusion.
*   **Why**: Import and TD4 rules.

##### 78. `Tests/GladeCollabTests/` (Create) [Phase 2]

*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: Disagreement detection with several codes per range;
    resolution changes codings for every involved coder; notice lists.
*   **Why**: G9.

### Verification Plan

*   **Compilation/Build**: `swift build`; `xcodebuild -project Glade.xcodeproj
    -scheme Glade -destination 'platform=macOS' build`.
*   **Unit Tests**: `swift test` (Swift Testing; uses `MockLanguageModel` and
    in-memory stores; needs neither Apple Intelligence nor iCloud). On-device
    model tests carry the `.onDevice` tag and run only on an Apple
    Intelligence Mac with `swift test --filter onDevice`.
*   **Static Analysis & Linting**: `swift format lint --strict --recursive
    Sources Tests Glade`; Swift 6 strict concurrency with warnings as errors.
*   **Test Coverage Requirement**: `scripts/coverage.sh` passes (at least 80%
    line coverage for `GladeStore`, `GladeShared`, `GladeModels`,
    `GladeAnonymize`, `GladeCodebook`).
*   **E2E/Integration**:
    *   `swift run glade-harness leak-test` runs and its per-detector report is
        recorded in `results/`.
    *   `swift run glade-harness replay --fixture
        Fixtures/projects/sample-project.json --model mock` reports queued and
        annotated items.
    *   `swift run glade-harness perf` exits successfully.
    *   The CUJs listed in each phase's exit check are walked through by hand,
        using the CloudKit development environment until the schema is
        deployed.
    *   During CUJ 1, a per-process network monitor (Little Snitch, or
        `nettop -p <Glade PID>`) shows no connections from the Glade process
        between starting the import and pressing Confirm. Connections from
        system processes are excluded.

--------------------------------------------------------------------------------

*Drafted with EGM*
