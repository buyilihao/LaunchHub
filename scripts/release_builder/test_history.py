from __future__ import annotations

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import uuid

from builder import recover_pending
from config import DEFAULT_BUNDLE_ID, DEFAULT_CHANNEL, DEFAULT_PRODUCT_ID, ReleaseError, load_project_config
from history import (
    HISTORY_SCHEMA_VERSION,
    archives_dir,
    atomic_write_json,
    commit_release_transaction,
    history_path,
    next_build_number,
    read_history,
    read_history_document,
    read_local_artifacts,
    read_pending_commit,
    record_local_artifact,
    release_notes_path,
    summarize_versions,
    validate_record,
    version_metadata_path,
    write_pending_commit,
)

REPO_ROOT = Path(__file__).resolve().parents[2]


def make_v2_record(
    *,
    version: str = "1.0.8",
    build_number: int = 15,
    notes: str = "修复细节",
    release_id: str | None = None,
    published_at: str = "2026-12-18T15:00:00+00:00",
    pkg_sha256: str = "a" * 64,
    cdhash: str = "b" * 40,
) -> dict:
    rid = release_id or str(uuid.uuid4())
    return {
        "schema_version": HISTORY_SCHEMA_VERSION,
        "release_id": rid,
        "task_id": str(uuid.uuid4()),
        "product": {
            "app_id": DEFAULT_BUNDLE_ID,
            "product_id": DEFAULT_PRODUCT_ID,
            "channel": DEFAULT_CHANNEL,
        },
        "version": version,
        "build_number": build_number,
        "release_notes": notes,
        "published_at": published_at,
        "status": "published",
        "retracted_reason": None,
        "artifacts": [
            {
                "kind": "full_installer",
                "format": "pkg",
                "platform": "macos",
                "architecture": "arm64",
                "filename": f"Back2Launch-{version}-arm64-{rid[:8]}.pkg",
                "size_bytes": 1024,
                "sha256": pkg_sha256,
                "manifest_id": rid,
            }
        ],
        "installation": {
            "resident_background": True,
            "package_format": "pkg",
            "install_location": "/Applications/Back2Launch.app",
            "installer_flow_version": 2,
            "package_id": DEFAULT_BUNDLE_ID + ".installer",
            "package_version": version,
            "auto_close": True,
            "auto_launch": True,
        },
        "source": {
            "status": "recorded",
            "git_commit": "c" * 40,
            "git_dirty": False,
            "snapshot_id": "d" * 64,
        },
        "build_environment": {
            "builder_version": "2.0.0",
            "macos_version": "26.7.1",
            "swift_version": "6.0",
            "architecture": "arm64",
        },
        "signing": {
            "status": "verified",
            "strategy": "persistent-self-signed",
            "certificate_sha1": "0123456789ABCDEF0123456789ABCDEF01234567",
            "common_name": "Back2Launch Release Signing",
            "identifier": DEFAULT_BUNDLE_ID,
            "cdhash": cdhash,
            "dock_plugin_cdhash": "e" * 40,
            "verification": "passed",
        },
        "legacy_migrated": False,
    }


class HistoryChecks(unittest.TestCase):
    def setUp(self):
        self.project_config = load_project_config(REPO_ROOT)

    def test_repository_migrated_history_is_valid_and_read_only(self):
        path = history_path(REPO_ROOT, self.project_config)
        before = path.read_bytes()
        doc = read_history_document(REPO_ROOT, self.project_config)
        self.assertEqual(doc["schema_version"], 2)
        self.assertIsInstance(doc["records"], list)
        self.assertNotIn("/Users/", path.read_text(encoding="utf-8"))
        self.assertEqual(path.read_bytes(), before)

    def test_validation_rejects_absolute_path_missing_cdhash_and_merge_conflicts(self):
        bad_path = dict(make_v2_record(), path="/Users/someone/dist/a.pkg")
        with self.assertRaisesRegex(ReleaseError, "绝对路径"):
            validate_record(bad_path)

        bad_artifact = make_v2_record()
        bad_artifact["artifacts"][0]["filename"] = "/tmp/evil.pkg"
        with self.assertRaisesRegex(ReleaseError, "绝对路径"):
            validate_record(bad_artifact)

        bad_cdhash = make_v2_record()
        bad_cdhash["signing"]["cdhash"] = None
        with self.assertRaisesRegex(ReleaseError, "cdhash"):
            validate_record(bad_cdhash)

        with tempfile.TemporaryDirectory(prefix="back2launch-conflict-") as temp:
            root = Path(temp)
            hp = history_path(root, self.project_config)
            hp.parent.mkdir(parents=True)
            hp.write_text("<<<<<<< HEAD\n{}\n=======\n{}\n>>>>>>> main\n", encoding="utf-8")
            with self.assertRaisesRegex(ReleaseError, "合并冲突"):
                read_history_document(root, self.project_config)

    def test_transactional_commit_idempotency_same_version_rebuild_and_rollback(self):
        with tempfile.TemporaryDirectory(prefix="back2launch-tx-") as temp:
            root = Path(temp)
            r1 = make_v2_record(version="1.0.8", build_number=15, notes="首次构建", published_at="2026-12-18T15:00:00+00:00")
            commit_release_transaction(root, self.project_config, r1)

            self.assertEqual(json.loads(version_metadata_path(root, self.project_config).read_text())["version"], "1.0.8")
            self.assertEqual(release_notes_path(root, self.project_config).read_text().strip(), "首次构建")
            self.assertEqual(next_build_number(root, self.project_config), 16)

            # Idempotent re-commit with same release_id does not duplicate
            commit_release_transaction(root, self.project_config, r1)
            self.assertEqual(len(read_history(root, self.project_config)), 1)

            # Same version second build gets distinct release_id & incremented build_number
            r2 = make_v2_record(version="1.0.8", build_number=16, notes="同版本重建", published_at="2026-12-18T16:00:00+00:00")
            commit_release_transaction(root, self.project_config, r2)
            records = read_history(root, self.project_config)
            self.assertEqual(len(records), 2)
            self.assertEqual(len({r["release_id"] for r in records}), 2)

            # Rollback version.json and release_notes.txt when release_history.json write fails
            r3 = make_v2_record(version="1.0.9", build_number=17, notes="将会失败的提交", published_at="2026-12-18T17:00:00+00:00")
            original_version = version_metadata_path(root, self.project_config).read_bytes()
            original_notes = release_notes_path(root, self.project_config).read_bytes()
            original_history = history_path(root, self.project_config).read_bytes()

            real_write = __import__("history").atomic_write_text

            def fail_on_history(path, text):
                if path == history_path(root, self.project_config):
                    raise OSError("simulated disk error")
                return real_write(path, text)

            with patch("history.atomic_write_text", side_effect=fail_on_history):
                with self.assertRaisesRegex(ReleaseError, "已回滚"):
                    commit_release_transaction(root, self.project_config, r3)

            self.assertEqual(version_metadata_path(root, self.project_config).read_bytes(), original_version)
            self.assertEqual(release_notes_path(root, self.project_config).read_bytes(), original_notes)
            self.assertEqual(history_path(root, self.project_config).read_bytes(), original_history)

    def test_pending_commit_recovery_verifies_sha256_and_completes(self):
        with tempfile.TemporaryDirectory(prefix="back2launch-recover-") as temp:
            root = Path(temp)
            pkg = root / "dist/Back2Launch-1.0.8-arm64-12345678.pkg"
            pkg.parent.mkdir(parents=True)
            pkg.write_bytes(b"real-pkg-bytes")
            pkg_sha = hashlib.sha256(b"real-pkg-bytes").hexdigest()
            record = make_v2_record(version="1.0.8", build_number=15, pkg_sha256=pkg_sha)
            rid = record["release_id"]
            arch = archives_dir(root) / rid
            arch.mkdir(parents=True)
            atomic_write_json(arch / "manifest.json", {"schema_version": 1, "release_id": rid, "record": record})
            write_pending_commit(root, {
                "release_id": rid,
                "task_id": record["task_id"],
                "pkg_path": str(pkg),
                "pkg_filename": pkg.name,
                "pkg_sha256": pkg_sha,
                "pkg_size_bytes": len(b"real-pkg-bytes"),
                "archive_dir": str(arch),
                "record": record,
            })

            recovered = recover_pending(root, self.project_config)
            self.assertEqual(recovered["release_id"], rid)
            self.assertIsNone(read_pending_commit(root))
            records = read_history(root, self.project_config)
            self.assertEqual(len(records), 1)
            self.assertEqual(records[0]["release_id"], rid)
            self.assertIn(rid, read_local_artifacts(root))

    def test_git_clone_retains_history_and_reports_missing_local_artifact(self):
        with tempfile.TemporaryDirectory(prefix="back2launch-history-git-") as temp:
            base = Path(temp)
            root = base / "source"
            root.mkdir()

            def git(*args, cwd=root):
                return subprocess.run(
                    ["git", *map(str, args)], cwd=cwd, check=True,
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                ).stdout

            git("init")
            git("config", "user.name", "History Test")
            git("config", "user.email", "history@example.invalid")
            shutil.copy2(REPO_ROOT / ".gitignore", root / ".gitignore")
            shutil.copytree(REPO_ROOT / "config", root / "config")
            r = make_v2_record(version="1.10.0", build_number=15, notes="跨机同步测试")
            commit_release_transaction(root, self.project_config, r)
            record_local_artifact(root, r["release_id"], root / "dist/test.pkg", r["artifacts"][0]["sha256"])

            git("add", ".")
            tracked = git("ls-files").splitlines()
            self.assertIn("config/release/release_history.json", tracked)
            self.assertIn("config/release/version.json", tracked)
            self.assertFalse(any(p.startswith(".local/") for p in tracked))
            git("commit", "-m", "Record release history")

            remote = base / "remote.git"
            git("init", "--bare", remote)
            git("push", remote, "HEAD:refs/heads/main")
            clone = base / "other-machine"
            git("clone", "--branch", "main", remote, clone)
            self.assertFalse((clone / ".local").exists())

            cloned_records = read_history(clone, self.project_config)
            summaries = summarize_versions(cloned_records, read_local_artifacts(clone))
            self.assertEqual(summaries[0]["version"], "1.10.0")
            self.assertFalse(summaries[0]["builds"][0]["local_artifact_exists"])


if __name__ == "__main__":
    unittest.main()
