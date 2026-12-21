"""发布历史 schema v2 结构校验与按版本聚合摘要。"""
from __future__ import annotations

from datetime import datetime
from pathlib import Path
import re
import uuid

from config import ReleaseError, normalize_release_notes, parse_version

HISTORY_SCHEMA_VERSION = 2
_SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
_SHA1_RE = re.compile(r"^[0-9A-F]{40}$")


def validate_product(product: dict) -> dict:
    """校验历史文档或记录中的产品三元组标识（`app_id`、`product_id`、`channel`）。"""
    if not isinstance(product, dict):
        raise ReleaseError("历史记录缺少有效 product 身份。")
    for key in ("app_id", "product_id", "channel"):
        value = product.get(key)
        if not isinstance(value, str) or not value.strip():
            raise ReleaseError(f"历史记录 product.{key} 无效。")
    return product


def _ensure_no_absolute_path_in_artifacts(artifacts: list) -> None:
    """校验产物列表不含本机路径分隔符，且文件大小与 SHA-256 合法（本机路径单独存于 local_artifacts）。"""
    for item in artifacts:
        if not isinstance(item, dict):
            raise ReleaseError("历史记录 artifacts 条目必须是对象。")
        filename = item.get("filename", "")
        if not isinstance(filename, str) or not filename or "/" in filename or "\\" in filename:
            raise ReleaseError(f"历史记录产物文件名不得包含路径分隔符或本机绝对路径：{filename!r}")
        if not isinstance(item.get("size_bytes"), int) or item["size_bytes"] <= 0:
            raise ReleaseError("历史记录产物 size_bytes 必须为正整数。")
        sha256 = item.get("sha256", "")
        if not isinstance(sha256, str) or not _SHA256_RE.fullmatch(sha256):
            raise ReleaseError("历史记录产物 sha256 格式无效。")


def validate_record(record: dict) -> dict:
    """校验单条 schema v2 发布记录的完整契约。

    除基础 UUID/SemVer/时区时间/无绝对路径约束外，非 `legacy_migrated` 新记录必须包含
    正整数构建号、已校验签名与真实 `CDHash`、`.pkg` 安装契约及源码快照记录。
    """
    if not isinstance(record, dict):
        raise ReleaseError("历史记录条目必须是 JSON 对象。")
    if record.get("schema_version") != HISTORY_SCHEMA_VERSION:
        raise ReleaseError(f"不支持的历史记录 schema_version：{record.get('schema_version')!r}")
    release_id = record.get("release_id")
    if not isinstance(release_id, str) or not release_id:
        raise ReleaseError("历史记录缺少 release_id。")
    try:
        uuid.UUID(release_id)
    except ValueError as error:
        raise ReleaseError(f"历史记录 release_id 不是有效 UUID：{release_id}") from error

    validate_product(record.get("product"))
    parse_version(record.get("version", ""))

    legacy = bool(record.get("legacy_migrated", False))
    notes = record.get("release_notes")
    if not isinstance(notes, str):
        raise ReleaseError("历史记录 release_notes 必须是字符串。")
    if not legacy:
        normalize_release_notes(notes, allow_empty=False)

    published_at = record.get("published_at")
    if not isinstance(published_at, str):
        raise ReleaseError("历史记录缺少 published_at。")
    try:
        dt = datetime.fromisoformat(published_at)
    except ValueError as error:
        raise ReleaseError(f"历史记录 published_at 格式无效：{published_at}") from error
    if dt.tzinfo is None:
        raise ReleaseError("历史记录 published_at 必须包含时区。")

    status = record.get("status")
    if status not in ("published", "retracted"):
        raise ReleaseError(f"历史记录 status 无效：{status!r}")

    if "path" in record:
        raise ReleaseError("正式发布历史不得保存本机绝对路径字段 path。")

    artifacts = record.get("artifacts")
    if not isinstance(artifacts, list):
        raise ReleaseError("历史记录缺少 artifacts 列表。")
    _ensure_no_absolute_path_in_artifacts(artifacts)

    if not legacy:
        build_number = record.get("build_number")
        # 使用精确类型判断排除 bool（Python 中 bool 是 int 的子类）。
        if type(build_number) is not int or build_number <= 0:
            raise ReleaseError("新发布记录必须包含正整数 build_number。")
        if not artifacts:
            raise ReleaseError("新发布记录必须包含至少一条已校验产物记录。")
        signing = record.get("signing")
        if not isinstance(signing, dict) or signing.get("status") != "verified":
            raise ReleaseError("新发布记录缺少已验证的 signing 信息。")
        if not _SHA1_RE.fullmatch(signing.get("certificate_sha1", "")):
            raise ReleaseError("新发布记录签名证书指纹无效。")
        cdhash = signing.get("cdhash")
        if not isinstance(cdhash, str) or not re.fullmatch(r"[0-9a-f]{20,}", cdhash):
            raise ReleaseError("新发布记录必须包含非空真实 cdhash。")
        installation = record.get("installation")
        if not isinstance(installation, dict) or installation.get("package_format") != "pkg":
            raise ReleaseError("新发布记录缺少有效的 installation(.pkg) 契约。")
        source = record.get("source")
        if not isinstance(source, dict) or source.get("status") != "recorded":
            raise ReleaseError("新发布记录缺少 source 快照与源码提交记录。")
    return record


def latest_published_record(records: list[dict], *, product_id: str | None = None) -> dict | None:
    """在 `status == "published"` 记录中按 `(SemVer, published_at)` 选出最新正式版本。"""
    candidates = [
        r for r in records
        if r.get("status") == "published"
        and (product_id is None or r.get("product", {}).get("product_id") == product_id)
    ]
    if not candidates:
        return None
    return max(
        candidates,
        key=lambda item: (
            parse_version(item["version"]),
            datetime.fromisoformat(item["published_at"]),
        ),
    )


def summarize_versions(records: list[dict], local_map: dict[str, dict]) -> list[dict]:
    """按规范化版本号去重归组（版本号数值降序、同版本内按发布时间降序），并关联本机产物存在状态。"""
    grouped: dict[str, list[dict]] = {}
    for record in records:
        grouped.setdefault(record["version"], []).append(record)

    summaries: list[dict] = []
    for version in sorted(grouped.keys(), key=parse_version, reverse=True):
        builds = sorted(
            grouped[version],
            key=lambda r: datetime.fromisoformat(r["published_at"]),
            reverse=True,
        )
        latest = builds[0]
        enriched_builds = []
        for b in builds:
            rid = b["release_id"]
            local_entry = local_map.get(rid)
            local_path = local_entry.get("path") if isinstance(local_entry, dict) else None
            local_exists = bool(local_path and Path(local_path).is_file())
            enriched_builds.append({
                "release_id": rid,
                "version": b["version"],
                "build_number": b.get("build_number"),
                "published_at": b["published_at"],
                "release_notes": b["release_notes"],
                "status": b["status"],
                "artifacts": b.get("artifacts", []),
                "signing": b.get("signing", {}),
                "source": b.get("source", {}),
                "legacy_migrated": bool(b.get("legacy_migrated", False)),
                "local_artifact_path": local_path if local_exists else None,
                "local_artifact_exists": local_exists,
            })
        summaries.append({
            "version": version,
            "latest_release_id": latest["release_id"],
            "latest_published_at": latest["published_at"],
            "latest_release_notes": latest["release_notes"],
            "build_count": len(builds),
            "builds": enriched_builds,
        })
    return summaries
