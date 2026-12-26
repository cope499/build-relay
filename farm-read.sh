#!/bin/bash
# 描かずに、Vision の読み取り（場面の見出し・文字・顔・人物・前景・水平線）だけを返す。
#   farm-read.sh <age identity>   （farm-shard.sh から呼ばれる。RESULT_TO, SHARD が要る）
set -euo pipefail
umask 077
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/in" "$work/set/_farm" out
xcrun -sdk macosx swiftc -O scene-reader.swift -o "$work/reader"
for pack in cases-"$SHARD"-*.age; do age -d -i "$1" "$pack" | tar -xzf - -C "$work/in"; rm -f "$work/in/manifest.json"; done
bad=0; "$work/reader" "$work/in" "$work/set" >"$work/set/_farm/read-$SHARD.txt" 2>&1 || bad=1
tar -czf - -C "$work/set" . | age -r "$RESULT_TO" -o "out/shard-$SHARD.age"
echo "shard=$SHARD seconds=$SECONDS bad=$bad"; exit $bad
