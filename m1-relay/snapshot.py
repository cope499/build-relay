#!/usr/bin/env python3
"""Package two immutable Git snapshots; restore only the pinned worktree."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess as sp
import tarfile
import tempfile

HEAD = "204f83d82b35c24ee04e455cf2300ee6a3c12e9d"
HEAD_TREE = "3e32fca7ef84032269426f741746d906b0dfa6a9"
BASE = "c237a9c631760c642205ae454ded431d29597603"
BASE_TREE = "6ea11129de405d700e47684b2a7a1f1ab0ea6cb3"
PINS = ((HEAD, HEAD_TREE), (BASE, BASE_TREE))
PACK_MEMBER = "snapshots.pack"
MAX_BYTES = 64 * 1024 * 1024


def check(condition, message):
    if not condition:
        raise ValueError(message)


def git(repo, *args, **kwargs):
    # Do not inherit alternate object directories, gitlink substitutions,
    # replace refs, filters, global includes, hooks or a caller's index.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_NO_REPLACE_OBJECTS="1", GIT_TERMINAL_PROMPT="0")
    return sp.run(["git", "-c", "core.hooksPath=/dev/null", "-c",
                   "gc.auto=0", "-C", str(repo), *args], env=env,
                  check=True, **kwargs)


def output(repo, *args):
    return git(repo, *args, stdout=sp.PIPE).stdout.decode().strip()


def inventory(repo):
    objects = set()
    for commit, tree in PINS:
        check(output(repo, "rev-parse", commit + "^{tree}") == tree,
              "Snapshot pin mismatch")
        objects.update((commit, tree))
        items = git(repo, "ls-tree", "-rzt", tree, stdout=sp.PIPE).stdout.split(b"\x00")
        for item in filter(None, items):
            meta = item.split(b"\t", 1)[0].decode().split()
            check(meta[0] in ("040000", "100644", "100755") and
                  meta[1] in ("tree", "blob"), "Unsupported tree member")
            objects.add(meta[2])
    return objects


def pack(repo, dest):
    # Writes a plaintext tar-stream to PRIVATE temporary space only.
    # No .git directory, config, hooks, remote URLs, working files or ancestors.
    ids = inventory(repo)
    with tempfile.TemporaryFile() as f:
        git(repo, "pack-objects", "--stdout", stdout=f,
            input=("\n".join(sorted(ids)) + "\n").encode())
        size = f.tell()
        check(0 < size <= MAX_BYTES, "Snapshot too large")
        f.seek(0)
        with tarfile.open(fileobj=dest, mode="w|gz") as t:
            info = tarfile.TarInfo(PACK_MEMBER)
            info.size = size
            info.mode = 0o600
            t.addfile(info, f)


def restore(archive, target):
    # Never call tar.extract* on a decrypted archive; import just a Git pack
    # into a NEW repository so config/hooks never come from the payload.
    target = Path(target)
    target.mkdir(mode=0o700, parents=False, exist_ok=False)
    git(target, "init", "--quiet", "--template=")
    with tarfile.open(archive, "r|gz") as t:
        info = t.next()
        check(info and info.name == PACK_MEMBER and info.isfile()
              and 0 < info.size <= MAX_BYTES, "Invalid snapshot archive")
        with tempfile.TemporaryFile() as f:
            with t.extractfile(info) as src:
                shutil.copyfileobj(src, f)
            check(f.tell() == info.size and not t.next(), "Unexpected archive member")
            f.seek(0)
            git(target, "index-pack", "--stdin", stdin=f, stdout=sp.DEVNULL)
    (target / ".git/shallow").write_text(HEAD + "\n" + BASE + "\n")
    expected = inventory(target)
    actual = set(output(target, "cat-file", "--batch-check=%(objectname)",
                        "--batch-all-objects").splitlines())
    check(expected == actual, "Unexpected object inventory")
    git(target, "fsck", "--strict", "--no-dangling", "--no-reflogs", HEAD, BASE)
    git(target, "checkout", "--quiet", "--detach", HEAD)
    check(output(target, "rev-parse", "HEAD") == HEAD, "Incorrect checkout")
    check(output(target, "diff", "--name-only", HEAD) == "", "Unclean checkout")
    for path in ("Config", "PublicMusicShell", "Tests/MusicShellM1"):
        check((target / path).is_dir(), "Missing M1 inputs")
    check((target / "Tests/MusicShellM1/audit_archive.py").is_file(), "Missing audit")


if __name__ == "__main__":
    import sys
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(required=True, dest="operation")
    write = sub.add_parser("pack")
    write.add_argument("repo")
    read = sub.add_parser("restore")
    read.add_argument("archive")
    read.add_argument("target")
    args = p.parse_args()
    if args.operation == "pack":
        pack(args.repo, sys.stdout.buffer)
    else:
        restore(args.archive, args.target)
