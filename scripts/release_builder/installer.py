"""常驻后台应用 Back2Launch 的原生 macOS `.pkg` 安装包构建与解包校验。"""
from __future__ import annotations

from pathlib import Path
import plistlib
import shutil
import xml.etree.ElementTree as ET

from config import DEFAULT_BUNDLE_ID, ReleaseError

COMPONENT_NAME = "Back2Launch-component.pkg"
PACKAGE_ID = DEFAULT_BUNDLE_ID + ".installer"


def expand_installer(package: Path, destination: Path, run) -> Path:
    """使用 `pkgutil --expand-full` 完整解包 `.pkg`，并校验载荷内 `Back2Launch.app` 的 Bundle ID。"""
    run(["pkgutil", "--expand-full", package, destination], capture=True)
    app = destination / COMPONENT_NAME / "Payload/Back2Launch.app"
    if not app.is_dir():
        raise ReleaseError("安装包解包后缺少 Back2Launch.app 载荷。")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("安装包中的应用标识不匹配。")
    return app


def create_installer(
    app: Path,
    package: Path,
    work: Path,
    architecture: str,
    run,
    *,
    package_version: str | None = None,
) -> Path:
    """封装原生 macOS 产品级 `.pkg`（组件包 + Distribution.xml），并在打包后解包返回应用路径供终验。

    组件包内置 `preinstall`/`postinstall` 生命周期脚本以自动停止旧进程并启动新实例；
    产品分发清单强制限定 `arm64`、最低系统版本、仅允许本机 `/Applications` 域安装，并声明 `<must-close>`。
    """
    if architecture != "arm64":
        raise ReleaseError(f"安装包仅支持 arm64 架构，不支持：{architecture}")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != DEFAULT_BUNDLE_ID:
        raise ReleaseError("安装包源应用的标识不匹配。")
    version = package_version or info["CFBundleShortVersionString"]

    payload = work / "installer-payload"
    payload.mkdir()
    shutil.copytree(app, payload / app.name, symlinks=True)

    components = work / "installer-components.plist"
    # 强制原地升级 `/Applications/Back2Launch.app`，禁止安装器自动重定位到其他路径。
    components.write_bytes(plistlib.dumps([dict(
        RootRelativeBundlePath=app.name,
        BundleIsRelocatable=False,
        BundleIsVersionChecked=False,
        BundleHasStrictIdentifier=True,
        BundleOverwriteAction="upgrade",
    )]))

    component = work / COMPONENT_NAME
    scripts = work / "installer-scripts"
    shutil.copytree(Path(__file__).parent / "installer_scripts", scripts)
    for script_name in ("preinstall", "postinstall"):
        script_file = scripts / script_name
        if not script_file.is_file():
            raise ReleaseError(f"安装包缺少必要生命周期脚本：{script_name}")
        script_file.chmod(0o755)

    run([
        "pkgbuild",
        "--root", payload,
        "--component-plist", components,
        "--identifier", PACKAGE_ID,
        "--version", version,
        "--install-location", "/Applications",
        "--scripts", scripts,
        component,
    ], capture=True)

    requirements = work / "installer-requirements.plist"
    requirements.write_bytes(plistlib.dumps(dict(
        os=[info["LSMinimumSystemVersion"]],
        arch=["arm64"],
    )))

    distribution = work / "Distribution.xml"
    run([
        "productbuild", "--synthesize",
        "--product", requirements,
        "--package", component,
        distribution,
    ], capture=True)

    tree = ET.parse(distribution)
    root = tree.getroot()
    ET.SubElement(root, "title").text = "Back2Launch"
    domains = root.find("domains")
    if domains is None:
        domains = ET.SubElement(root, "domains")
    domains.attrib.update(
        enable_anywhere="false",
        enable_currentUserHome="false",
        enable_localSystem="true",
    )
    # 提示 macOS 安装器界面在执行 preinstall 前先优雅关闭正在运行的旧实例。
    reference = ET.SubElement(root, "pkg-ref", id=PACKAGE_ID)
    ET.SubElement(ET.SubElement(reference, "must-close"), "app", id=DEFAULT_BUNDLE_ID)
    tree.write(distribution, encoding="utf-8", xml_declaration=True)

    run([
        "productbuild",
        "--distribution", distribution,
        "--package-path", work,
        package,
    ], capture=True)

    return expand_installer(package, work / "installer-expanded", run)
