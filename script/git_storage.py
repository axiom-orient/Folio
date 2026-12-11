#!/usr/bin/env python3
"""Keep build assets in the worktree without retaining redundant LFS downloads."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
MAX_BLOB = 5 * 1024 * 1024
HOOK = '''#!/bin/sh
# folio-git-storage: staged blob size guard
root=$(git rev-parse --show-toplevel) || exit
exec python3 "$root/script/git_storage.py" check-staged
'''


def git(*args, capture=True):
    return subprocess.run(
        ["git", *args], cwd=ROOT, check=True,
        stdout=subprocess.PIPE if capture else None,
    ).stdout


def check_staged():
    # Inspect index objects directly; reading worktree files through Git's clean
    # filter would recreate the very LFS cache that we are trying to avoid.
    changed = set(git("diff", "--cached", "--name-only", "--no-renames",
                      "--diff-filter=AM", "-z").split(b"\0"))
    entries = []
    for entry in git("ls-files", "--stage", "-z").split(b"\0"):
        if not entry:
            continue
        metadata, path = entry.split(b"\t", 1)
        mode, oid, stage = metadata.split()
        if path in changed and stage == b"0" and mode != b"160000":
            entries.append((oid, os.fsdecode(path)))
    if not entries:
        return
    head = subprocess.run(["git", "ls-tree", "-r", "HEAD"], cwd=ROOT,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    existing = {line.split(b"\t", 1)[0].split()[2]
                for line in head.stdout.splitlines()} if head.returncode == 0 else set()
    result = subprocess.run(
        ["git", "cat-file", "--batch-check=%(objectsize)"], cwd=ROOT,
        input=b"".join(oid + b"\n" for oid, _ in entries),
        stdout=subprocess.PIPE, check=True,
    )
    oversized = [f"{path}: {int(size) / 1024**2:.1f} MiB"
                 for (oid, path), size in zip(entries, result.stdout.splitlines())
                 if int(size) > MAX_BLOB and oid not in existing]
    if oversized:
        raise RuntimeError("New Git blobs exceed 5 MiB. Use Git LFS for required "
                           "binary assets, or exclude generated files:\n" + "\n".join(oversized))


def setup():
    custom = subprocess.run(["git", "config", "--get", "core.hooksPath"],
                            cwd=ROOT, stdout=subprocess.PIPE)
    if custom.returncode == 0:
        raise RuntimeError("Custom core.hooksPath is configured. Integrate "
                           "'python3 script/git_storage.py check-staged' into it first.")
    hook = Path(os.fsdecode(git("rev-parse", "--git-path", "hooks/pre-commit")).strip())
    if not hook.is_absolute():
        hook = ROOT / hook
    if hook.exists() and hook.read_text() != HOOK:
        raise RuntimeError(f"Existing hook preserved: {hook}. Add the size guard manually.")
    git("lfs", "install", "--local", "--skip-smudge", capture=False)
    for key, value in {
        "lfs.fetchrecentalways": "false",
        "lfs.fetchrecentrefsdays": "0",
        "lfs.fetchrecentcommitsdays": "0",
        "lfs.pruneverifyremotealways": "true",
        "lfs.pruneverifyunreachablealways": "true",
    }.items():
        git("config", "--local", key, value)
    hook.parent.mkdir(parents=True, exist_ok=True)
    hook.write_text(HOOK)
    hook.chmod(0o755)
    print("Installed local LFS settings and the 5 MiB staged blob guard.", flush=True)


def assets():
    # `git lfs ls-files` can invoke the clean filter and recreate missing cache
    # objects. Read attributes and pointer blobs from the index only instead.
    entries = {}
    for entry in git("ls-files", "--stage", "-z").split(b"\0"):
        if not entry:
            continue
        metadata, path = entry.split(b"\t", 1)
        mode, oid, stage = metadata.split()
        if stage == b"0" and mode in (b"100644", b"100755"):
            entries[path] = oid
    if not entries:
        return []
    attributes = subprocess.run(
        ["git", "check-attr", "--cached", "--stdin", "-z", "filter"], cwd=ROOT,
        input=b"\0".join(entries) + b"\0", stdout=subprocess.PIPE, check=True,
    ).stdout.split(b"\0")
    files = []
    for path, _, value in zip(attributes[0::3], attributes[1::3], attributes[2::3]):
        if value != b"lfs":
            continue
        pointer = git("cat-file", "blob", entries[path].decode("ascii"))
        match = re.fullmatch(
            rb"version https://git-lfs.github.com/spec/v1\n"
            rb"oid sha256:([0-9a-f]{64})\nsize ([0-9]+)\n", pointer,
        )
        if not match:
            raise RuntimeError(f"Stage a valid LFS pointer for {os.fsdecode(path)} first.")
        files.append({"name": os.fsdecode(path), "oid": match[1].decode("ascii"),
                      "size": int(match[2])})
    return files


def verify_assets(files):
    missing = False
    for asset in files:
        path = ROOT / asset["name"]
        if not path.is_file():
            missing = True
            continue
        with path.open("rb") as stream:
            prefix = stream.read(128)
            if prefix.startswith(b"version https://git-lfs.github.com/spec/v1\n"):
                missing = True
                continue
            stream.seek(0)
            digest = hashlib.sha256()
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(block)
        if path.stat().st_size != asset["size"] or digest.hexdigest() != asset["oid"]:
            raise RuntimeError(f"Modified LFS asset preserved: {asset['name']}. "
                               "Commit or restore it before preparing/compacting assets.")
    return not missing


def compact(dry_run=False):
    shared = subprocess.run(["git", "config", "--get", "lfs.storage"],
                            cwd=ROOT, stdout=subprocess.PIPE)
    if shared.returncode == 0:
        raise RuntimeError("Custom lfs.storage may be shared; refusing to prune it.")
    if not verify_assets(assets()):
        raise RuntimeError("Build assets are missing. Run the prepare command first.")
    args = ["lfs", "prune", "--force", "--verify-remote", "--verify-unreachable",
            "--when-unverified=halt"]
    if dry_run:
        args.append("--dry-run")
    git(*args, capture=False)


def prepare():
    files = assets()
    if not verify_assets(files):
        git("lfs", "pull", capture=False)
        if not verify_assets(assets()):
            raise RuntimeError("LFS download did not materialize all build assets.")
    # No network access is needed when assets are valid and the cache is empty.
    common = Path(os.fsdecode(git("rev-parse", "--git-common-dir")).strip())
    if not common.is_absolute():
        common = ROOT / common
    storage = common / "lfs/objects"
    if storage.exists() and any(p.is_file() for p in storage.rglob("*")):
        try:
            compact()
        except (RuntimeError, subprocess.CalledProcessError) as error:
            # Offline builds remain usable; remote verification must never be
            # bypassed merely to achieve a smaller cache.
            print(f"Assets verified; cache cleanup deferred: {error}", file=sys.stderr)
    print("Build assets verified.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["setup", "prepare", "compact", "check-staged"])
    parser.add_argument("--dry-run", action="store_true", help="Preview compact only")
    args = parser.parse_args()
    if args.dry_run and args.command != "compact":
        parser.error("--dry-run is only supported by compact")
    if args.command == "compact":
        compact(args.dry_run)
    else:
        {"setup": setup, "prepare": prepare, "check-staged": check_staged}[args.command]()


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        print(f"Git storage: {error}", file=sys.stderr)
        sys.exit(1)
