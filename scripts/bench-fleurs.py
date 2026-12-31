# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy", "soundfile", "rapidfuzz"]
# ///
"""Run with uv run scripts/bench-fleurs.py. Google FLEURS, CC BY 4.0."""

import argparse
import io
import json
import os
import pathlib
import re
import statistics
import subprocess
import tarfile
import tempfile
import time
import urllib.request
from collections import Counter

import numpy as np
import soundfile as sf
from rapidfuzz.distance import Levenshtein

REV = "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
ROOT = pathlib.Path("build/fleurs")
COUNT = 50


def prepare(locale):
    lang = locale[:2]
    base = f"https://huggingface.co/datasets/google/fleurs/resolve/{REV}/data/{locale}/"
    manifest = ROOT / f"{lang}.json"
    path = ROOT / f"{lang}.wav"
    if manifest.exists() and path.exists():
        return json.loads(manifest.read_text())
    with urllib.request.urlopen(base + "test.tsv", timeout=60) as f:
        rows = [line.decode().strip().split("\t") for line in f]
    refs = {r[1]: r for r in rows}
    pieces, selected, seen = [], [], set()
    with (
        urllib.request.urlopen(base + "audio/test.tar.gz", timeout=90) as stream,
        tarfile.open(fileobj=stream, mode="r|gz") as archive,
    ):
        for member in archive:
            name = member.name.split("/")[-1]
            if name not in refs or not member.isfile():
                continue
            row = refs[name]
            if row[0] in seen:
                continue
            audio, rate = sf.read(
                io.BytesIO(archive.extractfile(member).read()), dtype="float32"
            )
            assert rate == 16000 and audio.ndim == 1
            seen.add(row[0])
            pieces.append(audio)
            selected.append(
                {"id": row[0], "file": name, "text": row[3], "samples": len(audio)}
            )
            if len(selected) == COUNT:
                break
    assert len(selected) == COUNT
    sf.write(path, np.concatenate(pieces), 16000, subtype="PCM_16")
    manifest.write_text(json.dumps(selected, ensure_ascii=False, indent=2))
    print(lang, len(selected), sf.info(path).duration, flush=True)
    return selected


def words(text):
    return re.findall(r"[^\W_]+(?:'[^\W_]+)*", text.casefold().replace("’", "'"))


def run(lang, mode, refs, repeats, beam=4):
    binary = "build/recor-metal-stack"
    home = tempfile.TemporaryDirectory()
    config = pathlib.Path(home.name) / ".config/recor"
    config.mkdir(parents=True)
    (config / "models").symlink_to(pathlib.Path.home() / ".config/recor/models")
    (config / "settings.json").write_text(
        json.dumps({
            "gpu_acceleration": mode in ("metal", "import"),
            "beam_width": beam,
            "auto_enhance_on_stop": False,
        })
    )
    env = dict(os.environ, RECOR_HOME=home.name, RECOR_METAL_STATS="1")
    cmd = [
        binary,
        "import" if mode == "import" else "transcribe",
        str(ROOT / f"{lang}.wav"),
        "--lang",
        lang,
        "--json",
    ]
    if mode != "import":
        cmd.extend(["--beam", str(beam)])
    if mode in ("metal", "cpu"):
        cmd.append("--fast")
    reference = words(" ".join(r["text"] for r in refs))
    times, errors, jobs = [], [], []
    for i in range(repeats):
        start = time.perf_counter()
        p = subprocess.run(cmd, check=True, capture_output=True, env=env)
        times.append(round(time.perf_counter() - start, 3))
        data = json.loads(p.stdout)
        samples = sum(r["samples"] for r in refs)
        if mode == "import":
            rec = data["recordings"][0]
            assert rec["samples"] == samples
            assert (config / "audio" / (rec["id"] + ".m4a")).stat().st_size > 0
            text = " ".join(line["text"] for line in data["transcript"])
        else:
            assert abs(data["audio_seconds"] - samples / 16000) < 0.001
            text = data["text"]
        ops = Levenshtein.editops(reference, words(text))
        errors.append(len(ops))
        counts = Counter(op.tag for op in ops)
        suffix = "" if beam == 4 else f"-beam{beam}"
        (ROOT / f"{lang}-{mode}{suffix}-{i}.output.json").write_bytes(p.stdout)
        jobs.append(p.stderr.decode().strip())
        print(lang, mode, beam, times[-1], errors[-1], jobs[-1], flush=True)
    home.cleanup()
    return {
        "lang": lang,
        "mode": mode,
        "beam": beam,
        "seconds": samples / 16000,
        "times": times,
        "median": statistics.median(times),
        "reference_words": len(reference),
        "edits": errors,
        "wer": [round(100 * e / len(reference), 2) for e in errors],
        "gpu": jobs,
        "last_edit_counts": dict(counts),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--imports", action="store_true", help="Time macOS imports through note and audio storage")
    group.add_argument("--beams", action="store_true", help="Compare fast Metal beam widths 1 to 4")
    args = parser.parse_args()
    ROOT.mkdir(parents=True, exist_ok=True)
    sets = {locale[:2]: prepare(locale) for locale in ["nl_nl", "en_us"]}
    results = []
    modes = ["metal"] if args.beams else ["metal", "cpu", "default"]
    report = ROOT / ("beams.json" if args.beams else "results.json")
    if args.imports:
        modes = ["import"]
        report = ROOT / "imports.json"
    for mode in modes:
        for lang, refs in sets.items():
            for beam in (range(1, 5) if args.beams else [4]):
                results.append(run(lang, mode, refs, 1 if mode == "default" else 3, beam))
                report.write_text(json.dumps(results, indent=2))
