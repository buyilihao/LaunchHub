# Back2Launch 固定发布签名

本公开仓库**不包含**任何私钥、证书或归档密码。`release_signing/identity/` 目录已在根 `.gitignore` 中忽略，用于在本机保存您自行初始化的固定自签名身份：

- `identity.p12`：本地生成的证书与私钥归档（严禁提交到公开仓库）。
- `identity.json`：归档密码、摘要及证书记录（严禁提交到公开仓库）。
- `signing_identity.json`：公开证书、40 位大写 SHA-1 指纹与创建时间。

证书名称固定为 `Back2Launch Release Signing`，应用 Bundle ID 固定为 `local.back2launch.Back2Launchpad`，Dock 插件标识为 `local.back2launch.Back2Launchpad.DockTile`。

## 首次本地初始化

克隆仓库后，在项目根目录执行一次独立命令行初始化流程生成本机固定签名证书：

```sh
python3 -B scripts/release_builder/builder.py --root "$PWD" --action init-signing
```

- 所有 macOS 打包入口（发布构建后端 CLI 与 `scripts/build.sh`）均共享此固定身份并按 40 位 SHA-1 指纹由内向外签名，**严禁静默降级为 ad-hoc 签名**。
- 可通过 `--action inspect` 只读检查固定签名状态，若证书在钥匙串中处于未信任态（`CSSMERR_TP_NOT_TRUSTED`），执行 `--action ensure-macos-signing` 仅针对该唯一既定证书完成导入与代码签名授权，不枚举或更换本机钥匙串中的其他证书。
- 该签名不是 Apple Developer ID，也不包含 Apple 公证；私钥与密码绝不写入安装包、构建日志、草稿或正式发布历史。
