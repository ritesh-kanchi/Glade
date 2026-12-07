#!/bin/zsh
# Developer-time only: downloads FluidAudio's offline diarization models
# (pyannote Community-1 segmentation + WeSpeaker + PLDA, Core ML) into the
# GladeImport resource bundle. The app never downloads models at runtime (G2).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=FluidInference/speaker-diarization-coreml
REV=${REV:-main}
DEST=Sources/GladeImport/Resources/DiarizationModels
mkdir -p "$DEST"
python3 -I - "$REPO" "$REV" "$DEST" <<'PY'
import json, os, sys, urllib.request
repo, rev, dest = sys.argv[1:4]
want_dirs = ["Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc"]
want_files = ["plda-parameters.json", "LICENSE", "NOTICE.md", "PROVENANCE.md"]
def tree(path):
    url = f"https://huggingface.co/api/models/{repo}/tree/{rev}/{path}?recursive=true"
    with urllib.request.urlopen(url) as r: return json.load(r)
files = list(want_files)
for d in want_dirs:
    files += [x["path"] for x in tree(d) if x["type"] == "file"]
total = 0
for f in files:
    out = os.path.join(dest, f)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    urllib.request.urlretrieve(f"https://huggingface.co/{repo}/resolve/{rev}/{f}", out)
    total += os.path.getsize(out)
print(f"{len(files)} files, {total/1e6:.1f} MB -> {dest}")
PY
