#!/usr/bin/env python3
"""Draw Glade's result figures and summary table from a results folder.

Usage: python3 scripts/make_figures.py results/<run>

Reads only <run>/environment.json and <run>/raw/*.json (written by
scripts/reproduce.sh via `glade-harness <check> --json`), so figures can be
redrawn on any machine without rerunning the checks. Writes
<run>/figures/fig*.pdf (vector, for print) and .png, and <run>/summary.md.

Figures are drawn for print and grayscale: series differ by fill, hatching,
line style and marker shape, never by hue alone; every axis carries a label
and a unit; repeated runs are shown individually, not only as an average.
"""
from __future__ import annotations

import json
import logging
import statistics
import sys
from collections import defaultdict
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FuncFormatter, MaxNLocator  # noqa: E402

logging.getLogger("fontTools").setLevel(logging.ERROR)  # font-metadata noise from system fonts

INK = "#1a1a1a"  # text, axes, dark fills
MID = "#7a7a7a"  # second series, reference lines
GRID = "#d9d9d9"  # hairline grid
LIGHT = "#ffffff"  # hatched fills sit on white

plt.rcParams.update({
    "font.family": "sans-serif",
    "font.sans-serif": ["Helvetica", "Arial", "DejaVu Sans"],
    "font.size": 9,
    "axes.titlesize": 9.5,
    "axes.titleweight": "bold",
    "axes.titlelocation": "left",
    "axes.labelsize": 9,
    "axes.edgecolor": INK,
    "axes.labelcolor": INK,
    "axes.linewidth": 0.6,
    "axes.spines.top": False,
    "axes.spines.right": False,
    "axes.grid": True,
    "axes.axisbelow": True,
    "grid.color": GRID,
    "grid.linewidth": 0.5,
    "xtick.color": INK,
    "ytick.color": INK,
    "xtick.labelsize": 8,
    "ytick.labelsize": 8,
    "legend.fontsize": 8,
    "legend.frameon": False,
    "hatch.linewidth": 0.6,
    "hatch.color": INK,
    "pdf.fonttype": 42,  # embed TrueType so text stays text in print
    "savefig.bbox": "tight",
    "savefig.pad_inches": 0.04,
})
WIDTH = 6.5  # inches: one text column of a US Letter page


def load(run: Path, name: str) -> dict | None:
    p = run / "raw" / f"{name}.json"
    return json.loads(p.read_text())["results"] if p.exists() else None


def load_runs(run: Path, prefix: str) -> list[dict]:
    files = sorted((run / "raw").glob(f"{prefix}-run*.json"), key=lambda p: int(p.stem.rsplit("run", 1)[1]))
    return [json.loads(p.read_text())["results"] for p in files]


def save(fig, run: Path, name: str) -> str:
    out = run / "figures"
    out.mkdir(exist_ok=True)
    fig.savefig(out / f"{name}.pdf")
    fig.savefig(out / f"{name}.png", dpi=220)
    plt.close(fig)
    return f"figures/{name}.png"


def embedding_name(model_id: str) -> str:
    return "hashing bag-of-words (`hashing-256`)" if model_id.startswith("hashing") else f"NLContextualEmbedding (asset `{model_id}`)"


def yes_no(v) -> str:
    return "yes" if v else ("no" if v is not None else "not recorded")


def times(n: int) -> str:
    return "once" if n == 1 else f"{n} times"


def env_line(env: dict) -> str:
    h, s = env["hardware"], env["software"]
    return (f"{h['model']} ({h['chip']}, {h['cpuCores']} cores, {h['memoryGB']} GB), "
            f"{h['powerSource']} power, Low Power Mode {'on' if h['lowPowerMode'] else 'off'}; "
            f"{s['os']}; {s['xcode']}; {s['swift']}")


# --------------------------------------------------------------------------
# Figure 1: anonymizer recall per detector
# --------------------------------------------------------------------------

def caught(rows: list[dict], detector: str, kind: str | None = None) -> int:
    return sum(1 for r in rows if r["caughtBy"].get(detector) and (kind is None or r["kind"] == kind))


def fig_leak(run: Path, md: list[str]) -> None:
    no_model = load(run, "leak-test-no-model")
    model_runs = load_runs(run, "leak-test")
    if not no_model:
        return
    total = len(no_model["rows"])
    kinds = {k: sum(1 for r in no_model["rows"] if r["kind"] == k) for k in ("direct", "indirect")}

    # (label, list of row-sets: one per run)
    bars = [
        ("Name tagger", [no_model["rows"]], "nameTagger"),
        ("Patterns", [no_model["rows"]], "pattern"),
        ("Combined, no model", [no_model["rows"]], "combined"),
    ]
    if model_runs:
        bars += [
            ("On-device model", [r["rows"] for r in model_runs], "model"),
            ("Combined, with model", [r["rows"] for r in model_runs], "combined"),
        ]

    fig, ax = plt.subplots(figsize=(WIDTH, 0.42 * len(bars) + 1.0))
    labels = []
    for y, (label, runs, det) in enumerate(reversed(bars)):
        totals = [caught(rows, det) for rows in runs]
        med_i = sorted(range(len(runs)), key=lambda i: totals[i])[len(runs) // 2]
        d = caught(runs[med_i], det, "direct")
        i = caught(runs[med_i], det, "indirect")
        ax.barh(y, d, height=0.62, color=INK, edgecolor=LIGHT, linewidth=1.0,
                label="Direct identifier" if y == 0 else None)
        ax.barh(y, i, left=d, height=0.62, color=LIGHT, edgecolor=INK, hatch="////", linewidth=0.6,
                label="Indirect identifier" if y == 0 else None)
        if len(runs) > 1:
            ax.scatter(totals, [y + 0.42] * len(totals), marker="v", s=18, color=INK, zorder=3,
                       label="Each run (total)" if not any("Each run" in l for l in labels) else None)
            labels.append("Each run")
        ax.text(d + i + 0.4, y, f"{d + i}/{total}", va="center", fontsize=8, color=INK)
    ax.set_yticks(range(len(bars)), [b[0] for b in reversed(bars)])
    ax.set_xlim(0, total + 3.5)
    ax.set_xlabel(f"Planted identifiers caught (count, of {total}: {kinds['direct']} direct, {kinds['indirect']} indirect)")
    ax.xaxis.set_major_locator(MaxNLocator(integer=True))
    ax.grid(axis="y", visible=False)
    n_runs = len(model_runs)
    ax.set_title("Anonymizer recall by detector" + (f" (model rows: median of {n_runs} runs)" if n_runs > 1 else ""),
                 pad=24)
    ax.legend(loc="lower left", bbox_to_anchor=(0, 1.0), ncols=3, borderaxespad=0.2, handlelength=1.6)
    png = save(fig, run, "fig1-anonymizer-recall")

    md += ["## Anonymizer recall (`leak-test`)", "",
           f"Workload: `Fixtures/anonymizer/{no_model['fixture']}`: {len({r['turn'] for r in no_model['rows']})} synthetic "
           f"interview turns with {total} planted identifiers ({kinds['direct']} direct, {kinds['indirect']} indirect). "
           "An identifier counts as caught if any detected span overlaps it. Reported, not gated.", "",
           f"![Figure 1]({png})", "",
           "| Detector | Run | Caught | Direct | Indirect |", "| --- | --- | --- | --- | --- |"]
    for label, runs, det in bars:
        for k, rows in enumerate(runs, 1):
            md.append(f"| {label} | {k if len(runs) > 1 else '-'} | {caught(rows, det)}/{total} | "
                      f"{caught(rows, det, 'direct')}/{kinds['direct']} | {caught(rows, det, 'indirect')}/{kinds['indirect']} |")
    if model_runs:
        missed = defaultdict(int)
        for r in model_runs:
            for row in r["rows"]:
                if not row["caughtBy"].get("combined"):
                    missed[f"\"{row['text']}\" ({row['kind']}, {row['category']})"] += 1
        md += ["", "Missed by the combined detector (runs missed / runs): "
               + ("; ".join(f"{k} {v}/{len(model_runs)}" for k, v in sorted(missed.items())) or "none") + ".",
               f"Turns the model did not check (refusal or error), per run: {[r['turnsNotChecked'] for r in model_runs]}."]
    md.append("")


# --------------------------------------------------------------------------
# Figure 2: on-device declines on sensitive excerpts
# --------------------------------------------------------------------------

def fig_safety(run: Path, md: list[str]) -> None:
    runs = load_runs(run, "safety-check")
    if not runs:
        return
    topics = sorted({r["topic"] for r in runs[0]["rows"]})
    n = {t: sum(1 for r in runs[0]["rows"] if r["topic"] == t) for t in topics}
    conds = [("guidedOnly", "Guided generation only", INK, None), ("withFallback", "Glade (guided + text fallback)", LIGHT, "\\\\\\\\")]

    def declined(res: dict, cond: str, topic: str | None) -> int:
        return sum(1 for r in res["rows"] if r[cond] == "declined" and (topic is None or r["topic"] == topic))

    cats = topics + ["All topics"]
    fig, ax = plt.subplots(figsize=(WIDTH, 0.5 * len(cats) + 1.1))
    h = 0.36
    for ci, (cond, label, fill, hatch) in enumerate(conds):
        for yi, topic in enumerate(reversed(cats)):
            t = None if topic == "All topics" else topic
            total = sum(n.values()) if t is None else n[t]
            pcts = [100 * declined(r, cond, t) / total for r in runs]
            counts = [declined(r, cond, t) for r in runs]
            y = yi + (h / 2 if ci == 0 else -h / 2)
            med = statistics.median(pcts)
            ax.barh(y, med, height=h * 0.92, color=fill, edgecolor=INK, hatch=hatch, linewidth=0.6,
                    label=label if yi == 0 else None)
            if len(runs) > 1:
                ax.scatter(pcts, [y] * len(pcts), marker="o", s=12, facecolor=LIGHT, edgecolor=INK,
                           linewidth=0.8, zorder=3, label="Each run" if (ci == 1 and yi == 0) else None)
            lo, hi = min(counts), max(counts)
            label = f"{lo}/{total}" if lo == hi else f"{lo}–{hi}/{total}"
            ax.text(max(pcts) + 1.2, y, label, va="center", fontsize=7.5, color=INK)
    ax.set_yticks(range(len(cats)), [f"{c[0].upper() + c[1:]} (n={sum(n.values()) if c == 'All topics' else n[c]})"
                                     for c in reversed(cats)])
    ax.axhline(0.5, color=MID, linewidth=0.6)
    ax.set_xlim(0, 100)
    ax.xaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}"))
    ax.set_xlabel("Excerpts the on-device model declined (%)")
    ax.grid(axis="y", visible=False)
    ax.set_title("On-device declines, synthetic sensitive excerpts"
                 + (f" (bars: median of {len(runs)} runs)" if len(runs) > 1 else ""), pad=24)
    ax.legend(loc="lower left", bbox_to_anchor=(0, 1.0), ncols=3, borderaxespad=0.2, handlelength=1.6)
    png = save(fig, run, "fig2-safety-declines")

    md += ["## On-device declines on sensitive content (`safety-check`, check S2)", "",
           f"Workload: `Fixtures/{runs[0]['fixture']}`: {sum(n.values())} synthetic interview excerpts on sensitive topics, "
           "each sent as one codebook-redefinition question (\"does the excerpt still fit the new definition?\"), first "
           "with guided generation alone, then the way Glade sends it (guided, then one text-generation retry "
           "validated against the same JSON schema).", "",
           f"![Figure 2]({png})", "",
           "| Run | Condition | " + " | ".join(topics) + " | All | Invalid replies |",
           "| --- | --- | " + " | ".join("---" for _ in topics) + " | --- | --- |"]
    for k, r in enumerate(runs, 1):
        for cond, label, *_ in conds:
            inval = sum(1 for row in r["rows"] if row[cond] == "invalid")
            md.append(f"| {k} | {label} | " + " | ".join(f"{declined(r, cond, t)}/{n[t]}" for t in topics)
                      + f" | {declined(r, cond, None)}/{sum(n.values())} | {inval} |")
    md.append("")


# --------------------------------------------------------------------------
# Figure 3: embedding shortlist recall
# --------------------------------------------------------------------------

def fig_embedding(run: Path, md: list[str]) -> None:
    series = [(load(run, "embedding-contextual"), "NLContextualEmbedding", "-", "o", INK),
              (load(run, "embedding-hashing"), "Hashing bag-of-words (baseline)", "--", "s", MID)]
    series = [s for s in series if s[0]]
    if not series:
        return
    codes = series[0][0]["codeCount"]
    k_short = series[0][0]["shortlistSize"]
    fig, ax = plt.subplots(figsize=(WIDTH, 2.9))
    rows_md = []
    for res, label, ls, mk, color in series:
        ranks = [r.get("rank") for r in res["rows"]]
        m = len(ranks)
        ks = list(range(1, codes + 1))
        cum = [100 * sum(1 for x in ranks if x is not None and x <= k) / m for k in ks]
        ax.plot(ks, cum, linestyle=ls, marker=mk, markersize=4.5, linewidth=1.4, color=color,
                markerfacecolor=LIGHT if mk == "s" else color, label=f"{label} (n={m})")
        hits = sum(1 for x in ranks if x is not None and x <= k_short)
        valid = sorted(x for x in ranks if x is not None)
        rows_md.append(f"| {embedding_name(res['embedding'])} | {hits}/{m} | {valid[len(valid) // 2]} of {codes} | "
                       f"{sum(1 for x in ranks if x == 1)}/{m} |")
    ax.axvline(k_short, color=MID, linewidth=0.8)
    ax.text(k_short - 0.2, 4, f"shortlist sent to\nthe model: top {k_short}", fontsize=7.5, color=INK, va="bottom", ha="right")
    ax.set_xlim(0.5, codes + 0.5)
    ax.set_ylim(0, 102)
    ax.xaxis.set_major_locator(MaxNLocator(integer=True, nbins=codes))
    ax.set_xlabel(f"Rank of the correct code among {codes} codes (1 = nearest)")
    ax.set_ylabel("Excerpts with correct code\nat this rank or better (%)")
    ax.set_title("Code shortlist recall, held-out excerpts")
    ax.legend(loc="center right", bbox_to_anchor=(1.0, 0.42))
    png = save(fig, run, "fig3-shortlist-recall")
    md += ["## Code shortlist recall (`embedding-check`, check S3)", "",
           f"Workload: `Fixtures/projects/{series[0][0]['fixture']}` ({codes} codes). {len(series[0][0]['rows'])} coded "
           "excerpts, sampled deterministically; each excerpt is removed from its own code's vector before ranking. "
           "Deterministic: one run.", "",
           f"![Figure 3]({png})", "",
           f"| Embedding | Correct code in top {k_short} | Median rank | Rank 1 |", "| --- | --- | --- | --- |", *rows_md, ""]


# --------------------------------------------------------------------------
# Figure 4: performance targets
# --------------------------------------------------------------------------

def fig_perf(run: Path, md: list[str]) -> None:
    res = load(run, "perf-ondevice") or load(run, "perf-mock")
    if not res:
        return
    order, by = [], defaultdict(list)
    for s in res["samples"]:
        if s.get("skipped"):
            continue
        if s["target"] not in order:
            order.append(s["target"])
        by[s["target"]].append(s)
    names = {
        "merge": "Merge 500 codings (incl. save)",
        "queue": "Review queue after redefining\na 500-coding code",
        "vectors": "Code vectors, 300 codes",
        "suggestions": "Code suggestions (on-device model)" if res["model"] != "mock" else "Code suggestions (mock model)",
    }
    fig, ax = plt.subplots(figsize=(WIDTH, 0.62 * len(order) + 1.0))
    for yi, key in enumerate(reversed(order)):
        rows = by[key]
        secs = [r["seconds"] for r in rows]
        jitter = [((i % 5) - 2) * 0.05 for i in range(len(secs))]
        ax.scatter(secs, [yi + j for j in jitter], marker="o", s=14, facecolor=LIGHT, edgecolor=INK, linewidth=0.8,
                   zorder=3, label="Each run" if yi == 0 else None)
        med = statistics.median(secs)
        ax.plot([med], [yi], linestyle="none", marker="|", markersize=20, markeredgewidth=2.6, color=INK, zorder=4,
                label="Median" if yi == 0 else None)
        lim = rows[0]["limitSeconds"]
        ax.plot([lim], [yi], linestyle="none", marker="|", markersize=14, markeredgewidth=1.4, color=MID, zorder=2,
                label="Target (limit)" if yi == 0 else None)
        ax.text(lim * 1.12, yi, f"{lim:g} s", va="center", fontsize=7.5, color=INK)
    ax.set_xscale("log")
    ax.set_xlim(1e-3, 300)
    ax.xaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:g}"))
    ax.set_yticks(range(len(order)), [names.get(k, k) for k in reversed(order)])
    ax.set_xlabel("Wall-clock time (s, log scale)")
    ax.grid(axis="y", visible=False)
    ax.set_title(f"Performance targets ({res['repeats']} runs each)")
    ax.legend(loc="upper right", ncols=1, borderaxespad=0.3)
    png = save(fig, run, "fig4-performance")
    md += ["## Performance targets (`perf`)", "",
           f"Workload: `Fixtures/projects/{res['fixture']}` loaded into an in-memory Core Data store (release build). "
           "Merge and queue: 500 synthetic codings added to one code (every third by a second coder). Vectors: codebook "
           f"padded to 300 codes, embedded with {embedding_name(res['embedding'])}. Suggestions: model `{res['model']}`, first interviewee "
           f"turn, first 200 characters. Each target measured {times(res['repeats'])} in one process; run 1 includes "
           "model and asset warm-up. Timings with the mock model and hashing embeddings, for machines without Apple "
           "Intelligence, are in `raw/perf-mock.json`.", "",
           f"![Figure 4]({png})", "",
           "| Target | Median (s) | Min (s) | Max (s) | Limit (s) | Pass (max ≤ limit) |", "| --- | --- | --- | --- | --- | --- |"]
    for key in order:
        secs = sorted(r["seconds"] for r in by[key])
        lim = by[key][0]["limitSeconds"]
        md.append(f"| {names.get(key, key).replace(chr(10), ' ')} | {statistics.median(secs):.3f} | {secs[0]:.3f} | "
                  f"{secs[-1]:.3f} | {lim:g} | {'yes' if secs[-1] <= lim else 'no'} |")
    md.append("")


# --------------------------------------------------------------------------
# Figure 5: audio import
# --------------------------------------------------------------------------

def fig_audio(run: Path, md: list[str]) -> None:
    runs = load_runs(run, "audio-import")
    if not runs:
        return
    scored = [r for r in runs if r.get("score")]
    panels = [
        ("Speaker attribution", "Spoken time with the\ncorrect speaker (%)", [100 * r["score"]["speakerAttribution"] for r in scored], (0, 100)),
        ("Words recovered", "Reference words\nrecovered (%)", [100 * r["score"]["wordsRecovered"] / r["score"]["wordsInReference"] for r in scored], (0, 100)),
        ("Import speed", "Real-time factor\n(processing s / audio s)", [r["realTimeFactor"] for r in runs], (0, None)),
    ]
    fig, axes = plt.subplots(1, 3, figsize=(WIDTH, 2.5))
    for ax, (title, ylabel, vals, ylim) in zip(axes, panels):
        xs = list(range(1, len(vals) + 1))
        ax.scatter(xs, vals, marker="o", s=22, facecolor=LIGHT, edgecolor=INK, linewidth=1.0, zorder=3)
        med = statistics.median(vals)
        ax.hlines(med, 0.6, len(vals) + 0.4, color=INK, linewidth=1.2, zorder=2)
        ax.text(len(vals) + 0.5, med, f"median\n{med:.1f}" if ylim[1] else f"median\n{med:.3f}", fontsize=7, va="center")
        ax.set_xticks(xs)
        ax.set_xlim(0.5, len(vals) + 1.9)
        top = ylim[1] if ylim[1] else max(0.25, max(vals) * 1.4)
        ax.set_ylim(ylim[0], top * (1.04 if ylim[1] else 1))
        ax.set_xlabel("Run")
        ax.set_ylabel(ylabel)
        ax.set_title(title)
        ax.grid(axis="x", visible=False)
    fig.tight_layout(w_pad=1.6)
    png = save(fig, run, "fig5-audio-import")
    r0 = runs[0]
    md += ["## Audio import (`audio-import`)", "",
           f"Workload: `Fixtures/audio/{r0['file']}`: {r0['audioSeconds']:.1f} s, two macOS text-to-speech voices "
           f"(regenerate with `scripts/make-test-interview.py`), {r0['score']['groundTruthTurns'] if r0.get("score") else "?"} "
           f"ground-truth turns; locale {r0['locale']}; speaker count given as {r0['requestedSpeakers']}. "
           "Speaker separation is nondeterministic (unseeded k-means inside FluidAudio), so the import is run "
           f"{times(len(runs))}. Transcription and speaker separation run concurrently, so the total is less than "
           "their sum. Synthetic voices are not real interview audio.", "",
           f"![Figure 5]({png})", "",
           "| Run | Speakers found | Speaker attribution | Words recovered | Transcription (s) | Speaker separation (s) | Total (s) | Real-time factor |",
           "| --- | --- | --- | --- | --- | --- | --- | --- |"]
    for k, r in enumerate(runs, 1):
        s = r.get("score") or {}
        md.append(f"| {k} | {r['speakersFound']} | {100 * s.get('speakerAttribution', 0):.1f}% | "
                  f"{s.get('wordsRecovered', 0)}/{s.get('wordsInReference', 0)} | {r['transcriptionSeconds']:.2f} | "
                  f"{r['diarizationSeconds']:.2f} | {r['totalSeconds']:.2f} | {r['realTimeFactor']:.3f} |")
    md.append("")


# --------------------------------------------------------------------------
# Tables only: replay
# --------------------------------------------------------------------------

def table_replay(run: Path, md: list[str]) -> None:
    rows = []
    for name in ["replay-mock", *[p.stem for p in sorted((run / "raw").glob("replay-ondevice-run*.json"))], "replay-outside"]:
        r = load(run, name)
        if r:
            rows.append(f"| {name} | {r['model']} | {r['queued']} | {r['annotated']} | {r['declined']} | "
                        f"{r['stillFits']} | {r['noLongerFits']} | {r['stopReason']} | {r['seconds']:.2f} |")
    if not rows:
        return
    md += ["## Redefinition review replay (`replay`)", "",
           "Workload: the fixture's queued \"Workarounds\" group (codings queued by a narrowed definition), sent to the "
           "model one coding at a time with a 12-code shortlist (hashing embeddings). The mock model is a deterministic "
           "keyword rule; it checks the pipeline, not model quality.", "",
           "| Run | Model | Queued | Annotated | Declined | Still fits | No longer fits | Stop reason | Time (s) |",
           "| --- | --- | --- | --- | --- | --- | --- | --- | --- |", *rows, ""]


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    run = Path(sys.argv[1])
    env = json.loads((run / "environment.json").read_text())
    caps = load(run, "capabilities") or {}
    md = [f"# Results: {run.name}", "",
          "Generated by `scripts/make_figures.py` from `raw/` in this folder; do not edit by hand. "
          "Rerun with `scripts/reproduce.sh` (see `docs/REPRODUCING.md`).", "",
          "## Environment (applies to every number below)", "",
          f"- **Hardware:** {env['hardware']['model']}, {env['hardware']['chip']} "
          f"({env['hardware']['performanceCores']} performance + {env['hardware']['efficiencyCores']} efficiency cores), "
          f"{env['hardware']['memoryGB']} GB memory; {env['hardware']['powerSource']} power; "
          f"Low Power Mode {'on' if env['hardware']['lowPowerMode'] else 'off'}.",
          f"- **Software:** {env['software']['os']}; {env['software']['xcode']}; {env['software']['swift']}; "
          f"Python {env['software']['python']}, matplotlib {env['software']['matplotlib']}.",
          f"- **On-device capabilities:** Apple Intelligence {yes_no(caps.get('appleIntelligence'))}; "
          f"NLContextualEmbedding assets {yes_no(caps.get('contextualEmbeddings'))}; speech files "
          f"({caps.get('speechLocale')}) {yes_no(caps.get('speechAssets'))}.",
          f"- **Source:** commit `{env['source']['commit'][:12]}`"
          + (" **with uncommitted changes**" if env["source"]["dirty"] else "") + "; `glade-harness` release build.",
          f"- **Captured:** {env['capturedAt']}.", ""]
    for f in (fig_leak, fig_safety, fig_embedding, fig_perf, fig_audio, table_replay):
        f(run, md)
    (run / "summary.md").write_text("\n".join(md))
    print(f"wrote {run / 'summary.md'} and {run / 'figures'}")


if __name__ == "__main__":
    main()
