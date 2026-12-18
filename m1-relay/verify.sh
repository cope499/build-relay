#!/usr/bin/env bash
# Only aggregate step status is public. Compiler/audit error text may contain source.
set -euo pipefail
umask 077
case "${SCHEME:?}" in SpeedVolume|MOTIVE) ;; *) exit 2;; esac
case "${1:-}" in generate|archive|audit) ;; *) exit 2;; esac
cd "${M1_TEMP:?}/src"
{
  case "$1" in
    generate)
      xcodegen generate
      ;;
    archive)
      xcodebuild -project SpeedVolume.xcodeproj -scheme "$SCHEME" \
        -configuration Release -destination 'generic/platform=iOS' \
        -derivedDataPath "$M1_TEMP/derived" -archivePath "$M1_TEMP/app.xcarchive" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO 'CODE_SIGN_IDENTITY=' archive
      ;;
    audit)
      args=()
      if [[ "$SCHEME" == MOTIVE ]]; then args+=(--public-id jp.cope499.motive); fi
      # Empty arrays + nounset are not portable to Apple's Bash 3.2.
      python3 Tests/MusicShellM1/audit_archive.py --scheme "$SCHEME" \
        --archive "$M1_TEMP/app.xcarchive" --evidence "$M1_TEMP/evidence" \
        ${args[@]+"${args[@]}"}
      ;;
  esac
} >"$M1_TEMP/$1.log" 2>&1
