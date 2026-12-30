#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=$PWD/build
mkdir -p "$dest"
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
mkdir -p "$work/src" "$work/pkg"
cp -R pkg/tinyasr "$work/pkg/"
cp src/{notes,clock,ai,recordings,download}.blood linux/*.blood "$work/src/"
sed 's/macui\.HotkeyBinding/HotkeyBinding/g' src/settings.blood > "$work/src/settings.blood"
cd "$work"
sed -i "s/let _ = macui.try_remove_file(part)/std.sys.Fs.remove(part) catch { std.sys.IoError { .. } => {} }/" src/download.blood
sed -i '/macos: Link/i\        linux: Link { libs: ["openblas"] }' pkg/tinyasr/package.blood
echo 'Workspace { toolchain: "0.0.26", members: [".", "pkg/tinyasr"] }' >workspace.blood
echo 'Package { name: "recor", version: "0.1.0", entry: "recor.main", deps: [Dep { name: "tinyasr", allow_ffi: true }] }' >package.blood
blood build recor.main --opt 3 -o "$dest/recor-linux"
