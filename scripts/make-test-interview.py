"""Generates a synthetic two-speaker interview with macOS `say` (Fixtures/audio).

Writes two-speaker-interview.wav (16 kHz mono) and two-speaker-interview.json
with the ground-truth turns (speaker, text, start, end). Run with python3 -I.
"""
import json, os, subprocess, sys, tempfile, wave

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Fixtures", "audio")
VOICES = {"Interviewer": "Samantha (English (US))", "Participant": "Daniel (English (UK))"}
TURNS = [
    ("Interviewer", "Thanks for talking with me today. Could you start by describing the course you teach?"),
    ("Participant", "Sure. My name is Marcus Bell, and I teach introductory statistics at Harbor Point College in Tacoma. Most of my students are first year nursing majors."),
    ("Interviewer", "What software do your students use for the data analysis?"),
    ("Participant", "We are supposed to use SPSS because the college licenses it, but the license only works on the lab computers. So I started exporting everything to spreadsheets so students could work from home."),
    ("Interviewer", "How do students feel when they first see the statistics part of the course?"),
    ("Participant", "Honestly, a lot of them are scared of it. I pair the nervous ones with a partner, and by the midterm most of that fear turns into curiosity."),
    ("Interviewer", "And where do AI tools come into this?"),
    ("Participant", "Some students paste regression output into a chatbot. Sometimes the explanation is good, and sometimes it is confidently wrong, so I ask them to check it against the textbook."),
    ("Interviewer", "Thank you, that is really helpful."),
]
GAP = 0.6  # seconds of silence between turns
RATE = 16000

def render(voice, text, path):
    subprocess.run(["say", "-v", voice, "--data-format=LEI16@16000", "--channels=1", "-o", path, text], check=True)

def main():
    os.makedirs(OUT, exist_ok=True)
    frames, truth, t = [], [], 0.0
    silence = b"\x00\x00" * int(GAP * RATE)
    with tempfile.TemporaryDirectory() as tmp:
        for i, (who, text) in enumerate(TURNS):
            p = os.path.join(tmp, f"{i}.wav")
            render(VOICES[who], text, p)
            with wave.open(p) as w:
                assert w.getframerate() == RATE and w.getnchannels() == 1 and w.getsampwidth() == 2
                data = w.readframes(w.getnframes())
            dur = len(data) / 2 / RATE
            truth.append({"speaker": who, "text": text, "start": round(t, 3), "end": round(t + dur, 3)})
            frames += [data, silence]
            t += dur + GAP
    with wave.open(os.path.join(OUT, "two-speaker-interview.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(frames))
    with open(os.path.join(OUT, "two-speaker-interview.json"), "w") as f:
        json.dump({"voices": VOICES, "turns": truth}, f, indent=1)
    print(f"{len(TURNS)} turns, {t:.1f} s -> {OUT}")

if __name__ == "__main__":
    main()
