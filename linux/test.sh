#!/usr/bin/env bash
# Optionally supply a short English audio file and a phrase it contains.
set -euo pipefail
bin="$(cd "$(dirname "$0")/.." && pwd)/build/recor-linux"
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export RECOR_HOME="$tmp"
unset RECOR_SOURCE OPENAI_API_KEY RECOR_API_KEY

reject() {
    if "$bin" "$@" --json > "$tmp/error.json"; then echo "Unexpected success: $*" >&2; exit 1; fi
    grep -Eq '"ok": *false' "$tmp/error.json"
}

# Help exits 0 for top-level and subcommands.
"$bin" --help | grep -q 'notes clip'
"$bin" notes --help | grep -q 'clip'
"$bin" notes clip --help | grep -q -- '--duration'
"$bin" notes search --help | grep -q -- '--fuzzy'
"$bin" vocab --help | grep -q 'vocabulary'

# Strict argument & unsupported-command rejections.
reject notes list --bogus
reject notes search
reject notes search '   '
reject notes list extra
reject record start
reject config get --bogus
reject import missing.wav --title
reject transcribe missing.wav
reject open
grep -qi 'not supported' "$tmp/error.json"
reject prompt show "Test"
grep -qi 'not supported' "$tmp/error.json"
for beam in 0 9 NaN; do
    reject transcribe missing.wav --beam "$beam"
    grep -q 'beam must' "$tmp/error.json"
done

# Basic notes, --today, latest, fuzzy search, deduplicate, config set and vocab.
id=$("$bin" notes new "Testing Recor")
"$bin" notes list --today | grep -q "$id"
"$bin" notes latest | grep -q 'Testing Recor'
"$bin" notes search Testing | grep -q "$id"
"$bin" notes export "$id" | grep -q 'Testing Recor'
"$bin" notes show "$id" --json | grep -q "$id"

# Synthesize a note with misheard names, echo lines and a real 3s WAV for fuzzy, dedup and clip checks.
python3 - "$tmp" <<'PY'
import json, math, os, struct, sys, wave
tmp = sys.argv[1]
notes_dir = os.path.join(tmp, ".config", "recor", "notes")
audio_dir = os.path.join(tmp, ".config", "recor", "audio")
os.makedirs(notes_dir, exist_ok=True)
os.makedirs(audio_dir, exist_ok=True)

# 3 seconds of mono 16 kHz PCM: 0..1.5s = +0.25, 1.5..3.0s = -0.25
wav_path = os.path.join(audio_dir, "rec-clip-1.wav")
with wave.open(wav_path, "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
    a = struct.pack("<h", int(0.25 * 32767)) * 24000
    b = struct.pack("<h", int(-0.25 * 32767)) * 24000
    w.writeframes(a + b)

note = {
    "id": "note-20261230-120000-000000000001",
    "title": "Weekly Sync",
    "folder": "Meetings",
    "created_at": "2026-12-30T12:00:00+00:00",
    "updated_at": "2026-12-30T12:03:00+00:00",
    "duration_sec": 3,
    "language": "nl",
    "template": "general",
    "user_notes": "",
    "enhanced_notes": "",
    "transcript": [
        {"speaker": "Other", "text": "We gaan morgen naar het kantoor in Velthoven voor de demo.", "start_sec": 0.5, "end_sec": 2.5, "language": "nl"},
        {"speaker": "Me", "text": "Gaan morgen naar kantoor in Velthoven voor demo.", "start_sec": 0.7, "end_sec": 2.7, "language": "nl"},
        {"speaker": "Me", "text": "Ja, oké.", "start_sec": 1.2, "end_sec": 1.6, "language": "nl"},
    ],
    "chat": [],
    "recordings": [{"id": "rec-clip-1", "seconds": 3, "samples": 48000}],
}
with open(os.path.join(notes_dir, note["id"] + ".json"), "w") as f:
    json.dump(note, f)
PY

cid="note-20261230-120000-000000000001"
"$bin" notes search "Veldhoven" --fuzzy --json > "$tmp/fuzzy.json"
grep -q "$cid" "$tmp/fuzzy.json"
grep -q '"timestamp": "00:00"' "$tmp/fuzzy.json"

"$bin" notes show "$cid" --deduplicate --json > "$tmp/dedup.json"
python3 - "$tmp/dedup.json" "$tmp/.config/recor/notes/$cid.json" <<'PY'
import json, sys
dedup = json.load(open(sys.argv[1]))
orig = json.load(open(sys.argv[2]))
assert len(orig["transcript"]) == 3, "original note on disk must not be modified"
assert len(dedup["transcript"]) == 2, f"expected 2 lines after dedup, got {len(dedup['transcript'])}"
assert dedup["transcript"][1]["text"] == "Ja, oké."
PY

clip_out="$tmp/excerpt.wav"
"$bin" notes clip "$cid" --from 1 --duration 1 --output "$clip_out" --json > "$tmp/clip.json"
grep -q '"sample_rate": 16000' "$tmp/clip.json"
grep -q '"from": 1' "$tmp/clip.json"
python3 - "$clip_out" <<'PY'
import struct, sys, wave
with wave.open(sys.argv[1], "rb") as w:
    assert w.getnchannels() == 1 and w.getframerate() == 16000 and w.getnframes() == 16000
    s = struct.unpack("<16000h", w.readframes(16000))
    assert abs(s[100] / 32768.0 - 0.25) < 0.01
    assert abs(s[12000] / 32768.0 + 0.25) < 0.01
PY

# Clip must refuse existing output, reversed, negative, out-of-range, and both --to and --duration.
reject notes clip "$cid" --from 0 --duration 1 --output "$clip_out"
reject notes clip "$cid" --from 2 --to 1 --output "$tmp/bad1.wav"
reject notes clip "$cid" --from -1 --duration 1 --output "$tmp/bad2.wav"
reject notes clip "$cid" --from 2 --duration 5 --output "$tmp/bad3.wav"
reject notes clip "$cid" --from 0 --to 1 --duration 1 --output "$tmp/bad4.wav"
reject notes clip missing-note --from 0 --duration 1 --output "$tmp/bad5.wav"

# Vocab & config set.
"$bin" vocab add "Nordveld Systems" | grep -q "Nordveld Systems"
"$bin" vocab list --json | grep -q "Nordveld Systems"
"$bin" vocab remove "Nordveld Systems" | grep -q "Removed"
"$bin" config set beam_width 2 | grep -q '"beam_width": 2'
reject config set beam_width 9

if [[ $# == 2 ]]; then
    cp -R "$HOME/.config/recor/models" "$tmp/.config/recor/"
    "$bin" transcribe "$1" --lang en --beam 4 > "$tmp/transcript"
    grep -Fiq -- "$2" "$tmp/transcript"
    "$bin" import "$1" --title Sample --lang en --json > "$tmp/import.json"
    grep -Fiq -- "$2" "$tmp/import.json"
    "$bin" notes search "$2" | grep -q Sample
fi
echo 'Recor checks passed'
