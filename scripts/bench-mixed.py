# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy", "soundfile", "rapidfuzz"]
# ///
"""Bilingual Recor import benchmark using spliced Google FLEURS clips (CC BY 4.0)."""
import argparse
import json
import os
from pathlib import Path
import runpy
import statistics
import subprocess
import tempfile
import time
import wave

from rapidfuzz.distance import Levenshtein

fleurs = runpy.run_path(str(Path(__file__).with_name("bench-fleurs.py")))
words = fleurs["words"]
root = Path("build/mixed")
rate = 16000


def splice(name, first, counts):
    # Use disjoint clips for each scenario. Keep original pauses intact.
    clips = {}
    for locale in ("nl_nl", "en_us"):
        lang = locale[:2]
        refs = fleurs["prepare"](locale)
        with wave.open(str(fleurs["ROOT"] / f"{lang}.wav")) as src:
            assert src.getparams()[:3] == (1, 2, rate)
            clips[lang] = [(row, src.readframes(row["samples"])) for row in refs]
    timeline = []
    pos = 0
    with wave.open(str(root / f"{name}.wav"), "wb") as out:
        out.setparams((1, 2, rate, 0, "NONE", ""))
        next_clip = dict(nl=first, en=first)
        languages = ("nl", "en") if first == 0 else ("en", "nl")
        for turn, count in enumerate(counts):
            lang = languages[turn % 2]
            i = next_clip[lang]
            next_clip[lang] += count
            for row, pcm in clips[lang][i:i + count]:
                out.writeframesraw(pcm)
                end = pos + row["samples"]
                timeline.append(dict(row, lang=lang, start=pos / rate, end=end / rate))
                pos = end
    (root / f"{name}.json").write_text(json.dumps(timeline, indent=2))
    return timeline


def score(note, timeline):
    assert note["recordings"][0]["samples"] == sum(c["samples"] for c in timeline)
    lines = note["transcript"]
    assert all(a["start_sec"] <= b["start_sec"] for a, b in zip(lines, lines[1:]))
    ref = words(" ".join(c["text"] for c in timeline))
    hyp = words(" ".join(s["text"] for s in lines))
    missed = []
    for i, c in enumerate(timeline):
        # Majority of overlapping transcript time. A missing clip counts as a miss.
        coverage = {}
        for s in lines:
            overlap = min(c["end"], s["end_sec"]) - max(c["start"], s["start_sec"])
            if overlap > 0:
                lang = s["language"]
                coverage[lang] = coverage.get(lang, 0) + overlap
        if not coverage or max(coverage, key=coverage.get) != c["lang"]:
            missed.append(i)
    edits = Levenshtein.distance(ref, hyp)
    return dict(
        words=len(ref), edits=edits, wer=round(100 * edits / len(ref), 2),
        missed=missed, correct=len(timeline) - len(missed),
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", default="build/recor-metal-stack")
    parser.add_argument("--label", default="current")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--holdout", action="store_true", help="Use separate clips with uneven turn lengths")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    root.mkdir(exist_ok=True, parents=True)
    fleurs["ROOT"].mkdir(exist_ok=True, parents=True)
    if args.holdout:
        scenarios = {"uneven": splice("uneven", 24, [1, 3, 2, 1, 4, 2, 1, 2])}
    else:
        scenarios = {"turns": splice("turns", 0, [1] * 24), "blocks": splice("blocks", 12, [4] * 6)}
    report = {}
    label = args.label + ("-holdout" if args.holdout else "")
    with tempfile.TemporaryDirectory() as home:
        config = Path(home) / ".config/recor"
        config.mkdir(parents=True)
        (config / "models").symlink_to(Path.home() / ".config/recor/models")
        (config / "settings.json").write_text(json.dumps(dict(
            auto_languages=["nl", "en"], mixed_languages=True,
            gpu_acceleration=True, beam_width=4, auto_enhance_on_stop=False)))
        for i in range(args.runs):
            for name, timeline in scenarios.items():
                cmd = [args.binary, "import", str(root / f"{name}.wav"), "--lang", "auto", "--json"]
                start = time.perf_counter()
                raw = subprocess.check_output(cmd, env=dict(os.environ, RECOR_HOME=home))
                elapsed = round(time.perf_counter() - start, 3)
                (root / f"{label}-{name}-{i}.json").write_bytes(raw)
                row = dict(seconds=elapsed, **score(json.loads(raw), timeline))
                results = report.setdefault(name, dict(audio=timeline[-1]["end"], runs=[]))
                results["runs"].append(row)
                results["median"] = statistics.median(r["seconds"] for r in results["runs"])
                print(name, row, flush=True)
                (root / f"{label}-results.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
