#!/bin/bash
# Mac 側・各台: 組み済みのアプリで、受け持ちのケースを run-batch.sh に描かせる。
# run-batch.sh は書き換えない。xcodegen と xcodebuild を代役に替え、ビルドだけを省く。
set -euo pipefail
umask 077
root=$PWD; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$root/out" "$work/src" "$work/app" "$work/bin" "$work/set"
printf '%s' "$AGE_PRIVATE_KEY" >"$work/key"; unset AGE_PRIVATE_KEY
[ "$(cat mode)" != read ] || { bash farm-read.sh "$work/key"; exit; }
age -d -i "$work/key" source.age | tar -xzf - -C "$work/src"
age -d -i "$work/key" app.age | tar -xzf - -C "$work/app"
export PROBE_SOURCE FARM_PROBE="$work/src/Tools/RenderProbe" FARM_APP="$work/app/RenderProbe.app"
PROBE_SOURCE=$(cat "$work/src/SOURCE")
if [ -f "$work/src/project.yml" ]; then export PROBE_WAIT=6000; fi        # 再生画面の検査は、何曲も描く。レコードの画面も入って20分を超える（中の見張りは1260秒）
printf '#!/bin/bash\nexit 0\n' >"$work/bin/xcodegen"
cat >"$work/bin/xcodebuild" <<'SH'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -derivedDataPath ] && dd=$2; shift; done
to="${dd:?}/Build/Products/Release-iphonesimulator"; mkdir -p "$to" && cp -R "$FARM_APP" "$to/"
SH
chmod +x "$work/bin/"*; export PATH="$work/bin:$PATH"
if [ -z "${PROBE_DEVICE:-}" ]; then
  for d in "iPhone 17 Pro" "iPhone 16 Pro"; do
    if xcrun simctl list devices available | grep -q "$d ("; then PROBE_DEVICE=$d; break; fi
  done
fi
export PROBE_DEVICE; [ -n "${PROBE_DEVICE:-}" ] || { echo "1206x2622 の端末が無い"; exit 1; }

# 結果はいったんこの台だけの鍵で受け、JPGに縮めてから、手元の鍵に向けて包み直す。
age-keygen -o "$work/own" 2>/dev/null; own=$(age-keygen -y "$work/own")
draw="$FARM_PROBE/run-batch.sh"; [ "$(cat mode)" != quick ] || draw="$root/farm-quick.sh"
jobs=()
for pack in cases-"$SHARD"-*.age; do
  lane=${pack%.age}; mkdir "$work/$lane"
  bash "$draw" "$pack" "$work/key" "$own" "$work/$lane" >"$work/$lane/log.txt" 2>&1 & jobs+=($!)
done
bad=0; for j in "${jobs[@]}"; do wait "$j" || bad=1; done

slim() {  # <result.age>
  local id t; id=$(basename "$1" .result.age); t="$work/set/$id"; mkdir "$t" "$t/raw"
  age -d -i "$work/own" "$1" | tar -xzf - -C "$t/raw"
  mv "$t"/raw/original.* "$t"/raw/*.json "$t/"
  for k in canvas.rgb.gz jacket.rgb.gz beside.rgb.gz longer.rgb.gz; do [ ! -f "$t/raw/$k" ] || mv "$t/raw/$k" "$t/"; done
  sips -s format jpeg -s formatOptions 88 "$t/raw/screen.png" --out "$t/E.jpg" >/dev/null
  if [ -f "$t/raw/composed.png" ]; then sips -s format jpeg -s formatOptions 88 "$t/raw/composed.png" --out "$t/C.jpg" >/dev/null; fi
  for f in "$t"/raw/shot-film-*.jpeg; do [ ! -f "$f" ] || sips --resampleWidth 402 -s formatOptions 80 "$f" --out "$t/$(basename "$f" .jpeg).jpg" >/dev/null; done      # 動きの確認用の連続したコマ
  for f in "$t"/raw/shot-*.png; do [ ! -f "$f" ] || sips -s format jpeg -s formatOptions 88 "$f" --out "$t/$(basename "$f" .png).jpg" >/dev/null; done
  for s in E C; do if [ -f "$t/raw/bottom/$s.png" ]; then mv "$t/raw/bottom/$s.png" "$t/bottom-$s.png"; fi; done
  rm -rf "$t/raw"
}
for f in "$work"/cases-*/*.result.age; do [ -f "$f" ] || continue; slim "$f" || { echo "case=$(basename "$f" .result.age) slim failed"; bad=1; }; done
mkdir "$work/set/_farm"
for d in "$work"/cases-*/; do
  n=$(basename "$d"); for k in batch-status.json batch-timing.json log.txt; do if [ -f "$d$k" ]; then cp "$d$k" "$work/set/_farm/$n-$k"; fi; done
done
tar -czf - -C "$work/set" . | age -r "$RESULT_TO" -o "$root/out/shard-$SHARD.age"
echo "shard=$SHARD seconds=$SECONDS bad=$bad"
exit $bad
