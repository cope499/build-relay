#!/usr/bin/env bash
# Run on Muse's PRIVATE workstation. Only age ciphertext goes into the relay.
set -euo pipefail
umask 077
[[ $# == 2 ]] || { echo 'Usage: prepare.sh PRIVATE_SOURCE_REPO RELAY_REPO' >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$1" && pwd -P)"
relay="$(cd "$2" && pwd -P)"
[[ "$repo" != "$relay" && "$(git -C "$relay" symbolic-ref --short HEAD)" == "m1-relay-verify" ]] ||
  { echo 'Expected distinct private checkout and relay on m1-relay-verify' >&2; exit 2; }
[[ "$(git -C "$repo" rev-parse --show-toplevel)" == "$repo" && "$(git -C "$relay" rev-parse --show-toplevel)" == "$relay" ]] ||
  { echo 'Pass repository roots, not subdirectories' >&2; exit 2; }
matches_origin() {
  case "$1" in
    "https://github.com/cope499/$2"| "https://github.com/cope499/$2.git"|\
    "git@github.com:cope499/$2"| "git@github.com:cope499/$2.git"|\
    "ssh://git@github.com/cope499/$2"| "ssh://git@github.com/cope499/$2.git") return 0 ;;
    *) return 1 ;;
  esac
}
# Require exactly one correct expanded origin; do not print potentially
# credential-bearing URLs. Never add or change operator remotes here.
matches_origin "$(git -C "$repo" remote get-url --all origin)" speed-volume &&
matches_origin "$(git -C "$relay" remote get-url --all origin)" build-relay &&
matches_origin "$(git -C "$relay" remote get-url --push --all origin)" build-relay ||
  { echo 'Check private source and relay fetch/push origins' >&2; exit 2; }
: "${M1_AGE_RECIPIENT:?Supply the existing TestFlight age PUBLIC recipient}"
case "$M1_AGE_RECIPIENT" in age1*) ;; *) echo 'Expected native age PUBLIC recipient' >&2; exit 2;; esac
head="$(git -C "$repo" rev-parse --verify "refs/remotes/origin/astra/music-shell-m1^{commit}")"
[[ "$head" == "5bdabaa2e59faaf069f845c1c7835516a5e5df6b" ]] ||
  { echo 'PR #85 head moved; review and update pins privately first' >&2; exit 1; }
mkdir -p "$relay/m1-verify"
tmp="$(mktemp "$relay/m1-verify/.m1-cipher.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
# Writer key is PUBLIC, private identity is never needed on this path.
# Plaintext is piped directly from git snapshot tar.gz to the reference age CLI.
python3 "$here/snapshot.py" pack "$repo" | age -r "$M1_AGE_RECIPIENT" >"$tmp"
[[ -s "$tmp" ]]
mv -f "$tmp" "$relay/m1-verify/payload.age"
echo 'Ready: m1-verify/payload.age (not committed, pushed or dispatched)'
