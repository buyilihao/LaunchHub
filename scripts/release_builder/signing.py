"""Back2Launch 发布专用的单一固定本地签名身份管理。

被动检查（`inspect_signing`）仅校验仓库签名材料并执行只读 Keychain 查询，不修改信任设置、
不触发系统弹窗，准确区分 ready、needs_trust（CSSMERR_TP_NOT_TRUSTED）、needs_import、
conflict 与 uninitialized 状态。

仅 `resolve_signing`（由显式信任授权、预检或构建触发）会针对仓库固定的唯一证书修改用户默认
Keychain。私钥与密码绝不会进入事件、日志、诊断信息、草稿或发布历史。
"""
from __future__ import annotations

import hashlib
from pathlib import Path
import platform
import re
import shlex
import shutil
import tempfile
from typing import Callable

from config import DEFAULT_BUNDLE_ID, DEFAULT_SIGNING_DIRECTORY, ReleaseError
from signing_material import (
    COMMON_NAME,
    LOCK_PATH,
    PRIVATE_DIRECTORY,
    PUBLIC_PIN_PATH,
    VALIDITY_DAYS,
    SigningIdentity,
    SigningMaterial as _Material,
    generate_signing_material as _generate,
    load_signing_material as _load,
    parse_pem_certificates as _pem_certificates,
    persist_signing_material as _persist,
    run_security_command as _run,
    signing_lock as _lock,
    signing_paths as _paths,
    validate_signing_archive as _validate_archive,
)
from verification import verify_signed_bundle

__all__ = [
    "COMMON_NAME",
    "LOCK_PATH",
    "PRIVATE_DIRECTORY",
    "PUBLIC_PIN_PATH",
    "VALIDITY_DAYS",
    "SigningIdentity",
    "create_signing",
    "inspect_signing",
    "resolve_signing",
    "verify_signed_bundle",
]


def _tools() -> tuple[str, str]:
    """校验当前为 macOS 且具备 `/usr/bin/security`、`/usr/bin/codesign` 与 `openssl`。"""
    if platform.system() != "Darwin":
        raise ReleaseError("固定本地签名仅支持 macOS。")
    security = "/usr/bin/security"
    openssl = shutil.which("openssl")
    if not Path(security).is_file() or not Path("/usr/bin/codesign").is_file() or not openssl:
        raise ReleaseError("缺少 security、codesign 或 openssl，无法准备固定签名身份。")
    return security, openssl


def _keychain(security: str) -> Path:
    """解析当前用户的默认 Keychain 绝对路径；绝不跨其他 Keychain 模糊查找。"""
    output = _run([security, "default-keychain", "-d", "user"], "读取默认用户钥匙串").stdout
    try:
        parts = shlex.split(output.decode("utf-8"))
        if len(parts) != 1:
            raise ValueError
        path = Path(parts[0])
        if not path.is_absolute() or not path.is_file():
            raise ValueError
    except (ValueError, UnicodeError):
        raise ReleaseError("无法确定当前用户的默认钥匙串；不会搜索其他钥匙串。") from None
    return path


def _inventory(security: str, keychain: Path) -> tuple[set[str], set[str], set[str]]:
    """查询默认 Keychain 中与 COMMON_NAME 匹配的集合，返回 `(公开证书 SHA-1, 全部签名身份, 受信任有效身份)`。"""
    def identities(valid: bool) -> set[str]:
        command = [security, "find-identity"] + (["-v"] if valid else [])
        output = _run(command + ["-p", "codesigning", str(keychain)], "读取签名身份").stdout
        matches = re.findall(rb'\b([0-9a-fA-F]{40})\s+"([^"\r\n]+)"', output)
        return {
            fingerprint.decode("ascii").upper()
            for fingerprint, name in matches
            if name == COMMON_NAME.encode("utf-8")
        }

    # 退出码 44（errSecItemNotFound）表示 Keychain 中尚无同名证书，属于正常空状态。
    result = _run(
        [security, "find-certificate", "-a", "-c", COMMON_NAME, "-p", str(keychain)],
        "读取同名公开签名证书",
        accepted=(0, 44),
    )
    certificates = _pem_certificates(result.stdout)
    if result.stdout.strip() and not certificates:
        raise ReleaseError("钥匙串证书查询返回了无法解析的非空内容；禁止猜测或更换身份。")
    return (
        {hashlib.sha1(certificate).hexdigest().upper() for certificate in certificates},
        identities(False),
        identities(True),
    )


def _check_inventory(inventory: tuple[set[str], set[str], set[str]], expected: str | None) -> None:
    """若默认 Keychain 存在同名但指纹非预期的冲突证书或身份，则立即阻断，绝不自动覆盖或选用。"""
    found = set().union(*inventory)
    if found - ({expected} if expected else set()):
        raise ReleaseError("默认用户钥匙串中存在同名的其他签名证书或身份。请核对并恢复原始材料；不会自动采用、删除或替换它。")


def inspect_signing(
    root: Path,
    directory_name: str = DEFAULT_SIGNING_DIRECTORY,
    *,
    check_keychain: bool = True,
) -> dict:
    """被动、非交互式检查仓库固定指纹记录、私密归档及 Keychain 信任状态。

    绝不导入 `.p12`、绝不修改 Keychain 信任策略、绝不触发系统授权弹窗，也不会枚举无关证书。
    """
    with _lock(root, create=False, directory_name=directory_name):
        material = _load(root, directory_name)
    base = {
        "locked": True,
        "strategy": "persistent-self-signed",
        "bundle_id": DEFAULT_BUNDLE_ID,
        "common_name": COMMON_NAME,
        "fingerprint": "",
        "certificate_sha256": "",
        "keychain_status": "not_checked",
        "can_authorize": False,
        "detail": "",
    }
    if material is None:
        base.update(
            status="uninitialized",
            keychain_status="uninitialized",
            detail="仓库缺少固定签名身份材料，请通过独立命令行流程初始化或从原始备份恢复。",
        )
        return base

    expected = material.public["certificate_sha1"]
    base.update(
        fingerprint=expected,
        certificate_sha256=material.public["certificate_sha256"],
    )

    if not check_keychain or platform.system() != "Darwin":
        base.update(status="ready", keychain_status="not_checked", detail="仓库固定签名材料校验通过。")
        return base

    try:
        security, _openssl = _tools()
        keychain = _keychain(security)
        inventory = _inventory(security, keychain)
    except ReleaseError as error:
        base.update(status="error", keychain_status="error", detail=str(error))
        return base

    certs, all_ids, valid_ids = inventory
    conflicting = (certs | all_ids | valid_ids) - {expected}
    if conflicting:
        base.update(
            status="conflict",
            keychain_status="conflict",
            detail="默认用户钥匙串存在同名但指纹不同的冲突证书，已阻断构建；请手动核对并清理冲突证书。",
        )
        return base

    if expected in valid_ids:
        base.update(
            status="ready",
            keychain_status="trusted",
            can_authorize=False,
            detail="固定自签名证书已在默认钥匙串就绪并受代码签名信任。",
        )
        return base

    if expected in all_ids:
        base.update(
            status="needs_trust",
            keychain_status="imported_untrusted",
            can_authorize=True,
            detail="固定证书已导入钥匙串，但尚未授予代码签名信任（CSSMERR_TP_NOT_TRUSTED）。请点击「授权信任」。",
        )
        return base

    base.update(
        status="needs_import",
        keychain_status="not_imported",
        can_authorize=True,
        detail="仓库固定签名材料已校验通过，尚未导入本机默认钥匙串。请点击「授权信任」完成导入与授权。",
    )
    return base


def resolve_signing(
    root: Path,
    emit: Callable,
    directory_name: str = DEFAULT_SIGNING_DIRECTORY,
) -> SigningIdentity:
    """恢复并复用仓库固定的单一本地签名身份；按需导入 `.p12` 并授予 `codeSign` 信任，绝不轮换或降级身份。"""
    security, openssl = _tools()
    with _lock(root, create=True, directory_name=directory_name):
        material = _load(root, directory_name)
        if material is None:
            raise ReleaseError("仓库缺少固定签名证书和私钥归档；请从原始备份恢复或通过独立命令行初始化，禁止自动生成替代身份。")
        keychain = _keychain(security)
        inventory = _inventory(security, keychain)
        expected = material.public["certificate_sha1"]
        _check_inventory(inventory, expected)
        _validate_archive(root, material, openssl, directory_name)
        if expected not in inventory[1]:
            emit("stage", "将已保存的固定签名身份导入默认用户钥匙串")
            _run(
                [security, "import", str(_paths(root, directory_name)[0] / "identity.p12"), "-k", str(keychain),
                 "-P", material.password, "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"],
                "导入固定签名身份",
            )
            inventory = _inventory(security, keychain)
            _check_inventory(inventory, expected)
        if expected not in inventory[0] or expected not in inventory[1]:
            raise ReleaseError("导入后未找到与公开指纹对应的证书及私钥；签名材料已保留。")
        if expected not in inventory[2]:
            emit("stage", "授权该固定自签证书的代码签名用途，macOS 可能要求钥匙串确认")
            with tempfile.TemporaryDirectory(prefix="back2launch-signing-trust-") as temporary:
                certificate = Path(temporary) / "certificate.der"
                certificate.write_bytes(material.certificate_der)
                _run(
                    [security, "add-trusted-cert", "-r", "trustRoot", "-p", "codeSign",
                     "-k", str(keychain), str(certificate)],
                    "授予固定证书代码签名信任",
                )
            inventory = _inventory(security, keychain)
            _check_inventory(inventory, expected)
        if expected not in inventory[2]:
            raise ReleaseError("固定签名身份仍不可用于 codesign。请解锁默认钥匙串并完成代码签名授权；原始材料已保留。")
        emit("log", f"固定签名身份已就绪：{expected}")
        return SigningIdentity(expected, keychain, material.certificate_der)


def create_signing(root: Path, emit: Callable) -> dict:
    """仅限独立 CLI 显式调用的首次初始化入口；绝不覆盖已存在材料，也不为缺失/损坏材料生成替代身份。"""
    security, openssl = _tools()
    with _lock(root, create=True):
        material = _load(root)
        if material is not None:
            raise ReleaseError("固定签名已存在；请使用现有身份构建。")
        _check_inventory(_inventory(security, _keychain(security)), None)
        (root / DEFAULT_SIGNING_DIRECTORY).parent.mkdir(parents=True, exist_ok=True)
        emit("stage", "创建 Back2Launch 专属固定自签名证书")
        material = _generate(openssl)
        _persist(root, material)
    return inspect_signing(root)
