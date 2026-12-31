"""端到端发布构建、原子 `.pkg` 排他发布与崩溃恢复流水线。"""
from __future__ import annotations

import ctypes
from datetime import datetime, timezone
import errno
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import signal
import tarfile
import tempfile
import uuid

from config import (
    BUILDER_VERSION,
    DEFAULT_BUNDLE_ID,
    DEFAULT_DOCK_PLUGIN_ID,
    ReleaseError,
)
from history import (
    HISTORY_SCHEMA_VERSION,
    archives_dir,
    atomic_write_json,
    clear_pending_commit,
    commit_release_transaction,
    read_pending_commit,
    record_local_artifact,
    write_pending_commit,
)
from installer import PACKAGE_ID, create_installer
from preflight import build_lock, check, collect_git_source_info, pkg_filename
from process_utils import emit, run, sha256_file
from signing import SigningIdentity, resolve_signing
from verification import verify_pkg_payload


def source_snapshot(root: Path, work: Path) -> tuple[Path, Path, str]:
    """复制纯净源码输入到隔离工作目录并归档为 `source_snapshot.tar.gz`，返回目录路径、归档路径与 SHA-256。"""
    snapshot = work / "source"
    snapshot.mkdir()
    for name in ("Sources", "Resources", "DockPlugin", "Tools", "config"):
        source_dir = root / name
        if source_dir.is_dir():
            shutil.copytree(
                source_dir,
                snapshot / name,
                symlinks=False,
                ignore=shutil.ignore_patterns(".DS_Store", "._*", "__pycache__"),
            )
    shutil.copy2(root / "Package.swift", snapshot / "Package.swift")
    (snapshot / "scripts").mkdir()
    shutil.copy2(root / "scripts/build.sh", snapshot / "scripts/build.sh")
    # 捐赠收款码素材包含在 .gitignore 中，但发布构建仍需随应用打包，存在时一并冻结进快照。
    pay_assets = root / "assets" / "pay"
    if pay_assets.is_dir():
        shutil.copytree(
            pay_assets,
            snapshot / "assets" / "pay",
            symlinks=False,
            ignore=shutil.ignore_patterns(".DS_Store", "._*", "__pycache__"),
        )

    archive_path = work / "source_snapshot.tar.gz"
    with tarfile.open(archive_path, "w:gz") as tar:
        tar.add(snapshot, arcname="source")
    return snapshot, archive_path, sha256_file(archive_path)


def exclusive_publish_file(staged_file: Path, final_file: Path) -> None:
    """通过 macOS `renamex_np` 的 `RENAME_EXCL` 标志将单个 `.pkg` 原子排他发布到输出目录，拒绝覆盖同名文件。"""
    if staged_file.is_symlink() or not staged_file.is_file():
        raise ReleaseError(f"待发布安装包不是普通文件：{staged_file}")
    library = ctypes.CDLL(None, use_errno=True)
    rename = library.renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    # 0x00000004 为 macOS `<stdio.h>` 中定义的 RENAME_EXCL，目标已存在时由内核原子返回 EEXIST。
    if rename(os.fsencode(staged_file), os.fsencode(final_file), 0x00000004) != 0:
        code = ctypes.get_errno()
        if code == errno.EEXIST:
            raise ReleaseError(f"同名安装包已存在，拒绝覆盖：{final_file}")
        raise OSError(code, os.strerror(code), str(final_file))


def save_internal_archive(
    root: Path,
    *,
    release_id: str,
    manifest: dict,
    snapshot_archive: Path,
) -> Path:
    """在本地归档目录保存源码快照与发布清单 `manifest.json`，用于追溯及提交失败时的恢复校验。"""
    archive_dir = archives_dir(root) / release_id
    archive_dir.mkdir(parents=True, exist_ok=True)
    target_snapshot = archive_dir / "source_snapshot.tar.gz"
    shutil.copy2(snapshot_archive, target_snapshot)
    atomic_write_json(archive_dir / "manifest.json", manifest)
    return archive_dir


def _compile_and_sign_app(
    snapshot: Path,
    *,
    config: dict,
    build_number: int,
    identity: SigningIdentity,
) -> Path:
    """在冻结源码快照中编译应用与 Dock 插件，写入版本/更新说明，并由内向外以固定身份代码签名。"""
    emit("stage", f"编译应用与 Dock 插件（v{config['version']} #{build_number}）", progress=0.30)
    run(
        ["/bin/bash", "scripts/build.sh"],
        cwd=snapshot,
        env={
            "LAUNCHHUB_BUILD_VERSION": config["version"],
            "LAUNCHHUB_BUILD_NUMBER": str(build_number),
            "LAUNCHHUB_SIGN_FINGERPRINT": identity.fingerprint,
            "LAUNCHHUB_SIGN_KEYCHAIN": str(identity.keychain),
        },
    )

    app = snapshot / "dist/LaunchHub.app"
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    if info.get("CFBundleIdentifier") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("应用 Bundle ID 与固定签名不一致。")
    info["CFBundleShortVersionString"] = config["version"]
    info["CFBundleVersion"] = str(build_number)
    info_path.write_bytes(plistlib.dumps(info))
    (app / "Contents/Resources/ReleaseNotes.txt").write_text(
        config["release_notes"] + "\n", encoding="utf-8"
    )

    emit("stage", "由内向外执行固定身份代码签名", progress=0.62)
    plugin = app / "Contents/PlugIns/LaunchHubDockTile.docktileplugin"
    # 必须先签内层 DockTile 插件再签外层主应用，并显式将 Designated Requirement 绑定到证书 SHA-1 与 Bundle ID。
    for bundle, identifier in ((plugin, DEFAULT_DOCK_PLUGIN_ID), (app, DEFAULT_BUNDLE_ID)):
        requirement = f'=designated => anchor H"{identity.fingerprint}" and identifier "{identifier}"'
        run([
            "codesign", "--force", "--sign", identity.fingerprint,
            "--keychain", str(identity.keychain),
            "--timestamp=none", "-r", requirement, bundle,
        ], capture=True)
    return app


def _build_release_record(
    *,
    release_id: str,
    task_id: str,
    config: dict,
    project_config: dict,
    build_number: int,
    filename: str,
    pkg_size: int,
    pkg_sha256: str,
    source_info: dict,
    swift_version: str,
    identity: SigningIdentity,
    signing_verified: dict,
) -> dict:
    """组装符合 schema v2 的正式发布历史记录（含已验产物摘要、安装契约、构建环境与真实 CDHash）。"""
    published_at = datetime.now(timezone.utc).isoformat(timespec="seconds")
    macos_ver = platform.mac_ver()[0] or "unknown"
    return {
        "schema_version": HISTORY_SCHEMA_VERSION,
        "release_id": release_id,
        "task_id": task_id,
        "product": dict(project_config["product"]),
        "version": config["version"],
        "build_number": build_number,
        "release_notes": config["release_notes"],
        "published_at": published_at,
        "status": "published",
        "retracted_reason": None,
        "artifacts": [
            {
                "kind": "full_installer",
                "format": "pkg",
                "platform": "macos",
                "architecture": "arm64",
                "filename": filename,
                "size_bytes": pkg_size,
                "sha256": pkg_sha256,
                "manifest_id": release_id,
            }
        ],
        "installation": {
            "resident_background": True,
            "package_format": "pkg",
            "install_location": "/Applications/LaunchHub.app",
            "installer_flow_version": int(project_config["installation"]["installer_flow_version"]),
            "package_id": PACKAGE_ID,
            "package_version": config["version"],
            "auto_close": True,
            "auto_launch": True,
        },
        "source": source_info,
        "build_environment": {
            "builder_version": BUILDER_VERSION,
            "macos_version": macos_ver,
            "swift_version": swift_version,
            "architecture": "arm64",
        },
        "signing": {
            "status": "verified",
            "strategy": "persistent-self-signed",
            "certificate_sha1": identity.fingerprint,
            "common_name": project_config["signing"]["common_name"],
            "identifier": DEFAULT_BUNDLE_ID,
            "cdhash": signing_verified["app"]["cdhash"],
            "dock_plugin_cdhash": signing_verified["dock_plugin"]["cdhash"],
            "verification": "passed",
        },
        "legacy_migrated": False,
    }


def _publish_and_commit_pkg(
    root: Path,
    *,
    built_pkg: Path,
    output_dir: Path,
    filename: str,
    pkg_sha256: str,
    pkg_size: int,
    release_id: str,
    task_id: str,
    config: dict,
    project_config: dict,
    build_number: int,
    identity: SigningIdentity,
    signing_verified: dict,
    archive_dir: Path,
    record: dict,
) -> None:
    """执行跨卷暂存、临界区信号屏蔽、排他发布 `.pkg` 与正式元数据事务提交。

    在 `.pkg` 排他重命名后立即写入 `pending_commit.json`；若后续元数据提交失败，
    会保留恢复凭据并发送 `commit_failed` 事件，供 `recover_pending` 补登记。
    """
    output_dir.mkdir(parents=True, exist_ok=True)
    final_pkg = output_dir / filename

    # 先拷贝到目标输出目录同文件系统下的隐藏暂存文件，确保跨卷交付也能原子重命名且不遗留半成品。
    staged_fd, staged_name = tempfile.mkstemp(prefix=".launchhub-staging-", suffix=".pkg", dir=output_dir)
    os.close(staged_fd)
    staged_pkg = Path(staged_name)
    try:
        shutil.copy2(built_pkg, staged_pkg)
        if sha256_file(staged_pkg) != pkg_sha256:
            raise ReleaseError("跨卷暂存安装包 SHA-256 校验失败，已中止发布。")

        # 在“排他发布 -> 写恢复凭据 -> 事务提交 -> 清凭据”临界区屏蔽中断信号，避免产生无凭据孤儿产物。
        blocked = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM})
        try:
            exclusive_publish_file(staged_pkg, final_pkg)
            write_pending_commit(root, {
                "release_id": release_id,
                "task_id": task_id,
                "pkg_path": str(final_pkg),
                "pkg_filename": filename,
                "pkg_sha256": pkg_sha256,
                "pkg_size_bytes": pkg_size,
                "archive_dir": str(archive_dir),
                "record": record,
            })
            try:
                commit_release_transaction(root, project_config, record)
            except Exception as commit_error:
                emit(
                    "commit_failed",
                    f"产物已生成，记录失败：{commit_error}",
                    release_id=release_id,
                    path=str(final_pkg),
                    filename=filename,
                    archive_dir=str(archive_dir),
                    sha256=pkg_sha256,
                )
                raise ReleaseError(
                    f"安装包已发布至 {final_pkg}，但提交正式历史失败（已保留恢复凭据，可点击「恢复登记」完成）：{commit_error}"
                ) from commit_error
            clear_pending_commit(root)
            record_local_artifact(root, release_id, final_pkg, pkg_sha256)
            emit(
                "result",
                "构建并发布完成",
                progress=1.0,
                release_id=release_id,
                task_id=task_id,
                version=config["version"],
                build_number=build_number,
                path=str(final_pkg),
                filename=filename,
                size_bytes=pkg_size,
                sha256=pkg_sha256,
                fingerprint=identity.fingerprint,
                cdhash=signing_verified["app"]["cdhash"],
                archive_dir=str(archive_dir),
            )
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, blocked)
    finally:
        if staged_pkg.exists():
            staged_pkg.unlink()


def build(root: Path, config: dict, project_config: dict) -> None:
    """在构建互斥锁保护下执行完整发布流水线：预检、源码快照、编译签名、打 `.pkg`、载荷终验、归档与原子提交。"""
    task_id = str(uuid.uuid4())
    release_id = str(uuid.uuid4())

    with build_lock(root) as local:
        check_info = check(root, config, project_config, allow_authorize=True)
        build_number = check_info["next_build_number"]
        swift_version = check_info["swift_version"]
        source_info = collect_git_source_info(root)

        emit("stage", "确认固定签名身份", progress=0.16)
        identity = resolve_signing(root, emit)

        with tempfile.TemporaryDirectory(prefix=f"task-{task_id[:8]}-", dir=local) as temporary:
            work = Path(temporary)
            emit("stage", "冻结源码快照", progress=0.20)
            snapshot, snapshot_archive, snapshot_sha256 = source_snapshot(root, work)
            source_info["snapshot_id"] = snapshot_sha256

            app = _compile_and_sign_app(
                snapshot,
                config=config,
                build_number=build_number,
                identity=identity,
            )

            emit("stage", "制作 macOS .pkg 完整安装包（含自动启停）", progress=0.74)
            filename = pkg_filename(config["artifact_prefix"], config["version"], release_id)
            built_pkg = work / filename
            extracted_app = create_installer(
                app,
                built_pkg,
                work,
                "arm64",
                run,
                package_version=config["version"],
            )

            emit("stage", "校验最终 .pkg 载荷、签名与真实 CDHash", progress=0.84)
            verification_work = work / "final-verification"
            verification_work.mkdir()
            signing_verified = verify_pkg_payload(
                extracted_app,
                expected_version=config["version"],
                expected_build_number=build_number,
                expected_notes=config["release_notes"],
                expected_fingerprint=identity.fingerprint,
                work=verification_work,
                run=run,
            )

            pkg_size = built_pkg.stat().st_size
            pkg_sha256 = sha256_file(built_pkg)
            record = _build_release_record(
                release_id=release_id,
                task_id=task_id,
                config=config,
                project_config=project_config,
                build_number=build_number,
                filename=filename,
                pkg_size=pkg_size,
                pkg_sha256=pkg_sha256,
                source_info=source_info,
                swift_version=swift_version,
                identity=identity,
                signing_verified=signing_verified,
            )
            manifest = {
                "schema_version": 1,
                "release_id": release_id,
                "task_id": task_id,
                "record": record,
                "source_snapshot_file": "source_snapshot.tar.gz",
                "source_snapshot_sha256": snapshot_sha256,
            }

            emit("stage", "保存内部归档并排他发布 .pkg", progress=0.92)
            archive_dir = save_internal_archive(
                root,
                release_id=release_id,
                manifest=manifest,
                snapshot_archive=snapshot_archive,
            )
            _publish_and_commit_pkg(
                root,
                built_pkg=built_pkg,
                output_dir=Path(config["output_directory"]),
                filename=filename,
                pkg_sha256=pkg_sha256,
                pkg_size=pkg_size,
                release_id=release_id,
                task_id=task_id,
                config=config,
                project_config=project_config,
                build_number=build_number,
                identity=identity,
                signing_verified=signing_verified,
                archive_dir=archive_dir,
                record=record,
            )


def recover_pending(root: Path, project_config: dict) -> dict:
    """恢复已发布 `.pkg` 但元数据提交失败的未完成事务，复核安装包 SHA-256 与归档清单后补提正式历史。"""
    with build_lock(root):
        pending = read_pending_commit(root)
        if pending is None:
            raise ReleaseError("当前没有需要恢复的未完成发布事务。")
        pkg_path = Path(pending["pkg_path"])
        if not pkg_path.is_file():
            raise ReleaseError(f"待恢复的安装包不存在：{pkg_path}")
        actual_sha256 = sha256_file(pkg_path)
        if actual_sha256 != pending["pkg_sha256"]:
            raise ReleaseError("待恢复的安装包 SHA-256 与归档记录不一致，拒绝恢复登记。")
        archive_dir = Path(pending["archive_dir"])
        manifest_path = archive_dir / "manifest.json"
        if not manifest_path.is_file():
            raise ReleaseError(f"待恢复的内部归档清单缺失：{manifest_path}")
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if manifest.get("release_id") != pending["release_id"]:
            raise ReleaseError("待恢复事务与内部归档 release_id 不匹配。")
        record = pending["record"]
        commit_release_transaction(root, project_config, record)
        clear_pending_commit(root)
        record_local_artifact(root, pending["release_id"], pkg_path, actual_sha256)
        return pending
