#!/usr/bin/env python3
"""Offline rehearsal with throwaway Git history and a one-use age identity.
No access to the app repository, live credentials, the relay, or Actions.
"""
from pathlib import Path
import os
import shutil
import subprocess as sp
import sys
import tarfile
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parent
H = "204f83d82b35c24ee04e455cf2300ee6a3c12e9d"
HT = "3e32fca7ef84032269426f741746d906b0dfa6a9"
B = "c237a9c631760c642205ae454ded431d29597603"
BT = "6ea11129de405d700e47684b2a7a1f1ab0ea6cb3"
NOISY = "FAKE_COMPILER_SOURCE_SNIPPET"
AUDIT = """import argparse, pathlib, subprocess
p=argparse.ArgumentParser()
for k in ("scheme","archive","evidence","public-id"): p.add_argument("--"+k)
a=p.parse_args()
assert a.scheme in ("MOTIVE","SpeedVolume")
assert a.public_id == ("jp.cope499.filpan" if a.scheme == "MOTIVE" else None)
assert pathlib.Path(a.archive,"archived").read_text() == a.scheme
assert subprocess.check_output(["git","show","BASE_PIN:Info.plist"]) == b"unchanged"
subprocess.run(["git","diff","--exit-code","BASE_PIN","HEAD","--","Sources","Info.plist"],check=True)
subprocess.run(["git","diff","--exit-code","HEAD","--","Sources"],check=True)
assert subprocess.check_output(["git","ls-tree","-r","--name-only","BASE_PIN","Sources"]) == b"Sources/Demo.swift\\n"
pathlib.Path(a.evidence).mkdir()
pathlib.Path(a.evidence,"verified").write_text(a.scheme)
print("FAKE_COMPILER_SOURCE_SNIPPET")
"""
FAKE_XCODE = """#!/usr/bin/env python3
import os,pathlib,sys
a=sys.argv[1:]
assert a[-1]=="archive" and "CODE_SIGNING_ALLOWED=NO" in a and "CODE_SIGNING_REQUIRED=NO" in a
assert "CODE_SIGN_IDENTITY=" in a and not any("Provisioning" in x or "authentication" in x or "export" in x for x in a)
assert a[a.index("-destination")+1]=="generic/platform=iOS" and a[a.index("-configuration")+1]=="Release"
assert "AGE_PRIVATE_KEY" not in os.environ and pathlib.Path("SpeedVolume.xcodeproj").is_dir()
p=pathlib.Path(a[a.index("-archivePath")+1]);p.mkdir();(p/"archived").write_text(a[a.index("-scheme")+1])
print("FAKE_COMPILER_SOURCE_SNIPPET", file=sys.stderr)
"""


class Rehearsal(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo = self.root/"private"
        self.relay = self.root/"relay"
        self.scripts = self.root/"test-tools"
        self.keys = self.root/"temporary-identity"
        self.bin = self.root/"mock-bin"
        self.bin.mkdir()
        self.env = os.environ.copy()
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        PATH=str(self.bin)+os.pathsep+self.env["PATH"])
        self.env.pop("AGE_PRIVATE_KEY", None)
        for v in (self.repo, self.relay, self.scripts): v.mkdir()
        self.git(self.repo, "init", "-q")
        self.git(self.repo, "config", "user.email", "fixture@example.invalid")
        self.git(self.repo, "config", "user.name", "Offline fixture")
        (self.repo/"old").write_text("must not enter payload")
        self.commit()
        old = self.git(self.repo, "rev-parse", "HEAD")
        (self.repo/"old").unlink()
        (self.repo/"Sources").mkdir()
        (self.repo/"Sources/Demo.swift").write_text("offline fixture")
        (self.repo/"Info.plist").write_bytes(b"unchanged")
        self.commit()
        base = self.git(self.repo,"rev-parse","HEAD")
        base_tree = self.git(self.repo,"rev-parse","HEAD^{tree}")
        for folder in ("Tests/MusicShellM1","Config","PublicMusicShell"):
            d=self.repo/folder; d.mkdir(parents=True);(d/"included").touch()
        (self.repo/"Tests/MusicShellM1/audit_archive.py").write_text(AUDIT.replace("BASE_PIN",base))
        self.commit()
        self.head = self.git(self.repo,"rev-parse","HEAD")
        head_tree = self.git(self.repo,"rev-parse","HEAD^{tree}")
        self.git(self.repo,"update-ref","refs/remotes/origin/astra/music-shell-m1",self.head)
        (self.repo/"private-untracked").write_text("never transport")
        self.git(self.relay,"init","-q","-b","m1-relay-verify")
        self.git(self.repo,"remote","add","origin","https://github.com/cope499/speed-volume.git")
        self.git(self.relay,"remote","add","origin","git@github.com:cope499/build-relay.git")
        # Replace pins ONLY in disposable copies to use the private entry point
        # unchanged with two public fixture trees. Never inject production pins.
        for name in ("prepare.sh","snapshot.py","verify.sh"):
            data=(TOOLS/name).read_text()
            for x,y in ((H,self.head),(HT,head_tree),(B,base),(BT,base_tree)):
                data=data.replace(x,y)
            (self.scripts/name).write_text(data)
        self.old = old
        self.commit_base = base
        self.run_ok(["age-keygen","-o",str(self.keys)])
        key=self.run_ok(["age-keygen","-y",str(self.keys)]).stdout.decode().strip()
        self.env["M1_AGE_RECIPIENT"]=key
        self.payload=self.relay/"m1-verify/payload.age"

    def run_ok(self, cmd, **kw):
        return sp.run(cmd,env=self.env,stdout=sp.PIPE,stderr=sp.PIPE,check=True,**kw)

    def git(self,repo,*args):
        return self.run_ok(["git","-C",str(repo),*args]).stdout.decode().strip()

    def commit(self):
        self.git(self.repo,"add","-A")
        self.git(self.repo,"commit","-qm","fixture")

    def prepare(self,ok=True):
        p=sp.run(["bash",str(self.scripts/"prepare.sh"),str(self.repo),str(self.relay)],
                 env=self.env, stdout=sp.PIPE,stderr=sp.PIPE)
        self.assertEqual(p.returncode==0,ok)
        return p

    def restore(self):
        archive=self.root/"private.tar.gz"
        self.run_ok(["age","-d","-i",str(self.keys),"-o",str(archive),str(self.payload)])
        work=self.root/"work";work.mkdir();target=work/"src"
        self.run_ok([sys.executable,str(self.scripts/"snapshot.py"),"restore",str(archive),str(target)])
        return work,target

    def test_archive_contract_modes_and_privacy(self):
        self.prepare()
        self.assertTrue(self.payload.read_bytes().startswith(b"age-encryption.org/v1\n"))
        work,target=self.restore()
        self.assertFalse((target/"private-untracked").exists())
        self.assertEqual(self.git(target,"rev-parse","HEAD"),self.head)
        self.assertFalse("remote." in self.git(target,"config","--local","--list"))
        self.assertNotEqual(sp.run(["git","-C",str(target),"cat-file","-e",self.old],
                                   capture_output=True).returncode,0)
        self.assertEqual(self.git(target,"rev-list","--count","HEAD"),"1")
        for name,script in (("xcodebuild",FAKE_XCODE),
                            ("xcodegen","#!/bin/sh\nset -eu\ntest \"$1\" = generate\nmkdir -p SpeedVolume.xcodeproj\n")):
            x=self.bin/name;x.write_text(script);x.chmod(0o700)
        for scheme in ("SpeedVolume","MOTIVE"):
            self.env.update(M1_TEMP=str(work),SCHEME=scheme)
            for step in ("generate","archive","audit"):
                proc=self.run_ok(["bash",str(self.scripts/"verify.sh"),step])
                self.assertEqual(proc.stdout+proc.stderr,b"")
            self.assertEqual((work/"evidence/verified").read_text(),scheme)
            self.assertIn(NOISY,(work/"archive.log").read_text())
            self.assertIn(NOISY,(work/"audit.log").read_text())
            shutil.rmtree(work/"evidence");shutil.rmtree(work/"app.xcarchive")
        (self.bin/"xcodebuild").write_text("#!/bin/sh\necho FAKE_COMPILER_SOURCE_SNIPPET >&2\nexit 47\n")
        p=sp.run(["bash",str(self.scripts/"verify.sh"),"archive"],env=self.env,capture_output=True)
        self.assertEqual(p.returncode,47);self.assertEqual(p.stdout+p.stderr,b"")

    def test_wrong_pin_ref_or_recipient_preserves_ciphertext(self):
        self.prepare();before=self.payload.read_bytes()
        self.git(self.relay,"remote","set-url","--push","origin","https://example.invalid/not-relay")
        self.prepare(False);self.assertEqual(self.payload.read_bytes(),before)
        self.git(self.relay,"config","--unset","remote.origin.pushurl")
        self.env["M1_AGE_RECIPIENT"]="age1notavalidrecipient"
        self.prepare(False);self.assertEqual(self.payload.read_bytes(),before)
        self.assertEqual(list(self.payload.parent.iterdir()),[self.payload])
        self.git(self.repo,"update-ref","refs/remotes/origin/astra/music-shell-m1",self.commit_base)
        self.prepare(False);self.assertEqual(self.payload.read_bytes(),before)
        self.git(self.relay,"symbolic-ref","HEAD","refs/heads/main")
        self.prepare(False)

    def test_tamper_wrong_key_and_unexpected_members_rejected(self):
        self.prepare()
        cipher=bytearray(self.payload.read_bytes());cipher[-1]^=1
        bad=self.root/"bad.age";bad.write_bytes(cipher)
        p=sp.run(["age","-d","-i",str(self.keys),str(bad)],capture_output=True)
        self.assertNotEqual(p.returncode,0)
        unrelated=self.root/"other-identity";self.run_ok(["age-keygen","-o",str(unrelated)])
        p=sp.run(["age","-d","-i",str(unrelated),str(self.payload)],capture_output=True)
        self.assertNotEqual(p.returncode,0)
        badtar=self.root/"unexpected.tgz"
        with tarfile.open(badtar,"w:gz") as t: t.add(self.scripts/"verify.sh",arcname="../not-allowed")
        p=sp.run([sys.executable,str(self.scripts/"snapshot.py"),"restore",str(badtar),str(self.root/"bad-tree")],
                 capture_output=True)
        self.assertNotEqual(p.returncode,0);self.assertFalse((self.root/"not-allowed").exists())


if __name__=="__main__":
    unittest.main(verbosity=2)
