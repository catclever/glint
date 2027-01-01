<p align="center">
  <img src="Resources/AppIcon.png" alt="Glint App Icon" width="104" height="104" />
</p>

<h1 align="center">Glint </h1>

<p align="center">
  <strong>Quick Look for URL page</strong>
</p>

<p align="center">
  基于 Swift 6 + AppKit + WebKit 纯原生打造的 macOS 瞬态网页预览窗与常驻工具抽屉 —— 零 Electron 依赖。
</p>

<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp;
  <a href="README.zh-CN.md"><strong>简体中文</strong></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-0F172A?style=flat-square&logo=apple&logoColor=2DD4BF" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-6.0-0F172A?style=flat-square&logo=swift&logoColor=F59E0B" alt="Swift 6" />
  <img src="https://img.shields.io/badge/技术栈-AppKit%20%2B%20WKWebView-0F172A?style=flat-square&color=2DD4BF" alt="AppKit + WKWebView" />
  <img src="https://img.shields.io/badge/Release-v0.1.1-0F172A?style=flat-square&color=F59E0B" alt="Release v0.1.1" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT--NC%20(No%20Claude%20%C2%B7%20%E9%9D%9E%E5%95%86%E4%B8%9A)-0F172A?style=flat-square&color=EF4444" alt="MIT-NC License (No Claude · 非商业)" /></a>
</p>

<p align="center"><sub><i>献给某个对心流有追求的小朋友。</i></sub></p>

---

## 为什么要有 Glint？

你用 **Quick Look（空格预览）** 吗？天外飞仙「看一眼就走」，特别适合这个注意力只有5秒钟的时代。

但对方发过来了一个网页链接，比如X、Notion、Gemini的对话分享……废话，谁还不是5G冲浪呢？抓稳，现在macOS要把你拽进塞了几十个标签页的浏览器，2秒之后它就要铺满屏幕了。哦，CMD+Tab之前，记得关掉这个标签页，不然下次你还会看见它……

为什么不能也**Quick Look**一下呢？

所以你有了**Glint**，一个斥候骑兵浏览器：全屏穿透、快速预览、轻量纯原生（仅 ~1.8 MB），必要的时候一键塞进主浏览器。

如果你还记得Little Arc，是的，但是更小、更快、更轻。

---

## 典型场景

- **随手看一眼链接**
  在聊天软件里点了网页链接，既不想被切走去主浏览器，也不想被夹带私货的内置浏览器折磨——原地弹开扫一眼，看完即关，90%的信息这样就够了。
- **高频 Web 工具收集**
  邮箱、AI 聊天、常用后台，总有一些网页经常要打开，所以你浏览器里的标签总是舍不得关，直到短得看不见。把它们都优雅地收集起来吧，Glint提供了快速抽屉入口，召之即来，挥之即去。
- 👍🏻强烈建议：**配合 [Velja](https://sindresorhus.com/velja) 食用**
  如果全局天外飞仙太激进，可以配合Velja路由规则接管指定的app里的链接；Glint也反向升级了Velja的Prompt打开（Fn+点击），双厨狂喜~
- **如果你也在用 Zen Browser**
  Glint 会自动读取 Zen 里的固定标签（Pinned / Essentials），点到这些站点直接回 Zen 打开，不用手动维护规则。（R.I.P Arc）

```mermaid
flowchart LR
    EXT["外部点击链接\n（IM / 终端 / 笔记 / Velja）"] --> ROUTE["Glint 智能路由"]
    ROUTE -->|"命中 Mode B 工具"| MODEB["Mode B · 常驻工具抽屉"]
    ROUTE -->|"命中 Zen 固定标签 / 白名单"| MAIN["Zen / 主力浏览器"]
    ROUTE -->|"其余野生链接"| MODEA["Mode A · 瞬态预览窗"]

    MODEB -->|"点击外链"| MODEA
    MODEA -->|"⌘O 晋升"| MAIN
    MODEA -->|"Esc / 三指轻拍"| BURN["阅后即焚 · 归还焦点"]
```

---

## 核心特性

- **全屏空间穿透 & 后台隐身**：基于无边框毛玻璃 `NSPanel`，在任意全屏 App 正上方直接浮出，零桌面横滑切换；以 `LSUIElement` 隐身运行，不占 Dock 与 `⌘Tab`。
- **无痕阅后即焚（Mode A）**：默认纯内存无痕沙盒，自动清洗 `utm_*`、`spm`、`fbclid`、`igshid`、`gclid` 等追踪参数；关闭即销毁 `WebContent` 进程并无缝归还焦点。
- **零侵入热键**：全局 `Esc` 仅在预览窗可见时动态生效、收起即卸载，绝不抢占 Vim 或终端快捷键。
- **按需登录态 & 一键晋升**：无痕预览遇到需登录的页面可原地切至共享登录态，值得精读则一键移交主力浏览器并自毁预览窗。
- **常驻工具抽屉 & 保活智能休眠（Mode B）**：以手风琴 Deck 分组与 `44pt` 毛玻璃侧轨收纳高频 Web 工具，支持动态子标签与保留 `window.opener` 的原生 OAuth 弹窗；置顶工具零白屏保活，未置顶工具空闲自动休眠省内存且保留登录态。
- **多账号沙盒隔离**：基于 macOS 14+ 原生 `WKWebsiteDataStore(forIdentifier:)`，同一网站可按不同 Profile 并行登录多个账号，互不串号。
- **智能链接分流**：内置入站分流策略，自动识别已注册的 Mode B 工具、Zen Browser 固定 / Essentials 标签及自定义直通域名，其余野生链接一律落入 Mode A 预览。
- **效率工具与网络环境无缝适配**：动态匹配宿主机 Safari UA 防严格站点拦截、内置 Bitwarden（`rbw`）密码自动填充、自动适配本地代理与 TUN 模式。
- **纯原生零 Electron**：Swift 6 + AppKit + 系统 `WKWebView` 打造，Release 安装包仅 ~1.8 MB。

---

## 安装与上手

### 1. 下载安装（macOS 14.0+ · Apple Silicon）

1. 前往 [Releases](https://github.com/catclever/glint/releases) 下载 **`Glint-v0.1.1-macos-arm64.dmg`**（或 `.zip`），将 `Glint.app` 拖入 `/Applications`。
2. 首次打开若系统拦截，在终端执行一次移除隔离属性即可：
   ```bash
   xattr -cr /Applications/Glint.app
   open -a /Applications/Glint.app
   ```

> 需要从源码编译、配置本地签名证书、运行单元测试或自行打包 Release？请参阅 **[BUILDING.md](BUILDING.md)**。

### 2. 推荐搭配：配置 Velja

1. 安装 [Velja](https://sindresorhus.com/velja) 并将其设为 macOS 系统默认浏览器。
2. 打开 **Velja → Settings → General**，将 **Default Browser** 设为 **Glint**，让默认外链统一先进入 Glint。
3. （可选）在 **Velja → Settings → Rules** 中为特定应用或域名单独指定浏览器；日常也可配合 `Fn + 点击` 随时呼出 Velja 临时挑选浏览器。

---

## 核心操作说明

### 日常最常用操作

| 操作 | 快捷键 / 手势 | 说明 |
| :--- | :--- | :--- |
| **关闭 / 收起窗口** | `⌘W` 或 **触控板三指轻拍** | Mode A 销毁预览并归还焦点；Mode B 优先关当前子标签，主标签时隐藏保活 |
| **阅后即焚（Mode A）** | `Esc` | 立即销毁当前预览窗并归还焦点 |
| **晋升至主力浏览器** | `⌘O` / `⌘Return` / 点击顶栏域名 | 用主力浏览器打开当前页并自毁预览窗 |
| **临时切登录态** | `⌘⇧A` | 在共享登录态下重新加载当前页 |
| **复制干净链接** | `⌘⇧C` | 复制已去除追踪参数的干净 URL |
| **呼出工具抽屉（Mode B）** | 直接打开 `Glint.app` | 通过 Spotlight / Alfred / Raycast 在当前空间上方呼出抽屉 |

### 关于配置（Mode B 强依赖配置）

- **Mode A** 开箱即用，无需任何配置。
- **Mode B 重度依赖配置文件 `~/.config/glint/config.json`**：内置默认配置仅包含基础示例邮箱分组，要定制你自己的高频工具分组（Decks）、多账号 Profile 隔离、休眠时长、主力浏览器与智能分流白名单，请创建并编辑 `~/.config/glint/config.json`：

```json
{
  "mainBrowserBundleId": "app.zen-browser.zen",
  "drawerEdge": "right",
  "directToMainBrowserDomains": ["github.com", "linear.app"],
  "decks": [
    {
      "id": "mail",
      "name": "邮箱",
      "icon": "envelope.fill",
      "tools": [
        { "id": "gmail", "name": "Gmail", "url": "https://mail.google.com", "pinned": true, "hibernateAfterMinutes": 0 }
      ]
    }
  ]
}
```

> 📖 想要解锁全部进阶玩法——完整快捷键表、全局 `Fn + 点击` 抓链选择器（Velja 联动）、Bitwarden（`rbw`）`⌘⇧L` 自动填充、完整 `config.json` 字段手册与 `glint://` CLI 协议——请查阅 **[Play Manual 完整操作手册（MANUAL.zh-CN.md）](MANUAL.zh-CN.md)**。

---

## 工程结构

```text
glint/
├── Package.swift
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icns
│   └── AppIcon.png
├── Sources/
│   ├── GlintCore/
│   │   ├── BitwardenModels.swift
│   │   ├── BrowserHandoff.swift
│   │   ├── DownloadPolicy.swift
│   │   ├── DrawerLinkPolicy.swift
│   │   ├── GlintConfig.swift
│   │   ├── GlintTheme.swift
│   │   ├── GlobalLinkPickerPolicy.swift
│   │   ├── HibernationPolicy.swift
│   │   ├── IncomingURLRoutingPolicy.swift
│   │   ├── PinchGestureDetector.swift
│   │   ├── ProxySettings.swift
│   │   ├── ThreeFingerTapDetector.swift
│   │   ├── URLRouter.swift
│   │   └── ZenPinnedStore.swift
│   └── Glint/
│       ├── BitwardenService.swift
│       ├── DownloadManager.swift
│       ├── EscapeHotKeyMonitor.swift
│       ├── GlintApp.swift
│       ├── GlobalLinkPickerMonitor.swift
│       ├── OAuthPopupController.swift
│       ├── PeekHeaderView.swift
│       ├── PeekPanel.swift
│       ├── PeekWindowController.swift
│       ├── ToolRailView.swift
│       ├── ToolSubTabBarView.swift
│       ├── ToolWindowController.swift
│       ├── ToolWindowPanel.swift
│       └── TrackpadPinchMonitor.swift
├── Tests/GlintTests/
└── scripts/
    ├── build_app.sh
    ├── setup_codesign_cert.sh
    └── package_release.sh
```

---

## 姊妹生态

同一套「后台隐身、全屏穿透、轻量原生、零心流打断」理念在本地文件维度上的姊妹实现：**[Qled](https://github.com/catclever/qled)**（面向本地 `.md` / `.json` 的可编辑 Quick Look，零 AST 格式篡改）。

- **真实联动**：直接用 Qled 的 JSON 校验防写坏 HUD 编辑 Glint 配置：
  ```bash
  open "qled://open?path=~/.config/glint/config.json"
  ```

---

## 开源协议

Copyright © 2026 Kael.Cai.

本项目采用 **[MIT-NC 协议（No Claude · 非商业开源）](LICENSE)**：
- **No Claude / 禁止 Anthropic 使用**：未经作者书面许可，禁止 Anthropic 及 Claude 系列模型、Agent 或服务对本项目进行使用、抓取、训练、评测或处理。
- **仅限非商业使用**：个人、学习、研究及非商业开源免费；商业用途请联系作者获取书面授权。
