#!/usr/bin/env python3
"""Package a tagged source repository, verify a fresh clone, and write checksums."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MAX_PACKAGE_BYTES = 50 * 1024 * 1024
if not __debug__:
    raise SystemExit("Run without -O so package verification assertions remain active")


def git(*args, cwd=ROOT, **kwargs):
    return subprocess.check_output(["git", *args], cwd=cwd, **kwargs)


def package(tag, output):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Use a version tag such as v0.6.1")
    output = output.resolve()
    if output == ROOT or ROOT in output.parents or output in ROOT.parents:
        raise ValueError("Release output must be outside the source checkout")
    commit = git("rev-parse", f"{tag}^{{commit}}").decode().strip()
    output.mkdir(parents=True, exist_ok=True)
    version = tag[1:]
    bundle = output / f"Folio-{version}-source.bundle"
    if bundle.exists():
        raise FileExistsError(bundle)
    git("bundle", "create", "--version=2", str(bundle), tag)
    git("bundle", "verify", str(bundle))
    if bundle.stat().st_size > MAX_PACKAGE_BYTES:
        raise ValueError("Source bundle exceeds the 50 MiB release budget")
    env = dict(os.environ, GIT_LFS_SKIP_SMUDGE="1")
    count = 0
    pointers = 0
    with tempfile.TemporaryDirectory(prefix="folio-package-verify-") as directory:
        clone = Path(directory) / "Folio"
        git("clone", "--quiet", "--branch", tag, str(bundle), str(clone), env=env)
        assert git("rev-parse", "HEAD", cwd=clone).decode().strip() == commit
        tree = git("ls-tree", "-r", "-z", tag)
        assert tree == git("ls-tree", "-r", "-z", "HEAD", cwd=clone)
        for entry in tree.split(b"\0"):
            if not entry:
                continue
            metadata, path_bytes = entry.split(b"\t", 1)
            mode, kind, oid = metadata.split()
            if kind != b"blob":
                raise ValueError("Release packaging does not support submodules")
            relative = Path(os.fsdecode(path_bytes))
            if relative.is_absolute() or ".." in relative.parts:
                raise ValueError(f"Unsafe Git path: {relative}")
            path = clone / relative
            expected = git("cat-file", "blob", oid.decode())
            actual = os.fsencode(os.readlink(path)) if path.is_symlink() else path.read_bytes()
            assert actual == expected, relative
            if mode in (b"100644", b"100755"):
                assert bool(path.stat().st_mode & stat.S_IXUSR) == (mode == b"100755"), relative
            if mode == b"120000":
                assert path.is_symlink(), relative
            pointers += expected.startswith(b"version https://git-lfs.github.com/spec/v1\n")
            count += 1
    digest = hashlib.sha256(bundle.read_bytes()).hexdigest()
    checks = output / f"Folio-{version}-SHA256SUMS.txt"
    checks.write_text(f"{digest}  {bundle.name}\n")
    report = {"tag": tag, "commit": commit, "bundle": bundle.name,
              "bytes": bundle.stat().st_size, "sha256": digest,
              "verifiedFiles": count, "lfsPointers": pointers,
              "cloneContentModesAndSymlinksMatched": True}
    (output / "package-verification.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    package(args.tag, args.output)
