# M1 archive relay: operator handoff (PR #85)

## What this verifies

Two independent macOS jobs must pass: **SpeedVolume** and **MOTIVE**. Each job restores the same immutable source, runs XcodeGen, archives a Release generic iOS device product **without signing**, then runs that snapshot's original `Tests/MusicShellM1/audit_archive.py`. The MOTIVE audit pins its present provisional ID. No private-repository CI run, profile, App Store Connect key, signing, export, TestFlight upload or change to the release workflow is involved. A green job is unsigned-archive evidence, not a signed/device/MusicKit entitlement check.

|Input|Pin|
|---|---|
|Source repository / PR|private `cope499/speed-volume` #85, head `astra/music-shell-m1`, base branch `music-shell`|
|Source commit| `204f83d82b35c24ee04e455cf2300ee6a3c12e9d` |
|Source Git tree| `3e32fca7ef84032269426f741746d906b0dfa6a9` |
|Auditor baseline commit| `c237a9c631760c642205ae454ded431d29597603` |
|Baseline Git tree| `6ea11129de405d700e47684b2a7a1f1ab0ea6cb3` |

A stale branch name, a release payload, or a `git archive` of source alone is **not** equivalent. The auditor uses real `git diff`, `git ls-tree`, and `git show` for the two commits. The verification pack carries exactly both commits, their trees and all tracked blobs (including `Config/`, `PublicMusicShell/`, and `Tests/MusicShellM1/`), not unrelated history, untracked files, remotes, hooks, signing material or a preconfigured .git. It restores a shallow repository in temporary private runner space; checks both pins, object inventory and integrity before checking out the private code. Rework both the source and audit baseline pins under review if #85 changes; do not replace one with a mutable branch.

## Apply and run (Muse only)

1. Review/merge the tooling into **`build-relay:m1-relay-verify`**, not `main`. Never merge this PR to `main`: the existing `build.yml` handles **every** push to `main`, regardless of filename. The M1 workflow triggers only for a push changing **`m1-verify/payload.age`** on the named verification branch; the tools-only merge is not an archive request. No dispatch/default-branch registration needed. Keep this branch writable only by trusted operators; do not run it with an untrusted project/script change.
2. On the **private** packaging machine, update the already authenticated source clone's `refs/remotes/origin/astra/music-shell-m1` from its real origin (git fetch only, no CI); update a separate relay checkout to the reviewed `m1-relay-verify` tip. Git, Python 3 and native age are required on that machine. Use the **same public age recipient used by the TestFlight packager** (not the decryption identity, not an invented recipient); verify it against that trusted setup. The standard existing `AGE_PRIVATE_KEY` Actions secret on the relay is used only for decryption; never print/copy key material into a repo, PR or issue, or run with shell tracing/debug enabled.
3. With the existing recipient exported as `M1_AGE_RECIPIENT` and absolute paths in `PRIVATE_CHECKOUT` / `RELAY_CHECKOUT`:

   ```sh
   (
   set -eu
   cd "$RELAY_CHECKOUT"
   git switch m1-relay-verify
   git pull --ff-only origin m1-relay-verify
   initial=$(git status --porcelain)
   test -z "$initial"
   bash m1-relay/prepare.sh "$PRIVATE_CHECKOUT" "$RELAY_CHECKOUT"
   git add -- m1-verify/payload.age
   staged=$(git diff --cached --name-only)
   test "$staged" = "m1-verify/payload.age"
   git commit -m "Run pinned M1 unsigned archive verification"
   git push origin HEAD:refs/heads/m1-relay-verify
   )
   ```

   The subshell stops on any failed check. The packager verifies the actual fetch source and relay fetch/push origins match exactly the two named repos (canonical GitHub HTTPS or SSH). Use the same approved human/App credentials as the existing Muse relay push (a standard workflow's `GITHUB_TOKEN` push generally does not enqueue another workflow). Do **not** overwrite root `payload.age`, add app/config files, use `git add .`, push `main`, or dispatch the release workflow. A retry may use GitHub's rerun of the same M1 run. If a fresh push is necessary, regenerate the ciphertext from the reviewed pins (age uses fresh randomness).
4. Match the Actions run **M1 unsigned archive audit** to the ciphertext push SHA; check **both** scheme jobs, their archive AND audit step and run conclusion. Record private ledger entries for source SHA, relay SHA, run ID/attempt, time, per-scheme archive/audit and outcome. A missing/skipped job, a canceled run, or green archive without green audit is not a pass. No payload or key is delivered by this tooling PR; Muse alone applies the branch, prepares the encrypted payload and initiates the actual run.
5. Public output contains step outcomes and fixed summary values only. Raw Xcode, project generation and Python diagnostics (which could include private snippets), generated project, archive and full audit evidence remain in the ephemeral runner and are removed, not attached or cached. On failure use the failed stage and scheme to rerun on a private authorized Mac for full logs; do not enable public debug logging or publish those logs. Do **not** rename the public product to Filpan or change its ID here; that follows successful verification in a separate change.

## Offline rehearsal

`python3 m1-relay/test_local.py` exercises Git + real age with disposable keys and two synthetic snapshots; it verifies archive arguments, options, failure propagation and log containment with **mock** Xcode/audit commands (not an iOS build). Requires git, Python 3, age and age-keygen. No source or private development credentials are needed; does not push, dispatch, sign or upload. XcodeGen, real Xcode device archives and private auditor against those archives remain for the relay run.
