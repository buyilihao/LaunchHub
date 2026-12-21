"""仓库固定签名材料的存储、完整性校验、并发锁与 OpenSSL 证书/PKCS#12 生成。

私钥与密码绝不会进入事件、日志、诊断信息、草稿或发布历史。
"""
from __future__ import annotations

import base64
import binascii
from contextlib import contextmanager
from dataclasses import dataclass, field
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import stat
import subprocess
import tempfile
from typing import Iterator

from config import DEFAULT_BUNDLE_ID, DEFAULT_SIGNING_DIRECTORY, ReleaseError, signing_directory_name
from process_utils import stop_process_group, sync_directory


COMMON_NAME = "Back2Launch Release Signing"
PRIVATE_DIRECTORY = Path(DEFAULT_SIGNING_DIRECTORY)
PUBLIC_PIN_PATH = PRIVATE_DIRECTORY / "signing_identity.json"
LOCK_PATH = Path(".local/release_builder/signing.lock")
VALIDITY_DAYS = 7300
PASSWORD_ENV = "BACK2LAUNCH_SIGNING_P12_PASSWORD"
_PUBLIC_FIELDS = frozenset({
    "schema_version", "bundle_id", "common_name", "certificate_sha1",
    "certificate_sha256", "certificate_der_base64", "created_at",
})
_PRIVATE_FIELDS = _PUBLIC_FIELDS | {"pkcs12_file", "pkcs12_sha256", "pkcs12_password"}


@dataclass(frozen=True)
class SigningIdentity:
    """已在默认 Keychain 就绪的固定本地签名身份及其公开回执信息。"""
    fingerprint: str
    keychain: Path
    certificate_der: bytes
    bundle_id: str = DEFAULT_BUNDLE_ID

    @property
    def requirement(self) -> str:
        return f'=anchor H"{self.fingerprint}" and identifier "{self.bundle_id}"'

    @property
    def public_receipt(self) -> dict:
        return {
            "kind": "persistent-self-signed",
            "fingerprint": self.fingerprint,
            "bundle_id": self.bundle_id,
            "common_name": COMMON_NAME,
            "certificate_sha256": hashlib.sha256(self.certificate_der).hexdigest(),
        }


@dataclass(frozen=True)
class SigningMaterial:
    """从仓库加载或新生成的签名材料；`archive` 与 `password` 禁用 repr 以防泄漏到日志或堆栈。"""
    public: dict
    certificate_der: bytes
    archive: bytes = field(repr=False)
    password: str = field(repr=False)


def signing_paths(root: Path, directory_name: str = DEFAULT_SIGNING_DIRECTORY) -> tuple[Path, Path, Path]:
    """解析固定签名目录、公开指纹文件及并发锁路径，并逐级拒绝任何符号链接分量。"""
    root = Path(root)
    if not root.is_absolute() or not root.is_dir():
        raise ReleaseError("签名身份的项目目录必须是存在的绝对路径。")
    directory = Path(signing_directory_name(directory_name))
    for relative in (directory, LOCK_PATH.parent):
        current = root
        for part in relative.parts:
            current = current / part
            if current.is_symlink() or (current.exists() and not current.is_dir()):
                raise ReleaseError(f"签名材料目录必须是普通目录，不能使用符号链接：{current}")
    return root / directory, root / directory / "signing_identity.json", root / LOCK_PATH


def ensure_regular_file(path: Path, *, private: bool = False) -> None:
    """校验目标为无硬链接的独立普通文件；私密材料额外校验属主及组/其他用户不可写。"""
    try:
        metadata = path.lstat()
    except OSError:
        raise ReleaseError(f"签名身份材料缺失或无法读取：{path}") from None
    if not stat.S_ISREG(metadata.st_mode) or metadata.st_nlink != 1:
        raise ReleaseError(f"签名身份材料必须是独立普通文件：{path}")
    # Git 仅保留可执行位而不保留 600 权限，全新检出通常为 644；因此拒绝硬链接及组/其他用户可写权限。
    if private and (stat.S_IMODE(metadata.st_mode) & 0o022 or metadata.st_uid != os.getuid()):
        raise ReleaseError(f"签名材料必须属于当前用户，且不得允许其他用户写入：{path}")


@contextmanager
def signing_lock(root: Path, *, create: bool, directory_name: str = DEFAULT_SIGNING_DIRECTORY) -> Iterator[None]:
    """获取签名材料并发锁：只读检查使用共享锁（`LOCK_SH` 且不创建文件），写/授权操作使用排他锁（`LOCK_EX`）。"""
    _private, _public, path = signing_paths(root, directory_name)
    if not create and not path.exists() and not path.is_symlink():
        yield
        return
    if create:
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if path.exists() or path.is_symlink():
        ensure_regular_file(path, private=True)
    flags = (os.O_RDWR | os.O_CREAT if create else os.O_RDONLY) | os.O_NOFOLLOW
    try:
        descriptor = os.open(path, flags, 0o600)
    except OSError:
        raise ReleaseError("无法打开签名身份并发锁。请检查私密材料目录的权限。") from None
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX if create else fcntl.LOCK_SH)
        yield
    finally:
        os.close(descriptor)


def read_signing_json(path: Path, *, private: bool = False) -> dict:
    """校验文件类型/权限后读取签名 JSON 对象。"""
    ensure_regular_file(path, private=private)
    try:
        result = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, UnicodeError):
        raise ReleaseError(f"签名身份记录不是有效的 UTF-8 JSON：{path}") from None
    if not isinstance(result, dict):
        raise ReleaseError(f"签名身份记录必须是 JSON 对象：{path}")
    return result


def validate_public_record(value: dict) -> bytes:
    """强校验 `signing_identity.json` 公开记录的字段集合、Bundle ID、证书 DER Base64 及 SHA-1/SHA-256 一致性。"""
    try:
        if (set(value) != _PUBLIC_FIELDS or type(value["schema_version"]) is not int
                or value["schema_version"] != 1 or value["bundle_id"] != DEFAULT_BUNDLE_ID
                or value["common_name"] != COMMON_NAME):
            raise ValueError
        if not all(isinstance(value[key], str) for key in _PUBLIC_FIELDS - {"schema_version"}):
            raise ValueError
        certificate = base64.b64decode(value["certificate_der_base64"], validate=True)
        if (not certificate or hashlib.sha1(certificate).hexdigest().upper() != value["certificate_sha1"]
                or hashlib.sha256(certificate).hexdigest() != value["certificate_sha256"]):
            raise ValueError
        if not re.fullmatch(r"[0-9A-F]{40}", value["certificate_sha1"]):
            raise ValueError
        if datetime.fromisoformat(value["created_at"]).tzinfo is None:
            raise ValueError
    except (ValueError, TypeError, KeyError, binascii.Error):
        raise ReleaseError("签名身份公开记录损坏，或与固定 Bundle ID / 证书指纹不一致；禁止自动更换身份。") from None
    return certificate


def load_signing_material(root: Path, directory_name: str = DEFAULT_SIGNING_DIRECTORY) -> SigningMaterial | None:
    """加载并交叉校验仓库中的公开指纹记录、`identity.json` 与 `identity.p12`（均缺失时返回 None，半缺失立即报错）。"""
    directory, pin, _lock_path = signing_paths(root, directory_name)
    private_exists = directory.exists()
    public_exists = pin.exists() or pin.is_symlink()
    if not private_exists and not public_exists:
        return None
    if not private_exists or not public_exists:
        raise ReleaseError("签名身份材料不完整：必须同时保留公开指纹记录和原始私密签名目录。请恢复备份，禁止自动生成替代身份。")
    if stat.S_IMODE(directory.stat().st_mode) & 0o022 or directory.stat().st_uid != os.getuid():
        raise ReleaseError("签名材料目录必须属于当前用户，且不得允许其他用户写入。")
    public = read_signing_json(pin)
    certificate = validate_public_record(public)
    private = read_signing_json(directory / "identity.json", private=True)
    if set(private) != _PRIVATE_FIELDS or any(private[key] != public[key] for key in _PUBLIC_FIELDS):
        raise ReleaseError("私密签名身份与项目公开指纹记录不匹配；禁止导入或更换身份。")
    password = private["pkcs12_password"]
    if (private["pkcs12_file"] != "identity.p12" or not isinstance(password, str) or not password
            or any(ord(character) < 32 or ord(character) > 126 for character in password)
            or not isinstance(private["pkcs12_sha256"], str)
            or not re.fullmatch(r"[0-9a-f]{64}", private["pkcs12_sha256"])):
        raise ReleaseError("私密签名身份记录损坏；请恢复原始材料，禁止自动重新生成。")
    archive_path = directory / "identity.p12"
    ensure_regular_file(archive_path, private=True)
    try:
        archive = archive_path.read_bytes()
    except OSError:
        raise ReleaseError("无法读取私密签名归档。") from None
    if not archive or hashlib.sha256(archive).hexdigest() != private["pkcs12_sha256"]:
        raise ReleaseError("私密签名归档的 SHA-256 校验失败；禁止导入或更换身份。")
    return SigningMaterial(public, certificate, archive, password)


def run_security_command(
    command: list[str],
    operation: str,
    *,
    env: dict | None = None,
    accepted: tuple[int, ...] = (0,),
) -> subprocess.CompletedProcess:
    """执行 `security`/`openssl` 子进程；仅允许非涉密 `security` 子命令透出脱敏后的 stderr 诊断信息。"""
    environment = dict(os.environ)
    if env:
        environment.update(env)
    process = None
    try:
        process = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=environment,
            start_new_session=True,
        )
        output, error = process.communicate()
    except OSError:
        if process is not None:
            stop_process_group(process)
        raise ReleaseError(f"{operation}无法执行，请检查签名工具和文件权限。") from None
    except BaseException:
        if process is not None:
            stop_process_group(process)
        raise
    finally:
        if process is not None:
            if process.stdout is not None:
                process.stdout.close()
            if process.stderr is not None:
                process.stderr.close()
    if process.returncode not in accepted:
        diagnostic = ""
        safe_security_operations = {"default-keychain", "find-identity", "find-certificate", "add-trusted-cert"}
        if (len(command) > 1 and Path(command[0]).name == "security"
                and command[1] in safe_security_operations and "-P" not in command
                and not (env and PASSWORD_ENV in env)):
            detail = error.decode("utf-8", errors="replace").strip()
            if not re.search(r"PRIVATE KEY|pkcs12_password|identity\.(?:p12|json)", detail, re.IGNORECASE):
                detail = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", detail)
                diagnostic = f" 系统信息：{detail[:2000]}" if detail else ""
        raise ReleaseError(f"{operation}失败（退出码 {process.returncode}）。请检查钥匙串授权或原始材料后重试。{diagnostic}")
    # 返回对象故意清空 args，避免含密码参数的命令行残留在内存或异常上下文中。
    return subprocess.CompletedProcess([], process.returncode, output, error)


def parse_pem_certificates(output: bytes) -> list[bytes]:
    """从 PEM 文本输出中提取并解码所有 X.509 证书的 DER 字节串。"""
    blocks = re.findall(rb"-----BEGIN CERTIFICATE-----\s*([A-Za-z0-9+/=\r\n]+)\s*-----END CERTIFICATE-----", output)
    try:
        return [base64.b64decode(re.sub(rb"\s", b"", block), validate=True) for block in blocks]
    except (ValueError, binascii.Error):
        raise ReleaseError("无法解析签名工具返回的公开证书。") from None


def _openssl_legacy_flags(openssl: str) -> list[str]:
    """OpenSSL 3+ 需附加 `-legacy` 导出/解析 PKCS#12，以兼容 macOS `security import` 算法支持。"""
    version = run_security_command([openssl, "version"], "读取 OpenSSL 版本").stdout
    return ["-legacy"] if re.match(rb"OpenSSL [3-9](?:\.|\s)", version) else []


def generate_signing_material(openssl: str) -> SigningMaterial:
    """在临时目录内用 OpenSSL 生成 3072 位 RSA 自签代码签名证书与密码保护的 `identity.p12` 归档。"""
    with tempfile.TemporaryDirectory(prefix="back2launch-signing-create-") as temporary:
        directory = Path(temporary)
        config, key, pem, der, archive = (
            directory / name
            for name in ("certificate.conf", "private.key", "certificate.pem", "certificate.der", "identity.p12")
        )
        config.write_text("\n".join([
            "[req]", "prompt = no", "distinguished_name = subject", "x509_extensions = extensions",
            "[subject]", f"CN = {COMMON_NAME}", "O = Back2Launch Local Build", "[extensions]",
            "basicConstraints = critical,CA:TRUE", "keyUsage = critical,digitalSignature,keyCertSign",
            "extendedKeyUsage = codeSigning", "subjectKeyIdentifier = hash", "authorityKeyIdentifier = keyid:always", "",
        ]), encoding="utf-8")
        for private in (key, archive):
            private.touch(mode=0o600)
        run_security_command(
            [openssl, "req", "-new", "-x509", "-newkey", "rsa:3072", "-nodes", "-sha256",
             "-days", str(VALIDITY_DAYS), "-set_serial", "0x" + secrets.token_hex(16),
             "-keyout", str(key), "-out", str(pem), "-config", str(config)],
            "生成固定本地签名证书",
        )
        run_security_command([openssl, "x509", "-in", str(pem), "-outform", "DER", "-out", str(der)], "转换公开签名证书")
        password = secrets.token_urlsafe(32)
        run_security_command(
            [openssl, "pkcs12", "-export", *_openssl_legacy_flags(openssl), "-out", str(archive),
             "-inkey", str(key), "-in", str(pem), "-name", COMMON_NAME, "-passout", "env:" + PASSWORD_ENV],
            "保存私密签名归档",
            env={PASSWORD_ENV: password},
        )
        certificate = der.read_bytes()
        public = {
            "schema_version": 1,
            "bundle_id": DEFAULT_BUNDLE_ID,
            "common_name": COMMON_NAME,
            "certificate_sha1": hashlib.sha1(certificate).hexdigest().upper(),
            "certificate_sha256": hashlib.sha256(certificate).hexdigest(),
            "certificate_der_base64": base64.b64encode(certificate).decode("ascii"),
            "created_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        }
        return SigningMaterial(public, certificate, archive.read_bytes(), password)


def _exclusive_write(path: Path, data: bytes, mode: int) -> None:
    """以 `O_EXCL | O_NOFOLLOW` 排他创建文件并 `fsync` 落盘，防止覆盖或符号链接劫持。"""
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def persist_signing_material(root: Path, material: SigningMaterial, directory_name: str = DEFAULT_SIGNING_DIRECTORY) -> None:
    """屏蔽中断信号并在同级暂存目录写齐公私签名文件后原子重命名落盘，绝不覆盖已有身份。"""
    directory, pin, _lock_path = signing_paths(root, directory_name)
    if directory.exists() or pin.exists() or pin.is_symlink():
        raise ReleaseError("签名身份已存在，拒绝覆盖。")
    private = {
        **material.public,
        "pkcs12_file": "identity.p12",
        "pkcs12_sha256": hashlib.sha256(material.archive).hexdigest(),
        "pkcs12_password": material.password,
    }

    def encode(value: dict) -> bytes:
        return (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8")

    blocked = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM})
    staged = None
    try:
        staged = Path(tempfile.mkdtemp(prefix=".signing-new-", dir=directory.parent))
        _exclusive_write(staged / "identity.json", encode(private), 0o600)
        _exclusive_write(staged / "identity.p12", material.archive, 0o600)
        _exclusive_write(staged / pin.name, encode(material.public), 0o644)
        sync_directory(staged)
        os.rename(staged, directory)
        sync_directory(directory.parent)
    except OSError:
        raise ReleaseError("保存固定签名身份失败。请恢复完整的公开记录及私密材料后重试，禁止重新生成替代身份。") from None
    finally:
        try:
            if staged is not None and staged.exists():
                shutil.rmtree(staged)
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, blocked)


def validate_signing_archive(
    root: Path,
    material: SigningMaterial,
    openssl: str,
    directory_name: str = DEFAULT_SIGNING_DIRECTORY,
) -> None:
    """在导入 Keychain 前验证 `identity.p12` 可解密、内含证书与公开指纹一致且包含可恢复私钥 keybag。"""
    path = signing_paths(root, directory_name)[0] / "identity.p12"
    common = [openssl, "pkcs12", *_openssl_legacy_flags(openssl), "-in", str(path), "-passin", "env:" + PASSWORD_ENV]
    result = run_security_command(common + ["-nokeys"], "验证私密归档中的公开证书", env={PASSWORD_ENV: material.password})
    if parse_pem_certificates(result.stdout) != [material.certificate_der]:
        raise ReleaseError("私密归档中的证书与公开指纹不一致；禁止导入钥匙串。")
    result = run_security_command(common + ["-info", "-noout"], "验证私密签名归档", env={PASSWORD_ENV: material.password})
    if not re.search(rb"(?:shrouded\s+keybag|key\s*bag)", result.stderr, re.IGNORECASE):
        raise ReleaseError("签名归档未包含可恢复的私钥；禁止导入或更换身份。")
