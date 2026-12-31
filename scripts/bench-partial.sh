#!/bin/bash
# Time live partial decoding on the first five seconds of each eligible FLEURS clip.
# Run scripts/bench-fleurs.py first. Only the temporary sources get instrumented.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R src pkg workspace.blood package.blood "$work/"
for lang in en nl; do
    python3 - "$lang" "$work" <<'PY'
import json, sys, wave
lang, directory = sys.argv[1:]
with wave.open(f'build/fleurs/{lang}.wav') as src, wave.open(f'{directory}/{lang}.wav','wb') as dst:
    dst.setparams(src.getparams())
    for item in json.load(open(f'build/fleurs/{lang}.json')):
        data = src.readframes(item['samples'])
        if item['samples'] >= 80000:
            dst.writeframes(data[:160000])
PY
done
cd "$work"
python3 - <<'PY'
from pathlib import Path
p=Path('src/mac/cli.blood')
s=p.read_text()
a=s.index('    let t2 = std.perf.now_ns()',s.index('priv fn transcribe_file('))
b=s.index('\n}',a)
p.write_text(s[:a]+'''    let pcm = tinyasr.read_wav_16k(path) catch { tinyasr.ModelError { msg } => return err_out(msg, true) }
    let report = ""
    for i in 0u64..(pcm.len() / 80000) {
        let t = tinyasr.Transcriber.new(0, 4)
        for j in 0u64..5 {
            let at = i * 80000 + j * 16000
            t.push(pcm.view_of()[at..at + 16000])
            let start = std.perf.now_ns()
            let txt = t.partial(rec, vad)
            let ns = std.perf.now_ns() - start
            let length = txt.len()
            report.push("$i $j $ns $length\\n")
        }
    }
    (0, report)''' + s[b:])
PY
blood build recor.main --opt 3 --lto full -o "$work/partial"
export RECOR_METAL_STATS=1
export RECOR_HOME="$work/home"
mkdir -p "$RECOR_HOME/.config/recor"
ln -s "$HOME/.config/recor/models" "$RECOR_HOME/.config/recor/models"
for mode in cpu metal; do
    enabled=false
    if [[ $mode == metal ]]; then enabled=true; fi
    echo "{\"gpu_acceleration\":$enabled}" > "$RECOR_HOME/.config/recor/settings.json"
    for lang in en nl; do
        ./partial transcribe "$lang.wav" --lang "$lang" > "$root/build/fleurs/$lang-$mode.partial"
    done
done
cd "$root/build/fleurs"
python3 - <<'PY'
import json, statistics
stats = {}
for lang in ['en', 'nl']:
    for mode in ['cpu', 'metal']:
        rows = [list(map(int, x.split())) for x in open(f'{lang}-{mode}.partial') if x.strip()]
        # Omit the first clip (warm-up) and empty partials.
        result = []
        for j in range(5):
            ms = [ns/1e6 for i, second, ns, length in rows if i and second == j and length]
            result.append(dict(seconds=j+1, n=len(ms), median_ms=round(statistics.median(ms),2) if ms else None))
        stats[f'{lang}-{mode}'] = result
        print(lang, mode, result)
with open('partial.json','w') as f:
    json.dump(stats,f,indent=2)
PY
