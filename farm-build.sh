#!/bin/bash
# Mac 側・1回だけ: アプリを組み、暗号化して各台へ渡す。
# 公開ログにソースの断片を出さないよう、コンパイラの出力は暗号化して返す。
set -euo pipefail
umask 077
root=$PWD; mkdir -p out; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
printf '%s' "$AGE_PRIVATE_KEY" >"$work/key"; unset AGE_PRIVATE_KEY
relay=$(age-keygen -y "$work/key")
mkdir "$work/src"; age -d -i "$work/key" source.age | tar -xzf - -C "$work/src"
cd "$work/src/Tools/RenderProbe"
if [ -f "$work/src/project.yml" ]; then        # farm.py run --player: 配信するのと同じ Filpan の的に、検査用の入口だけを足して組む
  cd "$work/src"; mkdir -p JacketSamples        # 見本の絵は検査に要らない
  EXTRA=$(printf '      - %s\n' Sources/ArtworkProbe.swift Tools/RenderProbe/App/HostVision.swift Tools/RenderProbe/Player) \
    perl -0pi -e 's|(  Filpan:\n.*?    sources:\n)|$1$ENV{EXTRA}\n|s' project.yml
  store=; if grep -q FILPAN_STORE project.yml; then store=' FILPAN_STORE'; fi        # 審査に出す形
  build() {
    xcodegen generate --quiet && xcodebuild -quiet -project SpeedVolume.xcodeproj -scheme Filpan -configuration Release -sdk iphonesimulator \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO \
      PRODUCT_NAME=RenderProbe PRODUCT_BUNDLE_IDENTIFIER=jp.cope499.renderprobe SWIFT_ACTIVE_COMPILATION_CONDITIONS="FILPAN_PLAYER_UI MOTIVE_RENDER_PROBE$store" build
  }
else
  build() {
    xcodegen generate --quiet --spec project.yml && xcodebuild -quiet -project RenderProbe.xcodeproj -scheme RenderProbe -configuration Release \
      -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
  }
fi
if ! build >"$work/log" 2>&1; then
  age -r "$RESULT_TO" -o "$root/out/build-log.age" "$work/log"
  echo "build failed: farm.py fetch で build-log を読む"; exit 1
fi
tar -czf - -C "$work/dd/Build/Products/Release-iphonesimulator" RenderProbe.app | age -r "$relay" -o "$root/out/app.age"
echo "build ok seconds=$SECONDS"
