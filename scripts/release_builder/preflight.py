"""构建预检、配置校验、宿主架构与工具链检查以及构建并发互斥锁。"""
from __future__ import annotations

from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import platform
import shutil

from config import (
    DEFAULT_BUNDLE_ID,
    ReleaseError,
    normalize_release_notes,
    parse_version,
    validate_artifact_prefix,
)
from history import (
    local_state_dir,
    next_build_number,
    read_history_document,
    read_pending_commit,
)
from process_utils import emit, run
from signing import inspect_signing, resolve_signing


def root_path(value: str) -> Path:
    """解析项目根目录绝对路径，并校验核心源码、图标与发布配置文件齐全。"""
    root = Path(value).expanduser().resolve(strict=True)
    for name in (
        "Package.swift",
        "Sources/main.swift",
        "scripts/build.sh",
        "Resources/Icons/classic.png",
        "config/release/project_config.json",
    ):
        if not (root / name).is_file():
            raise ReleaseError(f"项目不完整：缺少 {name}")
    return root


def validate_config(value: dict, project_config: dict) -> dict:
    """校验并规范化本次构建的 JSON 配置（字段白名单、SemVer、更新说明、输出目录与产物前缀）。"""
    if not isinstance(value, dict):
        raise ReleaseError("构建配置必须是 JSON 对象。")
    allowed = {"version", "output_directory", "release_notes", "artifact_prefix"}
    required = {"version", "output_directory", "release_notes"}
    unknown = set(value) - allowed
    missing = required - set(value)
    if unknown:
        raise ReleaseError(f"构建配置包含未声明字段：{', '.join(sorted(unknown))}")
    if missing:
        raise ReleaseError(f"构建配置缺少必填字段：{', '.join(sorted(missing))}")
    if not all(isinstance(v, str) for v in value.values()):
        raise ReleaseError("构建配置字段值必须全部为字符串。")

    version = value["version"].strip()
    parse_version(version)
    notes = normalize_release_notes(value["release_notes"], allow_empty=False)

    output = Path(value["output_directory"].strip()).expanduser()
    if not output.is_absolute():
        raise ReleaseError("输出目录必须为绝对路径。")
    output_resolved = str(output.resolve())

    default_prefix = project_config["product"]["artifact_prefix"]
    prefix = validate_artifact_prefix(value.get("artifact_prefix", default_prefix) or default_prefix)

    return {
        "version": version,
        "output_directory": output_resolved,
        "release_notes": notes,
        "artifact_prefix": prefix,
    }


def pkg_filename(artifact_prefix: str, version: str, release_id: str) -> str:
    """生成带 release_id 短后缀的唯一 `.pkg` 文件名，防止同版本重复构建发生覆盖冲突。"""
    short_id = release_id.replace("-", "")[:8].lower()
    return f"{artifact_prefix}-{version}-arm64-{short_id}.pkg"


def ensure_output_directory_writable(output: Path) -> None:
    """校验输出路径非普通文件/失效符号链接，并沿父目录向上检查最近已存在祖先目录的可写权限。"""
    if output.exists() and not output.is_dir():
        raise ReleaseError(f"输出路径不是目录：{output}")
    if output.is_symlink():
        target = output.resolve()
        if not target.is_dir():
            raise ReleaseError(f"输出目录符号链接目标无效：{output}")
    parent = output
    while not parent.exists():
        parent = parent.parent
    if not parent.is_dir() or not os.access(parent, os.W_OK):
        raise ReleaseError(f"输出目录不可写：{output}")


def enforce_supported_host() -> None:
    """强约束仅允许在 Apple Silicon macOS（Darwin/arm64）宿主机上执行构建与签名操作。"""
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ReleaseError(
            f"构建器仅支持 Apple Silicon Mac (macos / arm64)，当前环境为 {platform.system()} / {platform.machine()}。"
        )


def check_tools() -> str:
    """检查 macOS 编译、签名、打包及 Git 工具链是否就绪，并返回当前 Swift 版本字符串。"""
    for tool in (
        "swift", "swiftc", "iconutil", "codesign", "security",
        "openssl", "pkgbuild", "productbuild", "pkgutil", "lipo", "git",
    ):
        if not shutil.which(tool):
            raise ReleaseError(f"缺少构建工具：{tool}")
    swift_version = run(["swift", "--version"], capture=True).splitlines()[0].strip()
    run(["xcrun", "--show-sdk-path"], capture=True)
    return swift_version


def collect_git_source_info(root: Path) -> dict:
    """采集当前仓库的 `HEAD` 提交哈希与工作区脏状态，用于写入发布历史溯源字段。"""
    commit = run(["git", "rev-parse", "HEAD"], cwd=root, capture=True).strip()
    status_out = run(["git", "status", "--porcelain"], cwd=root, capture=True)
    dirty = bool(status_out.strip())
    return {
        "status": "recorded",
        "git_commit": commit,
        "git_dirty": dirty,
    }


def check(root: Path, config: dict, project_config: dict, *, allow_authorize: bool = True) -> dict:
    """执行构建前完整预检：宿主架构、工具链、历史完整性、未恢复事务阻断、输出权限与固定签名状态。"""
    enforce_supported_host()
    emit("stage", "检查构建环境与工具链", progress=0.08)
    swift_version = check_tools()
    emit("log", f"Swift 工具链：{swift_version}")

    # 只读校验正式历史完整性，并阻断存在未恢复 pending_commit 时的并发新构建。
    read_history_document(root, project_config)
    pending = read_pending_commit(root)
    if pending is not None:
        raise ReleaseError(
            f"检测到未完成的发布事务（release_id={pending['release_id']}），请先执行“恢复登记”后再开始新构建。"
        )

    output = Path(config["output_directory"])
    ensure_output_directory_writable(output)

    emit("stage", "检查固定签名身份", progress=0.14)
    signing_state = inspect_signing(root)
    emit("signing", signing_state["status"], **signing_state)
    if signing_state["status"] in ("needs_trust", "needs_import") and allow_authorize:
        resolve_signing(root, emit)
        signing_state = inspect_signing(root)
        emit("signing", signing_state["status"], **signing_state)
    if signing_state["status"] != "ready":
        raise ReleaseError(signing_state.get("detail") or "固定签名身份未就绪。")

    emit("log", f"目标平台：macos / arm64；封装格式：.pkg（常驻后台自动启停）；Bundle ID：{DEFAULT_BUNDLE_ID}")
    emit("log", f"固定签名证书：{signing_state['common_name']} ({signing_state['fingerprint']})")
    return {
        "swift_version": swift_version,
        "signing": signing_state,
        "next_build_number": next_build_number(root, project_config),
    }


@contextmanager
def build_lock(root: Path):
    """通过非阻塞文件排他锁（`fcntl.flock`）保证同一仓库同时只运行一个构建/授权/恢复任务。"""
    local = local_state_dir(root)
    local.mkdir(parents=True, exist_ok=True)
    with (local / "build.lock").open("a") as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ReleaseError("已有构建任务正在运行，请等待它结束。") from None
        yield local
