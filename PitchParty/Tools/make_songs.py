#!/usr/bin/env python3
"""Writes the built-in songs (all public-domain tunes) as UltraStar charts.

    python3 PitchParty/Tools/make_songs.py

Each line of a song is (lyrics, notes). Lyrics are split into syllables on
spaces and hyphens, one per note. Notes are NAME:LENGTH in sixteenths
(4 = a quarter note); R:LENGTH is a rest; a trailing * makes a golden note.
Writes PitchParty/Songs/*.txt.
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "Songs"
SEMITONES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def midi(name):
    letter, rest = name[0], name[1:]
    accidental = 0
    while rest[0] in "#b":
        accidental += 1 if rest[0] == "#" else -1
        rest = rest[1:]
    return 12 * (int(rest) + 1) + SEMITONES[letter] + accidental


def syllables(lyrics):
    out = []
    for wi, word in enumerate(lyrics.split()):
        for si, syl in enumerate(word.split("-")):
            out.append((" " if si == 0 and wi > 0 else "") + syl)
    return out


def write(filename, title, credit, bpm, lines):
    rows = [f"#TITLE:{title}", f"#ARTIST:{credit}", "#LANGUAGE:English", "#AUDIO:SYNTH",
            f"#BPM:{bpm}", f"#GAP:{round(4 * 60000 / bpm) + 500}"]
    beat = 0
    for li, (lyrics, notes) in enumerate(lines):
        syls = syllables(lyrics)
        tokens = notes.split()
        sung = [t for t in tokens if not t.startswith("R:")]
        assert len(sung) == len(syls), f"{title}, line {li + 1}: {len(syls)} syllables for {len(sung)} notes"
        if li > 0:
            rows.append(f"- {beat}")
        for token in tokens:
            golden = token.endswith("*")
            name, length = token.rstrip("*").split(":")
            length = int(length)
            if name != "R":
                # Stop each note a little early so repeated notes are heard separately.
                held = length - 1 if length > 2 else length
                rows.append(f"{'*' if golden else ':'} {beat} {held} {midi(name) - 60} {syls.pop(0)}")
            beat += length
    rows.append("E")
    OUT.mkdir(exist_ok=True)
    (OUT / filename).write_text("\n".join(rows) + "\n")
    print("wrote", filename, f"({beat * 15 / bpm:.0f}s)")


TWINKLE_A = ("C4:4 C4:4 G4:4 G4:4 A4:4 A4:4 G4:8*", "F4:4 F4:4 E4:4 E4:4 D4:4 D4:4 C4:8*")
TWINKLE_B = "G4:4 G4:4 F4:4 F4:4 E4:4 E4:4 D4:8"

write("twinkle.txt", "Twinkle, Twinkle, Little Star", "Traditional", 100, [
    ("Twin-kle twin-kle lit-tle star", TWINKLE_A[0]),
    ("How I won-der what you are", TWINKLE_A[1]),
    ("Up a-bove the world so high", TWINKLE_B),
    ("Like a dia-mond in the sky", TWINKLE_B),
    ("Twin-kle twin-kle lit-tle star", TWINKLE_A[0]),
    ("How I won-der what you are", TWINKLE_A[1]),
])

write("brother-john.txt", "Brother John (Frère Jacques)", "Traditional", 110, [
    ("Are you sleep-ing", "C4:4 D4:4 E4:4 C4:4"),
    ("Are you sleep-ing", "C4:4 D4:4 E4:4 C4:4"),
    ("Bro-ther John", "E4:4 F4:4 G4:8*"),
    ("Bro-ther John", "E4:4 F4:4 G4:8*"),
    ("Mor-ning bells are ring-ing", "G4:2 A4:2 G4:2 F4:2 E4:4 C4:4"),
    ("Mor-ning bells are ring-ing", "G4:2 A4:2 G4:2 F4:2 E4:4 C4:4"),
    ("Ding dang dong", "C4:4 G3:4 C4:8"),
    ("Ding dang dong", "C4:4 G3:4 C4:8*"),
])

JINGLE_1 = ("Jin-gle bells jin-gle bells", "E4:4 E4:4 E4:8 E4:4 E4:4 E4:8")
JINGLE_2 = ("Jin-gle all the way", "E4:4 G4:4 C4:6 D4:2 E4:16*")
write("jingle-bells.txt", "Jingle Bells", "James Lord Pierpont", 120, [
    JINGLE_1,
    JINGLE_2,
    ("Oh what fun it is to ride", "F4:4 F4:4 F4:6 F4:2 F4:4 E4:4 E4:4"),
    ("In a one-horse o-pen sleigh hey", "E4:2 E4:2 E4:4 D4:4 D4:4 E4:4 D4:8 G4:8*"),
    JINGLE_1,
    JINGLE_2,
    ("Oh what fun it is to ride", "F4:4 F4:4 F4:6 F4:2 F4:4 E4:4 E4:4"),
    ("In a one-horse o-pen sleigh", "E4:2 E4:2 G4:4 G4:4 F4:4 D4:4 C4:16*"),
])

write("merry-christmas.txt", "We Wish You a Merry Christmas", "Traditional", 140, [
    ("We wish you a mer-ry Christ-mas", "D4:4 G4:4 G4:2 A4:2 G4:2 F#4:2 E4:4 E4:4"),
    ("We wish you a mer-ry Christ-mas", "E4:4 A4:4 A4:2 B4:2 A4:2 G4:2 F#4:4 D4:4"),
    ("We wish you a mer-ry Christ-mas", "D4:4 B4:4 B4:2 C5:2 B4:2 A4:2 G4:4 E4:4"),
    ("And a hap-py new year", "D4:2 D4:2 E4:4 A4:4 F#4:4 G4:8*"),
    ("Good ti-dings we bring", "D4:4 G4:4 G4:4 G4:4 F#4:8"),
    ("To you and your kin", "F#4:4 G4:4 F#4:4 E4:4 D4:8"),
    ("Good ti-dings for Christ-mas", "A4:4 B4:4 A4:4 G4:4 D5:4 D4:4"),
    ("And a hap-py new year", "D4:2 D4:2 E4:4 A4:4 F#4:4 G4:12*"),
])

write("happy-birthday.txt", "Happy Birthday to You", "Traditional", 100, [
    ("Hap-py birth-day to you", "C4:3 C4:1 D4:4 C4:4 F4:4 E4:8"),
    ("Hap-py birth-day to you", "C4:3 C4:1 D4:4 C4:4 G4:4 F4:8"),
    ("Hap-py birth-day dear sing-er", "C4:3 C4:1 C5:4 A4:4 F4:4 E4:4 D4:8*"),
    ("Hap-py birth-day to you", "Bb4:3 Bb4:1 A4:4 F4:4 G4:4 F4:12*"),
])
