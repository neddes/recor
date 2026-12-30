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
reject notes list --bogus
reject notes search
reject notes search '   '
reject notes list extra
reject record start
reject config get --bogus
reject import missing.wav --title
reject transcribe missing.wav
for beam in 0 9 NaN; do
    reject transcribe missing.wav --beam "$beam"
    grep -q 'beam must' "$tmp/error.json"
done
id=$("$bin" notes new "Testing Recor")
"$bin" notes search Testing | grep -q "$id"
"$bin" notes export "$id" | grep -q 'Testing Recor'
"$bin" notes show "$id" --json | grep -q "$id"
if [[ $# == 2 ]]; then
    cp -R "$HOME/.config/recor/models" "$tmp/.config/recor/"
    "$bin" transcribe "$1" --lang en --beam 4 > "$tmp/transcript"
    grep -Fiq -- "$2" "$tmp/transcript"
    test "$("$bin" notes list | wc -l)" -eq 1
    "$bin" import "$1" --title Sample --lang en --json > "$tmp/import.json"
    grep -Fiq -- "$2" "$tmp/import.json"
    "$bin" notes search "$2" | grep -q Sample
fi
echo 'Recor checks passed'
