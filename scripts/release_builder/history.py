"""Git 追踪的正式发布历史（schema v2）读写、事务提交、本机产物映射与崩溃恢复。

普通读取（`read_history`、`read_history_document`）严格只读，绝不改写受版本控制的文件。
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import tempfile

from config import (
    DEFAULT_BUNDLE_ID,
    DEFAULT_CHANNEL,
    DEFAULT_PRODUCT_ID,
    ReleaseError,
    parse_version,
)
from history_schema import (
    HISTORY_SCHEMA_VERSION,
    latest_published_record,
    summarize_versions,
    validate_product,
    validate_record,
)
from process_utils import sync_directory

__all__ = [
    "HISTORY_SCHEMA_VERSION",
    "archives_dir",
    "atomic_write_json",
    "atomic_write_text",
    "clear_pending_commit",
    "commit_release_transaction",
    "history_path",
    "latest_published_record",
    "local_artifacts_path",
    "local_state_dir",
    "next_build_number",
    "pending_commit_path",
    "read_history",
    "read_history_document",
    "read_local_artifacts",
    "read_pending_commit",
    "record_local_artifact",
    "release_notes_path",
    "summarize_versions",
    "validate_product",
    "validate_record",
    "version_metadata_path",
    "write_pending_commit",
]


def history_path(root: Path, project_config: dict | None = None) -> Path:
    relative = (project_config or {}).get("history_path", "config/release/release_history.json")
    return Path(root) / relative


def version_metadata_path(root: Path, project_config: dict | None = None) -> Path:
    relative = (project_config or {}).get("version_metadata_path", "config/release/version.json")
    return Path(root) / relative


def release_notes_path(root: Path, project_config: dict | None = None) -> Path:
    relative = (project_config or {}).get("release_notes_path", "config/release/release_notes.txt")
    return Path(root) / relative


# 本地非 Git 追踪运行态目录（保存构建锁、本机产物路径映射、待恢复凭据与构建归档）。
def local_state_dir(root: Path) -> Path:
    return Path(root) / ".local/release_builder"


def local_artifacts_path(root: Path) -> Path:
    return local_state_dir(root) / "local_artifacts.json"


def pending_commit_path(root: Path) -> Path:
    return local_state_dir(root) / "pending_commit.json"


def archives_dir(root: Path) -> Path:
    return local_state_dir(root) / "archives"


def atomic_write_text(path: Path, text: str) -> None:
    """通过同目录临时文件 + fsync + os.replace + 目录 fsync 实现原子文本写入。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", prefix=f".{path.name}.", suffix=".tmp",
            dir=path.parent, delete=False,
        ) as stream:
            temporary = Path(stream.name)
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        sync_directory(path.parent)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def atomic_write_json(path: Path, payload: dict | list) -> None:
    """将对象格式化为带尾随换行的 UTF-8 JSON 并原子落盘。"""
    content = json.dumps(payload, ensure_ascii=False, indent=2) + "\n"
    atomic_write_text(path, content)


def _empty_document(project_config: dict | None = None) -> dict:
    product = (project_config or {}).get("product", {})
    return {
        "schema_version": HISTORY_SCHEMA_VERSION,
        "product": {
            "app_id": product.get("app_id", DEFAULT_BUNDLE_ID),
            "product_id": product.get("product_id", DEFAULT_PRODUCT_ID),
            "channel": product.get("channel", DEFAULT_CHANNEL),
        },
        "current_release_id": None,
        "records": [],
    }


def read_history_document(root: Path, project_config: dict | None = None) -> dict:
    """严格只读加载正式发布历史文档；检测 Git 冲突标记并校验 schema v2 完整性，绝不改写仓库文件。"""
    path = history_path(root, project_config)
    if not path.exists():
        return _empty_document(project_config)
    try:
        raw = path.read_text(encoding="utf-8")
        if "<<<<<<<" in raw or "=======" in raw or ">>>>>>>" in raw:
            raise ReleaseError(f"正式历史存在未解决的 Git 合并冲突标记：{path}")
        doc = json.loads(raw)
    except ReleaseError:
        raise
    except (OSError, ValueError, UnicodeError) as error:
        raise ReleaseError(f"无法读取正式构建历史 {path}：{error}") from error

    if not isinstance(doc, dict):
        raise ReleaseError(f"正式构建历史根节点必须是 JSON 对象（未知或旧版未迁移格式）：{path}")
    if doc.get("schema_version") != HISTORY_SCHEMA_VERSION:
        raise ReleaseError(f"不支持的正式构建历史 schema_version：{doc.get('schema_version')!r}")
    validate_product(doc.get("product"))
    records = doc.get("records")
    if not isinstance(records, list):
        raise ReleaseError("正式构建历史缺少 records 列表。")

    seen_ids: set[str] = set()
    for record in records:
        validate_record(record)
        rid = record["release_id"]
        if rid in seen_ids:
            raise ReleaseError(f"正式构建历史包含重复 release_id：{rid}")
        seen_ids.add(rid)

    current_id = doc.get("current_release_id")
    if current_id is not None and current_id not in seen_ids:
        raise ReleaseError(f"正式构建历史 current_release_id 指向不存在的记录：{current_id}")
    return doc


def read_history(root: Path, project_config: dict | None = None) -> list[dict]:
    """读取全部历史记录，并按 `(SemVer 版本号, published_at)` 降序返回。"""
    doc = read_history_document(root, project_config)
    return sorted(
        doc["records"],
        key=lambda item: (
            parse_version(item["version"]),
            datetime.fromisoformat(item["published_at"]),
        ),
        reverse=True,
    )


def next_build_number(root: Path, project_config: dict | None = None) -> int:
    """计算单调递增的下一个构建号，综合取配置下限、记录总数与历史最大构建号之后加一。"""
    doc = read_history_document(root, project_config)
    floor = int((project_config or {}).get("versioning", {}).get("build_number_floor", 0))
    highest = max(floor, len(doc["records"]))
    for record in doc["records"]:
        bn = record.get("build_number")
        if isinstance(bn, int) and bn > highest:
            highest = bn
    return highest + 1


def read_local_artifacts(root: Path) -> dict[str, dict]:
    """读取本机产物路径映射（`release_id -> 路径/SHA-256`），文件缺失或损坏时静默回退为空映射。"""
    path = local_artifacts_path(root)
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return {}
        return {k: v for k, v in data.items() if isinstance(k, str) and isinstance(v, dict)}
    except (OSError, ValueError, UnicodeError):
        return {}


def record_local_artifact(root: Path, release_id: str, pkg_path: Path, sha256: str) -> None:
    """在本机非追踪状态文件中登记已发布 `.pkg` 的绝对路径，与 Git 历史解耦。"""
    mapping = read_local_artifacts(root)
    mapping[release_id] = {
        "path": str(pkg_path),
        "filename": pkg_path.name,
        "sha256": sha256,
        "recorded_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    }
    atomic_write_json(local_artifacts_path(root), mapping)


def write_pending_commit(root: Path, payload: dict) -> None:
    """写入待恢复事务凭据；在 `.pkg` 已排他发布但正式元数据尚未提交完成时用于崩溃恢复。"""
    atomic_write_json(pending_commit_path(root), payload)


def read_pending_commit(root: Path) -> dict | None:
    """读取未完成提交的恢复凭据；存在但格式损坏时抛错阻断新构建。"""
    path = pending_commit_path(root)
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict) or "release_id" not in data or "record" not in data:
            raise ReleaseError(f"待恢复事务凭据损坏：{path}")
        return data
    except ReleaseError:
        raise
    except (OSError, ValueError, UnicodeError) as error:
        raise ReleaseError(f"无法读取待恢复事务凭据 {path}：{error}") from error


def clear_pending_commit(root: Path) -> None:
    """在正式元数据事务提交成功后清理恢复凭据。"""
    path = pending_commit_path(root)
    if path.exists():
        path.unlink()


def commit_release_transaction(root: Path, project_config: dict, record: dict) -> dict:
    """事务化提交 `version.json`、`release_notes.txt` 与 `release_history.json`（历史文件最后落盘）。

    当完全相同的 `release_id` 与记录内容已存在时保持幂等；部分写入失败时按逆序回滚已改写文件。
    """
    validate_record(record)
    doc = read_history_document(root, project_config)
    by_id = {item["release_id"]: item for item in doc["records"]}
    rid = record["release_id"]
    if rid in by_id:
        if by_id[rid] != record:
            raise ReleaseError(f"发布记录冲突：release_id={rid} 已存在且内容不一致。")
        new_records = list(doc["records"])
    else:
        new_records = [record] + list(doc["records"])

    new_records.sort(
        key=lambda item: datetime.fromisoformat(item["published_at"]),
        reverse=True,
    )
    highest = latest_published_record(new_records)
    new_doc = {
        "schema_version": HISTORY_SCHEMA_VERSION,
        "product": doc["product"],
        "current_release_id": highest["release_id"] if highest else rid,
        "records": new_records,
    }

    # 以当前权威已发布记录为准，同步生成源码版本元数据与更新说明文件内容。
    authoritative = highest if highest is not None else record
    version_payload = {
        "version": authoritative["version"],
        "build_number": authoritative.get("build_number"),
        "release_id": authoritative["release_id"],
        "published_at": authoritative["published_at"],
    }
    notes_text = authoritative["release_notes"].rstrip("\n") + "\n"

    targets = [
        (version_metadata_path(root, project_config), json.dumps(version_payload, ensure_ascii=False, indent=2) + "\n"),
        (release_notes_path(root, project_config), notes_text),
        (history_path(root, project_config), json.dumps(new_doc, ensure_ascii=False, indent=2) + "\n"),
    ]

    backups: list[tuple[Path, bytes | None]] = [
        (target, target.read_bytes() if target.exists() else None)
        for target, _content in targets
    ]
    written: list[tuple[Path, bytes | None]] = []

    # 依次原子写入三个目标文件；若中途出错则按逆序恢复备份（新创建文件则删除）。
    try:
        for (target, content), (_, previous) in zip(targets, backups):
            atomic_write_text(target, content)
            written.append((target, previous))
    except Exception as commit_error:
        rollback_failures: list[str] = []
        for target, previous in reversed(written):
            try:
                if previous is None:
                    if target.exists():
                        target.unlink()
                else:
                    atomic_write_text(target, previous.decode("utf-8"))
            except Exception as rb_error:
                rollback_failures.append(f"{target}: {rb_error}")
        if rollback_failures:
            raise ReleaseError(
                f"提交正式元数据失败：{commit_error}；回滚以下文件失败：{'; '.join(rollback_failures)}"
            ) from commit_error
        raise ReleaseError(f"提交正式元数据失败（已回滚变更）：{commit_error}") from commit_error

    return new_doc
