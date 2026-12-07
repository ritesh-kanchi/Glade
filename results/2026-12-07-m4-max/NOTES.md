# Notes on this run

- The run started at 2026-12-07T20:38:46+00:00 from commit `fd41caa` with a clean tree.
- All five audio-import runs failed in that pass because the Mac's screen
  locked during the run: audio import writes the recording's word times with
  complete file protection, which macOS refuses while locked. They were rerun
  with the Mac unlocked (run 1 finished at 2026-12-07T20:54:47Z), using the same release build of
  the same commit on the same machine; `raw/audio-import-run*.json` and
  `logs/audio-import-run*.txt` are from the rerun. `scripts/reproduce.sh` now
  checks for a locked screen and skips audio import with a message instead.
