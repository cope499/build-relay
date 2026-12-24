#!/bin/bash
# Mac 側・1回だけ: アプリを組み、暗号化して各台へ渡す。
# 公開ログにソースの断片を出さないよう、コンパイラの出力は暗号化して返す。
set -euo pipefail
umask 077
root=$PWD; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
printf '%s' "$AGE_PRIVATE_KEY" >"$work/key"; unset AGE_PRIVATE_KEY
relay=$(age-keygen -y "$work/key")
mkdir "$work/src"; age -d -i "$work/key" source.age | tar -xzf - -C "$work/src"
cd "$work/src/Tools/RenderProbe"
if ! { xcodegen generate --quiet --spec project.yml && xcodebuild -quiet -project RenderProbe.xcodeproj \
  -scheme RenderProbe -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$work/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build; } >"$work/log" 2>&1; then
  age -r "$RESULT_TO" -o "$root/build-log.age" "$work/log"
  echo "build failed: farm.py fetch で build-log を読む"; exit 1
fi
tar -czf - -C "$work/dd/Build/Products/Release-iphonesimulator" RenderProbe.app | age -r "$relay" -o "$root/app.age"
echo "build ok seconds=$SECONDS"
