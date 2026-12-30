<p align="center">
  <img src="assets/cover.jpg" alt="Back2Launch — 找回 Mac 上的 Launchpad" width="100%" />
</p>

<h1 align="center">Back2Launch</h1>

<p align="center">
  <strong>专为 macOS 打造的原生启动台</strong><br />
  用熟悉的网格、文件夹与流畅交互，把顺手的 Launchpad 带回你的 Mac。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-107EC3?style=flat-square" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_AppKit-Native-DF486A?style=flat-square" alt="SwiftUI + AppKit" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-F08837?style=flat-square" alt="Zero Dependencies" />
</p>

---

## 核心功能

<table>
  <tr>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-search.png" width="76" alt="随手唤起与极速搜索" />
      <br /><br />
      <strong>随手唤起 · 极速直达</strong>
      <br /><br />
      支持 <code>F4</code>、自定义全局快捷键、触发角与菜单栏一键呼出；内置中文、拼音、首字母与自定义别名搜索，回车直达应用。
      <br /><br />
    </td>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-folder.png" width="76" alt="自由网格与文件夹归组" />
      <br /><br />
      <strong>自由网格 · 文件夹归组</strong>
      <br /><br />
      全屏或窗口、分页或滚动自由切换；支持流畅拖拽排序、跨页移动、文件夹独立分页、<code>⌘</code> 多选与就地改名。
      <br /><br />
    </td>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-sort.png" width="76" alt="一键智能整理" />
      <br /><br />
      <strong>一键智能整理</strong>
      <br /><br />
      按名称、添加日期、最近启动或图标色系自动排布，可自定义 Apple 应用与文件夹位置，整理前自动备份、随时撤销。
      <br /><br />
    </td>
  </tr>
  <tr>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-uninstall.png" width="76" alt="关联文件干净卸载" />
      <br /><br />
      <strong>干净卸载 · 联动清理</strong>
      <br /><br />
      长按图标或按住 <code>Option</code> 进入卸载模式，按类别扫描关联文件后勾选移入废纸篓，并自动清理 Dock 残留项。
      <br /><br />
    </td>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-customize.png" width="76" alt="外观与多屏定制" />
      <br /><br />
      <strong>外观与多屏定制</strong>
      <br /><br />
      自由调节网格行列数、图标大小与毛玻璃 / 模糊壁纸深度；支持多显示器唤起位置策略及自定义应用扫描目录。
      <br /><br />
    </td>
    <td align="center" width="33.3%">
      <br />
      <img src="assets/icons/feature-backup.png" width="76" alt="布局备份与迁移" />
      <br /><br />
      <strong>布局备份 · 轻松迁移</strong>
      <br /><br />
      一键导出与导入 JSON 布局备份，完整保留应用顺序、文件夹、自定义别名与全部设置，换机也能秒速还原。
      <br /><br />
    </td>
  </tr>
</table>

---

## 四款内置触感图标

应用内置 4 套同风格原生图标，切换后主应用与 Dock 图标插件会同步更新：

<table>
  <tr>
    <td align="center" width="25%">
      <img src="assets/icons/app-classic.png" width="72" alt="经典" /><br />
      <strong>经典</strong>
    </td>
    <td align="center" width="25%">
      <img src="assets/icons/app-brand.png" width="72" alt="时空之门" /><br />
      <strong>时空之门</strong>
    </td>
    <td align="center" width="25%">
      <img src="assets/icons/app-original.png" width="72" alt="回到启动台" /><br />
      <strong>回到启动台</strong>
    </td>
    <td align="center" width="25%">
      <img src="assets/icons/app-rocket.png" width="72" alt="火箭" /><br />
      <strong>火箭</strong>
    </td>
  </tr>
</table>

---

## 顺手交互与原生体验

- **纯原生架构**：基于 SwiftUI + AppKit 开发，零第三方运行时依赖，专为 macOS 26 及以上版本优化。
- **实时增量感知**：自动监听 `/Applications`、`/System/Applications`、`~/Applications` 及自定义目录变化，新装应用即时出现，暂时离线的应用保留原位。
- **高效丝滑渲染**：内置搜索排序缓存与按需分页挂载，应用数量再多也能秒开响应。
- **快捷操作顺手**：方向键选择、`Return` 启动、`Esc` 逐级返回、`⌘` 单击多选整理，右键支持 Finder 定位、查看原生简介、添加到 Dock 或退出应用。
