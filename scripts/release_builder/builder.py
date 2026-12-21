#!/usr/bin/env python3
"""Back2Launch 发布构建命令行后端入口。

通过 stdout 输出 JSON 行结构化事件：
  - status、signing、stage、log、result、commit_failed、error、cancelled
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import platform
import signal
import sys

from config import ReleaseError, load_project_config
from history import (
    latest_published_record,
    next_build_number,
    read_history,
    read_local_artifacts,
    read_pending_commit,
    summarize_versions,
)
from pipeline import (
    build,
    exclusive_publish_file,
    recover_pending,
    save_internal_archive,
    source_snapshot,
)
from preflight import (
    build_lock,
    check,
    check_tools,
    collect_git_source_info,
    enforce_supported_host,
    ensure_output_directory_writable,
    pkg_filename,
    root_path,
    validate_config,
)
from process_utils import (
    Cancelled,
    cancelled,
    emit,
    run,
    sha256_file,
    stop_process_group as stop,
)
from signing import create_signing, inspect_signing, resolve_signing
from verification import verify_pkg_payload

# 对外统一再导出核心构建与校验接口，便于测试与上层调用方从单入口引用。
__all__ = [
    "Cancelled",
    "build",
    "build_lock",
    "cancelled",
    "check",
    "check_tools",
    "collect_git_source_info",
    "emit",
    "emit_status",
    "enforce_supported_host",
    "ensure_output_directory_writable",
    "exclusive_publish_file",
    "main",
    "pkg_filename",
    "recover_pending",
    "root_path",
    "run",
    "save_internal_archive",
    "sha256_file",
    "source_snapshot",
    "stop",
    "validate_config",
    "verify_pkg_payload",
]


def emit_status(root: Path, project_config: dict) -> None:
    """只读采集项目签名状态、发布历史摘要与待恢复事务，并输出结构化事件。"""
    signing_state = inspect_signing(root)
    records = read_history(root, project_config)
    local_map = read_local_artifacts(root)
    summaries = summarize_versions(records, local_map)
    latest = latest_published_record(records)
    pending = read_pending_commit(root)
    pending_summary = None
    if pending is not None:
        pending_summary = {
            "release_id": pending["release_id"],
            "version": pending["record"]["version"],
            "build_number": pending["record"].get("build_number"),
            "pkg_path": pending["pkg_path"],
            "pkg_filename": pending["pkg_filename"],
            "pkg_exists": Path(pending["pkg_path"]).is_file(),
            "archive_dir": pending["archive_dir"],
        }

    emit("signing", signing_state["status"], **signing_state)
    emit(
        "status",
        "已读取项目发布配置与历史。",
        project_config=project_config,
        default_output_directory=str((root / project_config.get("default_output_directory", "dist")).resolve()),
        host_platform=platform.system(),
        host_architecture=platform.machine(),
        host_supported=(platform.system() == "Darwin" and platform.machine() == "arm64"),
        signing=signing_state,
        current_version=latest["version"] if latest else None,
        current_release_notes=latest["release_notes"] if latest else "",
        current_release_id=latest["release_id"] if latest else None,
        next_build_number=next_build_number(root, project_config),
        record_count=len(records),
        version_summaries=summaries,
        pending_recovery=pending_summary,
    )
    emit("result", "状态读取完成")


def main() -> int:
    """解析 CLI 子动作并分发执行，统一将取消与异常转为 JSON 行事件和退出码。"""
    parser = argparse.ArgumentParser(description="Back2Launch Release Builder Backend")
    parser.add_argument("--root", required=True)
    parser.add_argument(
        "--action",
        choices=("status", "inspect", "ensure-macos-signing", "init-signing", "check", "build", "recover"),
        required=True,
    )
    parser.add_argument("--config")
    args = parser.parse_args()

    # 注册中断信号处理器，将 SIGINT/SIGTERM 转为 Cancelled 以便安全回收子进程与临时目录。
    signal.signal(signal.SIGINT, cancelled)
    signal.signal(signal.SIGTERM, cancelled)

    try:
        root = root_path(args.root)
        project_config = load_project_config(root)

        if args.action == "status":
            emit_status(root, project_config)
        elif args.action == "inspect":
            signing_state = inspect_signing(root)
            emit("signing", signing_state["status"], **signing_state)
            emit("result", "固定签名状态检查完成")
        elif args.action == "ensure-macos-signing":
            enforce_supported_host()
            # 获取构建互斥锁，避免 Keychain 导入/信任授权与并发构建产生竞争。
            with build_lock(root):
                resolve_signing(root, emit)
                signing_state = inspect_signing(root)
            emit("signing", signing_state["status"], **signing_state)
            emit("result", "固定签名证书代码签名信任已就绪", progress=1.0)
        elif args.action == "init-signing":
            enforce_supported_host()
            signing_state = create_signing(root, emit)
            emit("signing", signing_state["status"], **signing_state)
            emit("result", "固定签名已初始化，后续构建始终复用该身份")
        elif args.action == "recover":
            recovered = recover_pending(root, project_config)
            emit(
                "result",
                "已完成未登记产物的正式历史恢复",
                progress=1.0,
                release_id=recovered["release_id"],
                path=recovered["pkg_path"],
                filename=recovered["pkg_filename"],
                sha256=recovered["pkg_sha256"],
                version=recovered["record"]["version"],
                build_number=recovered["record"].get("build_number"),
            )
        else:
            if not args.config:
                raise ReleaseError("缺少构建配置文件（--config）。")
            raw_config = json.loads(Path(args.config).read_text(encoding="utf-8"))
            config = validate_config(raw_config, project_config)
            if args.action == "check":
                info = check(root, config, project_config, allow_authorize=True)
                emit(
                    "result",
                    "预检通过，可开始构建完整安装包",
                    progress=1.0,
                    next_build_number=info["next_build_number"],
                    fingerprint=info["signing"]["fingerprint"],
                )
            else:
                build(root, config, project_config)
        return 0
    except Cancelled:
        emit("cancelled", "任务已取消，临时构建文件已自动清理")
        return 130
    except Exception as error:
        emit("error", str(error))
        return 1


if __name__ == "__main__":
    sys.exit(main())
