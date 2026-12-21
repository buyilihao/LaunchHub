"""已签名 Bundle 与最终 `.pkg` 载荷的完整性、签名、CDHash、Entitlements 及架构校验。"""
from __future__ import annotations

import hashlib
from pathlib import Path
import plistlib
import re
from typing import Callable

from config import DEFAULT_BUNDLE_ID, DEFAULT_DOCK_PLUGIN_ID, ReleaseError
from process_utils import run as default_run


def verify_signed_bundle(
    bundle: Path,
    *,
    expected_identifier: str,
    expected_fingerprint: str,
    expected_executable_name: str,
    expected_entitlements: dict | None,
    work: Path,
    tag: str,
    run: Callable = default_run,
) -> dict:
    """对已签名 Bundle 执行完整深度签名、Designated Requirement、证书指纹、Entitlements 与 arm64 校验并返回真实 CDHash。"""
    requirement = f'=anchor H"{expected_fingerprint}" and identifier "{expected_identifier}"'
    run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", "--test-requirement", requirement, bundle], capture=True)

    # 必须使用 `-dvvv`（三个 v）才能输出真实非空 CDHash，并同步校验 Identifier、Authority 且严禁 ad-hoc 签名。
    details = run(["codesign", "-dvvv", bundle], capture=True)
    id_match = re.search(r"^Identifier=(.+)$", details, re.MULTILINE)
    if not id_match or id_match.group(1).strip() != expected_identifier:
        raise ReleaseError(f"签名 Identifier 与预期不一致：{bundle.name}")
    if re.search(r"^Signature=adhoc\b", details, re.MULTILINE | re.IGNORECASE):
        raise ReleaseError(f"严禁 ad-hoc 签名产物：{bundle.name}")
    authorities = re.findall(r"^Authority=(.+)$", details, re.MULTILINE)
    if not authorities or not any(a.strip() for a in authorities):
        raise ReleaseError(f"签名缺少有效 Authority：{bundle.name}")
    cdhash_match = re.search(r"^CDHash=([0-9a-fA-F]{20,})$", details, re.MULTILINE)
    if not cdhash_match:
        raise ReleaseError(f"未能从 codesign -dvvv 提取到有效 CDHash：{bundle.name}")
    cdhash = cdhash_match.group(1).lower()

    # 校验 Designated Requirement 精确绑定预期的 40 位 SHA-1 证书指纹与 Bundle ID。
    designated = run(["codesign", "-d", "-r-", bundle], capture=True)
    expected_dr = re.compile(
        r'designated => (?:anchor|certificate root) = H"' + re.escape(expected_fingerprint)
        + r'" and identifier "' + re.escape(expected_identifier) + r'"',
        re.IGNORECASE,
    )
    if not any(expected_dr.fullmatch(line.strip()) for line in designated.splitlines()):
        raise ReleaseError(f"Designated Requirement 未绑定预期 40 位指纹和标识：{bundle.name}")

    # 提取叶证书并核对实际 SHA-1 指纹与固定签名身份完全一致。
    prefix = work / f"cert-{tag}-"
    run(["codesign", "-d", "--extract-certificates=" + str(prefix), bundle], capture=True)
    certificate = Path(str(prefix) + "0").read_bytes()
    if hashlib.sha1(certificate).hexdigest().upper() != expected_fingerprint:
        raise ReleaseError(f"构建产物证书指纹与固定身份不一致：{bundle.name}")

    # 提取签名内嵌 entitlements 并与发布配置声明精确比对（防止无声明权限漂移）。
    ent_output = run(["codesign", "-d", "--entitlements", ":-", bundle], capture=True)
    xml_start = ent_output.find("<?xml")
    actual_entitlements: dict = {}
    if xml_start != -1:
        xml_end = ent_output.rfind("</plist>")
        if xml_end == -1:
            raise ReleaseError(f"无法解析签名 entitlements：{bundle.name}")
        parsed = plistlib.loads(ent_output[xml_start:xml_end + len("</plist>")].encode("utf-8"))
        if isinstance(parsed, dict):
            actual_entitlements = parsed
    declared = expected_entitlements or {}
    if actual_entitlements != declared:
        raise ReleaseError(f"签名能力声明（entitlements）与发布配置不一致：{bundle.name}")

    # 严格校验可执行 Mach-O 二进制仅包含 arm64 单架构切片。
    executable = bundle / "Contents/MacOS" / expected_executable_name
    arches = run(["lipo", "-archs", executable], capture=True).strip().split()
    if arches != ["arm64"]:
        raise ReleaseError(f"可执行文件架构必须仅为 arm64，实际为 {arches}：{bundle.name}")

    return {
        "identifier": expected_identifier,
        "certificate_sha1": expected_fingerprint,
        "cdhash": cdhash,
        "authority": authorities[0].strip(),
        "arches": arches,
        "entitlements_verified": True,
    }


def verify_pkg_payload(
    extracted_app: Path,
    *,
    expected_version: str,
    expected_build_number: int,
    expected_notes: str,
    expected_fingerprint: str,
    work: Path,
    run: Callable = default_run,
) -> dict:
    """终验 `.pkg` 解包后的 `Back2Launch.app`：核对 Info.plist、更新说明，并对 DockTile 插件与主应用逐一执行签名校验。"""
    info_path = extracted_app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    if info.get("CFBundleIdentifier") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("最终 PKG 内应用 Bundle ID 不一致。")
    if info.get("CFBundleShortVersionString") != expected_version:
        raise ReleaseError("最终 PKG 内应用版本号与本次发布不一致。")
    if info.get("CFBundleVersion") != str(expected_build_number):
        raise ReleaseError("最终 PKG 内应用构建号与本次发布不一致。")

    notes_file = extracted_app / "Contents/Resources/ReleaseNotes.txt"
    if not notes_file.is_file():
        raise ReleaseError("最终 PKG 内应用缺少 ReleaseNotes.txt。")
    actual_notes = notes_file.read_text(encoding="utf-8").rstrip("\n")
    if actual_notes != expected_notes:
        raise ReleaseError("最终 PKG 内更新说明与本次提交不一致。")

    plugin = extracted_app / "Contents/PlugIns/Back2LaunchpadDockTile.docktileplugin"
    if not plugin.is_dir():
        raise ReleaseError("最终 PKG 内应用缺少 DockTile 插件。")

    plugin_info = verify_signed_bundle(
        plugin,
        expected_identifier=DEFAULT_DOCK_PLUGIN_ID,
        expected_fingerprint=expected_fingerprint,
        expected_executable_name="Back2LaunchpadDockTile",
        expected_entitlements=None,
        work=work,
        tag="plugin",
        run=run,
    )
    app_info = verify_signed_bundle(
        extracted_app,
        expected_identifier=DEFAULT_BUNDLE_ID,
        expected_fingerprint=expected_fingerprint,
        expected_executable_name="Back2Launch",
        expected_entitlements=None,
        work=work,
        tag="app",
        run=run,
    )
    return {
        "app": app_info,
        "dock_plugin": plugin_info,
    }
