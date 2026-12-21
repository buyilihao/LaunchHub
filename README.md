# Back2Launch

Back2Launch 是使用 SwiftUI + AppKit 开发的原生 macOS 启动台，提供应用搜索、网格浏览、文件夹整理、快捷键唤起和关联文件卸载。无 Flutter 或第三方运行时依赖。

项目目前可用于本机日常使用，主要交互已实现，并持续进行性能优化和系统集成验证。当前发布采用本地固定自签名，尚未完成 Apple Developer ID 公证；部分硬件交互和安装升级流程仍待实机验收。

## 功能概览

| 分类 | 当前能力 |
| --- | --- |
| 应用浏览 | 全屏或窗口、分页或滚动；自定义网格行列、图标大小和名称显示；毛玻璃或模糊壁纸背景 |
| 应用发现 | 扫描 `/Applications`、`/System/Applications`、`~/Applications`；添加和启停自定义来源；监听来源变化并增量更新；保留离线应用的布局位置 |
| 搜索与启动 | 中文、拼音和首字母搜索；显示别名参与搜索；键盘导航、回车启动；切换到其他应用时收起启动台 |
| 布局整理 | 拖拽排序、跨页移动、归组与解散、Command 多选、隐藏与恢复；文件夹独立分页和就地重命名 |
| 高级整理 | 按名称、添加日期、最近启动或图标颜色排序；调整 Apple 应用及文件夹的位置；选择整理页面、是否跨页及是否整理文件夹内部；整理前备份和撤销 |
| 应用管理 | Finder 定位与原生简介、退出或强制退出、添加到 Dock；按类别查看关联文件，选择后移到废纸篓；卸载成功后清理对应 Dock 项 |
| 显示与唤起 | 预设及自定义全局快捷键、触发角、开机自启动；菜单栏和 Dock 图标开关；主屏幕、当前激活屏幕、鼠标或 Dock 所在屏幕；返回首页策略 |
| 个性化与备份 | 四款应用图标及 Dock 图标插件；本应用 JSON 布局导入、导出，保存排序、文件夹、别名和设置 |
| 发布构建 | 命令行发布构建；版本历史、固定签名与校验；输出含自动启停的 `.pkg` 安装包 |

## 安装与使用

### 环境要求

- **运行：** macOS 14 或更新版本。
- **从源码构建：** 包含 Swift 6.2 或更新工具链的 Xcode，以及可用的命令行工具；发布构建还使用系统 Python 3、OpenSSL 和 macOS 打包工具。
- **架构：** 按构建机器生成 `arm64` 或 `x86_64` 产物，目前没有跨架构或 Universal 构建选项。

### 安装发布包

1. 打开对应架构的 DMG。
2. 双击其中的 `Back2Launch.pkg`，按 macOS 安装器提示安装到 `/Applications/Back2Launch.app`。
3. 升级时若旧版正在运行，选择“关闭应用并安装”。安装流程会退出旧版、替换应用，并以当前桌面用户身份启动新版。

升级保留已有布局、设置和登录项选择。安装需要已登录的桌面用户；当前 PKG 不单独签名，应用、Dock 插件和外层 DMG 使用项目的固定自签名。系统安装器完整交互升级流程的验收状态见下方“当前边界”。

### 首次启动

全新安装首次启动时默认注册开机自启动；若系统要求批准，按提示在“系统设置 → 通用 → 登录项”中允许。其他主要默认设置如下，已有用户配置不会被这些默认值覆盖。

| 设置 | 默认值 |
| --- | --- |
| 唤起方式 | `F4`、左下角触发角、菜单栏图标 |
| 浏览方式 | 全屏分页，每页 7 列 × 5 行 |
| 外观 | 图标大小 116、显示应用名称、模糊壁纸、背景深度 0.70、经典应用图标 |
| 显示位置 | 鼠标所在屏幕；每次打开返回首页 |
| Dock 图标 | 隐藏 |
| 搜索隐藏应用 | 关闭 |
| Option 卸载模式 | 开启 |
| 系统 F4 键接管 | 关闭，与普通 F4 快捷键独立配置 |

通过搜索栏右侧主菜单进入设置，也可右键菜单栏图标打开设置。设置包括“外观”“行为”“应用”“备份”和“关于”。

### 常用操作

| 操作 | 用法 |
| --- | --- |
| 搜索 | 直接输入应用名称、拼音或首字母 |
| 键盘选择 | 方向键选择应用，`Return` 打开；搜索时上下键选择结果，左右键保留文字光标操作 |
| 返回 | `Esc` 按当前状态取消操作、清空搜索、返回上级或收起启动台 |
| 翻页 | 点击页码圆点或滚轮翻页 |
| 多选与整理 | `Command` 单击多选；拖拽调整位置或归组；主菜单打开高级整理 |
| 修改名称 | 编辑图标下的显示名称或文件夹标题；应用改名只保存显示别名，不重命名磁盘上的应用 |
| 卸载 | 长按图标进入持续卸载模式，或按住 `Option` 临时显示卸载角标；右键菜单也可打开卸载清单 |

普通 F4 快捷键若被系统或其他程序占用，会明确报告注册失败。设置中的“系统 F4 键”用于接管键盘启动台键，需要辅助功能权限；Finder 原生简介可能需要自动化授权。

## 构建与发布

### 初始化本地签名（首次构建必做）

为避免私钥泄漏，本公开仓库不包含签名证书或私钥文件（`release_signing/identity/` 已被 `.gitignore` 忽略）。克隆仓库后请先执行一次初始化命令，生成您本机专属的固定自签名身份：

```sh
python3 -B scripts/release_builder/builder.py --root "$PWD" --action init-signing
```

### 开发构建

在项目根目录执行：

```sh
bash scripts/build.sh
open dist/Back2Launch.app
```

脚本仅支持 Apple Silicon Mac（`macos / arm64`），从 `config/release/version.json` 读取版本号，编译应用及 Dock 插件、生成图标资源并使用本机固定自签名证书由内向外签名，输出 `dist/Back2Launch.app`。需要完整 `.pkg` 安装包与正式发布历史提交时，请使用下方命令行发布构建。

### 命令行发布构建

发布构建后端位于 `scripts/release_builder/`，支持查看状态、授权固定签名信任、预检、构建 `.pkg` 安装包以及崩溃恢复登记：

```sh
# 只读查看项目状态、签名状态与历史摘要
python3 -B scripts/release_builder/builder.py --root "$PWD" --action status

# 仅针对仓库唯一固定证书导入并授权信任
python3 -B scripts/release_builder/builder.py --root "$PWD" --action ensure-macos-signing

# 预检与构建（run_config.json 包含 version、output_directory、release_notes）
python3 -B scripts/release_builder/builder.py --root "$PWD" --action check --config /absolute/path/run_config.json
python3 -B scripts/release_builder/builder.py --root "$PWD" --action build --config /absolute/path/run_config.json

# 若产物已发布但写历史失败，核对校验后恢复登记
python3 -B scripts/release_builder/builder.py --root "$PWD" --action recover
```

默认产物示例（直接落在项目根 `dist/`，不建版本子目录）：

```text
dist/
└── Back2Launch-1.0.8-arm64-a1b2c3d4.pkg
```

默认输出目录只保留最终 `.pkg` 安装包，同版本重复构建会分配独立 `release_id` 与递增构建号并排他写入，不覆盖旧包。内部归档（`manifest.json` 与源码快照）独立保存在 `.local/release_builder/archives/<release_id>/`。

固定签名说明见 [固定发布签名](release_signing/README.md)。

## 数据与备份

应用名称为 **Back2Launch**。Bundle ID 为 `local.back2launch.Back2Launchpad`，数据目录为：

```text
~/Library/Application Support/Back2Launchpad/
```

| 文件 | 用途 |
| --- | --- |
| `layout.json` | 应用排序、文件夹、别名及设置 |
| `layout.before-import.json` | 导入备份前的原布局 |
| `layout.before-reorganize.json` | 高级整理前的布局 |
| `dock.before-add.plist` | 添加 Dock 项前的配置备份 |
| `dock.before-uninstall.plist` | 卸载清理 Dock 项前的配置备份 |

在“设置 → 备份”导出或导入本应用 JSON 备份。当前格式为 v2，兼容本应用 v1；**不支持导入系统 Launchpad 或其他第三方启动台的数据库与备份格式**。

导入按应用路径匹配本机安装，移除确实缺失的入口和空文件夹，保留其余顺序与分页；普通扫描则保留暂时离线应用的位置，待来源恢复后重新显示。损坏或不合法的备份会明确报错。原布局读取失败时禁止自动覆盖，可修复文件或导入有效备份恢复。

正式发布历史、项目发布适配配置与同步版本信息纳入 Git，保存在 `config/release/`；内部归档、本机产物映射与互斥锁保存在 `.local/release_builder/`（不纳入 Git）。删除本机安装包后正式历史仍完整保留。

## 开发与验证

### 目录结构

```text
Sources/                  主应用：界面、布局、应用扫描、交互和系统集成
DockPlugin/               Dock 图标插件
Resources/                主应用图标母版
Tools/                    主应用构建期资源生成工具
scripts/                  开发构建与各模块定向检查
scripts/release_builder/  发布、安装包、签名及版本历史后端
Tests/                    Swift 定向检查
release_signing/          固定发布签名说明（私钥目录已被忽略，需本地初始化）
dist/                     开发应用及发布产物
```

来源监听与增量扫描、搜索排序缓存、按需挂载分页、独立拖动状态及隐藏窗口更新合并等优化已进入源码。

### 定向检查

按改动范围选择检查，下面是常用入口，并非要求每次执行全部命令：

```sh
# 布局、备份与首次启动
bash scripts/test-layout.sh
bash scripts/test-backup.sh
bash scripts/test-first-launch.sh

# 应用来源、导航与交互
bash scripts/test-application-sources.sh
bash scripts/test-navigation.sh
bash scripts/test-grid-interaction.sh

# 发布与签名后端
python3 -B -m unittest discover -s scripts/release_builder -p test_builder.py -v
python3 -B -m unittest discover -s scripts/release_builder -p test_installer.py -v
python3 -B -m unittest discover -s scripts/release_builder -p test_history.py -v
```

其他 `scripts/test-*.sh` 覆盖快捷键、卸载、Dock、窗口焦点、外观及性能等模块。

### 当前边界

- **发布与安装：** 尚无 Developer ID 签名或 Apple 公证。PKG/DMG 构建、解包和安装后脚本已有定向验证，系统安装器覆盖真实旧版的完整交互升级流程仍待验收。
- **硬件与系统集成：** 系统 F4 的真实硬件触发、多显示器切换、部分 Dock 视觉效果，以及 Command 框选和持续悬停切页仍需对应实机环境验证。
- **触控板捏合：** 已有识别和事件源代码，尚未接入应用运行入口或设置，不属于当前可用功能。
- **卸载权限：** 尚无管理员提权流程。关联文件按清单选择后移到废纸篓，共享或仅按名称匹配的项目默认不选；权限不足及部分失败会明确报告。没有通过删除用户应用完成端到端验证。
- **系统兼容性：** 全屏菜单栏控制使用 SkyLight 非公开接口，后续 macOS 版本需要继续验证。
- **未实现：** 自动更新、会员及设备管理。
