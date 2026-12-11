"""Isolated Git/index tests; never modifies the developer's index or hooks."""

import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("git_storage", Path(__file__).with_name("git_storage.py"))
storage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(storage)


class GitStorageTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.root_patch = patch.object(storage, "ROOT", self.root)
        self.root_patch.start()
        self.addCleanup(self.root_patch.stop)
        self.git("init", "-q")
        self.git("config", "user.email", "storage-test@example.invalid")
        self.git("config", "user.name", "Storage Test")
        self.git("config", "commit.gpgsign", "false")
        self.git("lfs", "install", "--local")
        (self.root / ".gitattributes").write_text("*.bin filter=lfs diff=lfs merge=lfs -text\n")
        self.git("add", ".gitattributes")
        self.git("commit", "-qm", "Initial")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

    def test_index_guard_rejects_staged_large_blob_even_if_worktree_is_small(self):
        path = self.root / "large file.dat"
        path.write_bytes(b"x" * (storage.MAX_BLOB + 1))
        self.git("add", path.name)
        path.write_text("now small")
        with self.assertRaisesRegex(RuntimeError, "large file.dat"):
            storage.check_staged()

    def test_index_guard_accepts_large_lfs_asset(self):
        (self.root / "model.bin").write_bytes(b"x" * (storage.MAX_BLOB + 1))
        self.git("add", "model.bin")
        storage.check_staged()

    def test_index_guard_accepts_unchanged_existing_large_blob_moved(self):
        (self.root / "legacy.dat").write_bytes(b"x" * (storage.MAX_BLOB + 1))
        self.git("add", "legacy.dat")
        self.git("commit", "-qm", "Existing legacy blob")
        self.git("mv", "legacy.dat", "renamed.dat")
        storage.check_staged()

    def add_asset(self):
        (self.root / "model.bin").write_bytes(b"model bytes")
        self.git("add", "model.bin")
        self.git("commit", "-qm", "Model")

    def test_compact_refuses_modified_asset_and_preserves_cache(self):
        self.add_asset()
        (self.root / "model.bin").write_bytes(b"changed model")
        cache = list((self.root / ".git/lfs/objects").rglob("*"))
        with self.assertRaisesRegex(RuntimeError, "Modified LFS asset preserved"):
            storage.compact()
        self.assertEqual(cache, list((self.root / ".git/lfs/objects").rglob("*")))

    def test_compact_refuses_custom_shared_storage(self):
        self.git("config", "lfs.storage", str(self.root / "shared"))
        with self.assertRaisesRegex(RuntimeError, "may be shared"):
            storage.compact()

    def test_prepare_without_cache_never_downloads_or_contacts_remote(self):
        self.add_asset()
        for path in (self.root / ".git/lfs/objects").rglob("*"):
            if path.is_file():
                path.unlink()
        actual_git = storage.git

        def offline_git(*args, **kwargs):
            self.assertNotIn(args[:2], [("lfs", "pull"), ("lfs", "prune")])
            return actual_git(*args, **kwargs)

        with patch.object(storage, "git", side_effect=offline_git):
            storage.prepare()

    def test_prepare_keeps_assets_and_cache_when_remote_verification_fails(self):
        self.add_asset()
        actual_git = storage.git

        def offline_git(*args, **kwargs):
            if args[:2] == ("lfs", "prune"):
                self.assertIn("--verify-remote", args)
                self.assertIn("--verify-unreachable", args)
                self.assertIn("--when-unverified=halt", args)
                raise subprocess.CalledProcessError(1, ["git", *args])
            return actual_git(*args, **kwargs)

        with patch.object(storage, "git", side_effect=offline_git):
            storage.prepare()
        self.assertEqual((self.root / "model.bin").read_bytes(), b"model bytes")
        self.assertTrue(any(p.is_file() for p in (self.root / ".git/lfs/objects").rglob("*")))

    def test_prepare_finds_shared_git_cache_from_linked_worktree(self):
        self.add_asset()
        linked = self.root / "linked"
        self.git("worktree", "add", "-b", "linked", str(linked))
        with patch.object(storage, "ROOT", linked), patch.object(storage, "compact") as compact:
            storage.prepare()
            compact.assert_called_once_with()

    def test_setup_preserves_existing_precommit_hook(self):
        hook = self.root / ".git/hooks/pre-commit"
        hook.write_text("#!/bin/sh\nexit 0\n")
        original = hook.read_bytes()
        with self.assertRaisesRegex(RuntimeError, "Existing hook preserved"):
            storage.setup()
        self.assertEqual(hook.read_bytes(), original)

    def test_setup_is_idempotent_and_installs_working_guard(self):
        # Hook resolves the script from the repository root, including worktrees.
        script = self.root / "script/git_storage.py"
        script.parent.mkdir()
        script.write_bytes(Path(storage.__file__).read_bytes())
        storage.setup()
        storage.setup()
        self.assertEqual(self.git("config", "--local", "filter.lfs.process").strip(),
                         b"git-lfs filter-process --skip")
        (self.root / "large.dat").write_bytes(b"x" * (storage.MAX_BLOB + 1))
        self.git("add", "large.dat")
        result = subprocess.run(["git", "commit", "-m", "Must fail"], cwd=self.root,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"exceed 5 MiB", result.stderr)


if __name__ == "__main__":
    unittest.main()
