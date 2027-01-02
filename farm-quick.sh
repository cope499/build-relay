#!/bin/bash
# 速い撮影: run-batch.sh と同じ引数・同じ出力の形で、広げた絵（E）を1回だけ撮る。
# 省くもの: 2回撮って一致を見る確認と、合成した絵（C）。節目の撮影には使わない。
#   farm-quick.sh <pack.age> <age identity> <age recipient> <output folder>   （FARM_PROBE = Tools/RenderProbe）
set -uo pipefail
umask 077
pack=$1; identity=$2; recipient=$3; out=$4; here=$FARM_PROBE
. "$here/host_vision.sh"
bundle=jp.cope499.renderprobe
srgb="/System/Library/ColorSync/Profiles/sRGB Profile.icc"
work=$(mktemp -d); udid=""
trap '[ -z "$udid" ] || xcrun simctl delete "$udid" >/dev/null 2>&1; rm -rf "$work"' EXIT
die() { echo "batch status=setup_failed $1"; exit 2; }
mkdir -p "$out" "$work/in" "$work/state"
age -d -i "$identity" "$pack" | tar -xzf - -C "$work/in" || die "pack"
python3 -I - "$work/in" >"$work/list" <<'PY' || die "manifest"
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
for c in json.load(open(root / "manifest.json"))["cases"]:
    assert hashlib.sha256((root / c["image"]).read_bytes()).hexdigest() == c["sha256"], c["case"]
    print(c["case"], c["image"])
PY
udid=$(xcrun simctl create "farm-quick-$$" "$PROBE_DEVICE") || die "simulator"
xcrun simctl bootstatus "$udid" -b >"$work/boot.log" 2>&1 & boot=$!
build_host_vision || die "host-vision"
wait "$boot" || die "boot"
xcrun simctl install "$udid" "$FARM_APP" || die "install"
if [ -n "${PROBE_WAIT:-}" ]; then xcrun simctl privacy "$udid" grant media-library "$bundle" || die "privacy"; fi      # 許可の確認が前に出ると、再生画面は休止したままになる
box=$(xcrun simctl get_app_container "$udid" "$bundle" data)/Documents/probe
setup=$SECONDS; echo "setup seconds=$setup"

finish() {  # <id> <code> <status> <seconds>
  printf '{"code":%s,"status":"%s","seconds":%s}' "$2" "$3" "$4" >"$work/state/$1"
  echo "case=$1 status=$3 seconds=$4"
}
check() {  # <id> <image> <start>: 撮影の検査と梱包。次の絵の撮影と並んで進む。
  local id=$1 s="$work/$1" code=0 status=ok
  sips --matchTo "$srgb" "$s/raw.png" --out "$s/set/screen.png" >/dev/null &&
    sips -s format bmp "$s/set/screen.png" --out "$s/E.bmp" >/dev/null || { finish "$id" 4 capture_failed $((SECONDS - $3)); return; }
  python3 -I "$here/check_capture.py" "$s/E.bmp" "$s/E.json" "$s/E.bmp" "$s/E.json" "$s/set/diagnosis.json" || code=$?
  python3 -I - "$s/set/diagnosis.json" <<'PY' || code=2
import json, sys
d = json.load(open(sys.argv[1]))
d["quick"] = True; d["repeatable"] = None      # 1回しか撮っていないので、一致したとは言わない
json.dump(d, open(sys.argv[1], "w"), ensure_ascii=False, indent=2, sort_keys=True)
sys.exit(3 if d["status"] in ("vision_failed", "metal_failed") else 0)
PY
  case $code in 0) ;; 3) status=vision_or_metal_failed ;; 4) status=capture_failed ;; *) status=check_failed ;; esac
  cp "$work/in/$2" "$s/set/original.${2##*.}" || { finish "$id" 2 input_failed 0; return; }
  tar -czf - -C "$s/set" . | age -r "$recipient" -o "$out/$id.result.age" || { code=2; status=pack_failed; }
  rm -rf "$s"; finish "$id" "$code" "$status" $((SECONDS - $3))
}
waiting=()
while read -r id image; do
  start=$SECONDS; s="$work/$id"; mkdir -p "$s/set"
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  rm -rf "$box"; mkdir -p "$box"; open_host_vision
  cp "$work/in/$image" "$box/input" || { finish "$id" 2 input_failed 0; continue; }
  for k in scene.json front.grey people.grey beside longer; do [ ! -f "$work/in/$id.$k" ] || cp "$work/in/$id.$k" "$box/$k"; done
  xcrun simctl launch "$udid" "$bundle" >/dev/null </dev/null
  for _ in $(seq 1 "${PROBE_WAIT:-480}"); do
    [ -f "$box/state" ] && break; answer_host_vision
    for ask in "$box"/shot-*.ask; do        # 途中の画面。再生画面の検査だけが頼む
      [ -f "$ask" ] || continue
      kind=png; case "$ask" in */shot-film-*) kind=jpeg ;; esac      # 動きの確認用の連続したコマは多いので軽くする
      xcrun simctl io "$udid" screenshot --type=$kind --mask=ignored "$s/set/$(basename "$ask" .ask).$kind" >/dev/null 2>&1 </dev/null; rm -f "$ask"
    done
    sleep 0.25
  done
  if [ -f "$box/state" ] && [ -f "$box/diagnosis.json" ] &&
     xcrun simctl io "$udid" screenshot --type=png --mask=ignored "$s/raw.png" >/dev/null 2>&1 </dev/null; then
    cp "$box/diagnosis.json" "$s/E.json"
    for k in canvas.rgb jacket.rgb beside.rgb longer.rgb; do [ ! -f "$box/$k" ] || gzip -c "$box/$k" >"$s/set/$k.gz"; done
    if [ ${#waiting[@]} -ge 2 ]; then wait "${waiting[0]}"; waiting=("${waiting[@]:1}"); fi
    check "$id" "$image" "$start" & waiting+=($!)
  else
    finish "$id" 4 capture_failed $((SECONDS - start))
  fi
done <"$work/list"
[ ${#waiting[@]} -eq 0 ] || wait "${waiting[@]}"
python3 -I - "$work/state" "$setup" "$SECONDS" >"$out/batch-status.json" <<'PY'
import json, pathlib, sys
print(json.dumps({"setup_seconds": int(sys.argv[2]), "total_seconds": int(sys.argv[3]),
                  "cases": {p.name: json.loads(p.read_text()) for p in sorted(pathlib.Path(sys.argv[1]).iterdir())}}))
PY
