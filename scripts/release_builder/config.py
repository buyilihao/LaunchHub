"""项目发布配置加载、版本号/更新说明契约校验与共享常量定义。"""
from __future__ import annotations

import json
from pathlib import Path
import re

BUILDER_VERSION = "2.0.0"
PROJECT_CONFIG_RELATIVE = Path("config/release/project_config.json")
DEFAULT_BUNDLE_ID = "local.back2launch.Back2Launchpad"
DEFAULT_DOCK_PLUGIN_ID = "local.back2launch.Back2Launchpad.DockTile"
DEFAULT_SIGNING_DIRECTORY = "release_signing/identity"
DEFAULT_PRODUCT_ID = "back2launch"
DEFAULT_CHANNEL = "direct"
DEFAULT_ARTIFACT_PREFIX = "Back2Launch"

_SEMVER_RE = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
_CONTROL_CHARS_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")
_PREFIX_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")


class ReleaseError(Exception):
    """发布构建流程中用于阻断执行的可预期业务与校验异常。"""
    pass


def signing_directory_name(value: str) -> str:
    """校验签名目录必须指向项目固定路径，防止误切到其他签名身份目录。"""
    if value != DEFAULT_SIGNING_DIRECTORY:
        raise ReleaseError("签名材料必须使用项目固定目录 release_signing/identity。")
    return value


def parse_version(value: str) -> tuple[int, int, int]:
    """解析严格三段 SemVer 版本号（不含前导零），返回整数三元组用于数值比较。"""
    if not isinstance(value, str):
        raise ReleaseError("版本号必须是字符串。")
    trimmed = value.strip()
    match = _SEMVER_RE.fullmatch(trimmed)
    if not match:
        raise ReleaseError("版本号格式必须为三段数字 major.minor.patch（例如 1.0.8，不允许前导零）。")
    return tuple(int(part) for part in match.groups())  # type: ignore[return-value]


def normalize_release_notes(value: str, *, allow_empty: bool = False) -> str:
    """统一更新说明换行符、剔除行尾空白并校验控制字符与长度上限。"""
    if not isinstance(value, str):
        raise ReleaseError("更新内容必须是字符串。")
    normalized = value.replace("\r\n", "\n").replace("\r", "\n")
    if _CONTROL_CHARS_RE.search(normalized):
        raise ReleaseError("更新内容包含不支持的控制字符，请移除后重试。")
    lines = [line.rstrip() for line in normalized.split("\n")]
    normalized = "\n".join(lines).strip()
    if not allow_empty and not normalized:
        raise ReleaseError("正式发布必须填写更新内容，不能为空。")
    if len(normalized) > 20000:
        raise ReleaseError("更新内容不能超过 20000 字。")
    return normalized


def validate_artifact_prefix(value: str) -> str:
    """校验产物文件名前缀的字符集与长度约束。"""
    if not isinstance(value, str) or not _PREFIX_RE.fullmatch(value.strip()):
        raise ReleaseError("产物前缀仅允许字母、数字、点、下划线或短横线，且长度不超过 64。")
    return value.strip()


def load_project_config(root: Path) -> dict:
    """加载并强校验 `config/release/project_config.json` 中的项目级发布不变量。

    强制约束 Apple Silicon macOS (macos/arm64)、常驻后台应用仅交付 `.pkg`、
    固定 Bundle ID 与签名目录，以及禁用 Windows 目标与可复用构建缓存。
    """
    path = Path(root) / PROJECT_CONFIG_RELATIVE
    if not path.is_file():
        raise ReleaseError(f"缺少项目发布适配配置：{PROJECT_CONFIG_RELATIVE}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, UnicodeError) as error:
        raise ReleaseError(f"无法读取项目发布适配配置：{error}") from error
    if not isinstance(data, dict) or data.get("schema_version") != 1:
        raise ReleaseError("项目发布适配配置 schema_version 不受支持。")
    if data.get("platform") != "macos" or data.get("architecture") != "arm64":
        raise ReleaseError("本项目仅声明并支持 Apple Silicon macOS (macos / arm64) 构建目标。")
    if data.get("windows_enabled") is not False:
        raise ReleaseError("本项目未启用 Windows 远程构建目标。")
    if data.get("reusable_cache_enabled") is not False:
        raise ReleaseError("本项目声明不保留可复用构建缓存。")
    installation = data.get("installation")
    if not isinstance(installation, dict):
        raise ReleaseError("项目发布配置缺少 installation 声明。")
    if installation.get("resident_background") is not True or installation.get("package_format") != "pkg":
        raise ReleaseError("常驻后台应用必须声明并交付 .pkg 完整安装包，不得静默回退为 .dmg。")
    signing = data.get("signing")
    if not isinstance(signing, dict) or signing.get("bundle_id") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("项目发布配置缺少有效的固定签名声明。")
    signing_directory_name(signing.get("directory", ""))
    product = data.get("product")
    if not isinstance(product, dict) or product.get("app_id") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("项目发布配置缺少有效的产品身份声明。")
    validate_artifact_prefix(product.get("artifact_prefix", ""))
    return data
