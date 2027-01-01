<p align="center">
  <img src="assets/banner.png" alt="LaunchHub — 找回 Mac 上的 Launchpad" width="100%" />
</p>

<h1 align="center">LaunchHub</h1>

<p align="center">
  <strong>把怀念的 Launchpad 带回 macOS 26+ · 原生 · 轻巧 · 免费</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-107EC3?style=flat-square" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_AppKit-Native-DF486A?style=flat-square" alt="SwiftUI + AppKit" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-F08837?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Version-0.1.0-4B9BFF?style=flat-square" alt="Version 0.1.0" />
  <img src="https://img.shields.io/badge/License-GPL--3.0-3DA639?style=flat-square" alt="GPL-3.0" />
</p>

<p align="center">
  <a href="README_EN.md">English</a>
</p>

---

## 简介

**LaunchHub** 是一款专为 macOS 26 及以上系统打造的原生启动台：基于 SwiftUI + AppKit 构建，零第三方运行时依赖，用熟悉的图标网格、文件夹、搜索与键盘操作，把流畅顺手的 Launchpad 体验带回你的 Mac。

> 本项目基于 GitHub 上的开源项目 **Back2Launch** 二次开发，衷心感谢原作者（Spencer wong）的开源与分享。
> 原项目地址：https://github.com/digitalClone/back2launch

## 核心特性

<table>
  <tr>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-search.png" width="72" alt="随手唤起与搜索" /><br />
      <strong>随手唤起与搜索</strong><br />
      <sub>触控板捏合手势、<code>F4</code>、自定义全局快捷键、触发角与菜单栏一键呼出；支持中文、拼音、首字母与自定义别名搜索，回车直达。</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-folder.png" width="72" alt="网格与文件夹" /><br />
      <strong>网格与文件夹</strong><br />
      <sub>全屏启动台，分页或滚动自由切换；拖拽排序、跨页移动、文件夹独立分页、<code>⌘</code> 多选与就地改名。</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-sort.png" width="72" alt="一键整理" /><br />
      <strong>一键整理</strong><br />
      <sub>默认按名称排序、系统应用优先，可调整系统应用与文件夹位置；整理前自动备份，随时撤销。</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-uninstall.png" width="72" alt="干净卸载" /><br />
      <strong>干净卸载</strong><br />
      <sub>长按图标或按住 <code>Option</code> 进入卸载模式，按类别勾选关联文件移入废纸篓，并自动清理 Dock 残留。</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-customize.png" width="72" alt="外观与多屏" /><br />
      <strong>外观与多屏</strong><br />
      <sub>自定义行列数、图标大小与背景深度（直接驱动壁纸模糊）；液态玻璃文件夹与搜索框；可隐藏程序坞，支持多显示器唤起位置。</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="assets/icons/feature-backup.png" width="72" alt="备份与迁移" /><br />
      <strong>备份与迁移</strong><br />
      <sub>JSON 布局备份导入导出；支持导入旧版启动台布局，自动读取系统残留数据库（或手动选择），还原应用、文件夹与分页。</sub>
    </td>
  </tr>
</table>

## 本版更新亮点

- **旧版启动台布局一键导入**：优先读取系统残留数据库 `com.apple.dock.launchpad/db/db`，还原应用、文件夹与分页，导入前自动备份当前布局。
- **液态玻璃与隐藏程序坞**：文件夹和搜索框采用 Liquid Glass 效果；启动台展示期间可隐藏系统 Dock。
- **全屏专注，精简设置**：只保留全屏显示与系统壁纸（背景深度驱动模糊），移除窗口模式、毛玻璃选项与多余的排序/菜单项。
- **更稳的交互**：修复重命名失焦、Dock 图标二次点击切换；拖拽时自动固化当前排序，整理不再打乱手动位置。
- **图标焕新**：三款内置图标（经典 / 应用 / 火箭）适配 macOS 27 风格，经典与应用自动适配浅色/深色模式。

## 安装与运行

### 环境要求

- **系统**：macOS 26 或更新版本
- **芯片**：Apple Silicon（`arm64`）
- **源码构建**：Xcode（Swift 6.2 或更新工具链）；发布打包另需系统 Python 3、OpenSSL 与 macOS 打包工具

### 从源码构建

```sh
# 首次构建前初始化本机专属的固定自签名身份（只需执行一次）
python3 -B scripts/release_builder/builder.py --root "$PWD" --action init-signing

# 编译、生成图标资源并签名，输出 dist/LaunchHub.app
bash scripts/build.sh
open dist/LaunchHub.app
```

版本号读取自 `config/release/version.json`（当前 `0.1.0`）。

### 安全提示与首次启动

本项目使用**本地固定自签名**，未使用 Apple Developer ID 签名，也未经过 Apple 公证。若 macOS 提示应用“已损坏”或无法打开，请确认来源可信后，在「系统设置 → 隐私与安全性」中点击「仍要打开」，或在终端移除隔离属性：

```sh
sudo xattr -rd com.apple.quarantine /Applications/LaunchHub.app
```

- 全新安装首次启动会默认注册开机自启动；如系统要求批准，请在「系统设置 → 通用 → 登录项」中允许。
- 接管系统 `F4` 键需要辅助功能权限；使用 Finder「显示简介」需要自动化权限。
- 触控板捏合手势需在「设置 → 行为」中开启，并授予「辅助功能」或「输入监控」权限。

### 常用操作

| 操作 | 用法 |
| --- | --- |
| 搜索 | 直接输入应用名称、拼音、首字母或别名 |
| 键盘导航 | 方向键选择，`Return` 打开；`Esc` 逐级取消、清空搜索或收起启动台 |
| 翻页 | 点击页码圆点或使用滚轮 |
| 触控板捏合 | 在「设置 → 行为」开启四指捏合后，拇指与三指内捏打开启动台，外张收起启动台 |
| 多选与整理 | `⌘` 单击多选；拖拽调整位置或归入文件夹；主菜单打开「整理布局…」 |
| 修改名称 | 直接编辑图标名称或文件夹标题（仅保存显示别名，不重命名磁盘文件） |
| 卸载 | 长按图标进入持续卸载模式，或按住 `Option` 临时显示卸载角标；右键菜单也可进入 |
| 导入旧布局 | 「设置 → 备份 → 导入旧版启动台布局…」 |

## 数据与备份

应用数据目录为 `~/Library/Application Support/LaunchHub/`：

| 文件 | 用途 |
| --- | --- |
| `layout.json` | 应用排序、文件夹、别名及全部设置（当前布局格式 v3） |
| `layout.before-import.json` | 导入布局前的自动快照 |
| `layout.before-reorganize.json` | 一键整理前的自动快照 |

JSON 备份格式与旧版 v1/v2 配置自动兼容并迁移；兼容旧布局的排序与背景设置会收敛到新的默认值。

## 已知边界

- 仅支持 **macOS 26 及以上**；显示模式仅提供全屏。
- 发布包为本地自签名，无 Developer ID 公证；首次打开可能被 Gatekeeper 拦截（见上方安全提示）。
- 卸载不做管理员提权，共享或仅按名称匹配的关联文件默认不勾选。
- 暂不支持自动更新、会员或设备管理功能。

## 致谢与许可

- 感谢开源项目 **Back2Launch** 原作者（Spencer wong）的开源分享。本项目在其基础上二次开发，原项目地址：https://github.com/digitalClone/back2launch。
- 本项目以 [GPL-3.0](LICENSE) 协议开源，欢迎交流与反馈。
