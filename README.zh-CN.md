<p align="center">
  <img src="Resources/AppIcon.png" alt="Glint App Icon" width="104" height="104" />
</p>

<h1 align="center">Glint（掠光）</h1>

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
  <img src="https://img.shields.io/badge/Release-v0.1.0-0F172A?style=flat-square&color=F59E0B" alt="Release v0.1.0" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT--NC%20(No%20Claude%20%C2%B7%20%E9%9D%9E%E5%95%86%E4%B8%9A)-0F172A?style=flat-square&color=EF4444" alt="MIT-NC License (No Claude · 非商业)" /></a>
</p>

---

## 为什么做 Glint？

macOS 用 **Quick Look（空格预览）** 优雅地解决了本地文件「随手看一眼、不打断心流」的问题；但面对网页链接，体验却一直停留在上个时代——你在飞书、微信、Slack、终端或笔记里只是想扫一眼一个链接，结果系统猛地横滑切走你的全屏工作空间，唤醒塞满几十个标签页的主力浏览器，留下一堆一次性历史记录，彻底打断专注状态。

**Glint 把「Quick Look」的直觉带到了网页世界**，并把高频日常 Web 工具（邮箱、AI 控制台、即时通讯）收拢进一个随时呼出、自动休眠的**常驻工具抽屉**：

- **零心流打断**：在任意全屏 App 和桌面 Space 正上方直接浮出，彻底告别 macOS 全屏横滑切换动画。
- **极简原生体量**：纯 Swift 6 + AppKit + `WKWebView` 构建，以 `LSUIElement` 无感常驻后台，不占 Dock、不扰 `⌘Tab`。
- **双模一闭环**：野生外链走 **Mode A（瞬态预览窗）** 阅后即焚，日常高频 Web 应用驻留 **Mode B（常驻工具抽屉）**，并与主力浏览器（Zen Browser / Chrome / Safari）及 [Velja](https://sindresorhus.com/velja) 无缝协同。

---

## 设计哲学（Design Philosophy）

Glint 背后的核心桌面效率范式可以用一句话概括：

> **后台隐身 · 全屏穿透 · 原生微壳 · 0ms 瞬态 · 用完即隐 · 不越界打扰主力。**

所有产品取舍与工程实现都围绕以下 **4 条底层支柱** 展开：

### 1. 零心流打断与空间穿透（Zero Flow Interruption & Space Piercing）
不应该为了「看一眼、扫两行」这种 10 秒级的微意图，就把用户从全屏 IDE、终端或文档工作空间猛地拽出去，被迫忍受桌面横滑动画、去唤醒一个塞满几十个标签页的重型主浏览器。
- Glint 采用 `LSUIElement = true`（无 Dock 图标、绝不污染 `⌘Tab`）与无边框毛玻璃 `NSPanel`（`.canJoinAllSpaces` + `.fullScreenAuxiliary` + `.transient`），直接在当前全屏上下文正上方浮现，彻底消除空间切换的割裂感。

### 2. 克制的「轻骑兵缓冲层」，绝不越界替代主力（A Restrained Buffer Layer, Not a Replacement）
好工具懂得自己的边界。Glint 的定位绝不是再造一个重型浏览器去取代你的主力工作台（如 Zen Browser / Chrome），而是甘当主力浏览器之前的**前置过滤与瞬态 HUD 缓冲层**：
- **轻重分流**：一次性、轻度消费的链接留在 **Mode A** 无痕阅后即焚，不给主力浏览器留下任何历史垃圾；真正值得精读沉淀或长期协作的页面，才通过 **`⌘O`** 显式晋升给主力浏览器。
- **极度克制的系统侵入性**：例如全局 `Esc` 热键严格限定仅在 Mode A 面板可见期间动态注册、面板一收起即刻卸载，绝不抢占终端 / IDE / Vim 的按键语义。

### 3. 0ms 响应与「召之即来、挥之即去」的瞬态闭环（Instant & Ephemeral Lifecycle）
高频微交互一旦需要等待冷启动，或者用完后还要手动关闭一堆残留标签页，体验就破产了。针对网页内容的不同生命周期，Glint 在双模之间做了清晰拆分：
- **Mode A（瞬态预览）**：秒开呈现、自动剥离追踪参数；按 `Esc`、`⌘W` 或**触控板三指轻拍**，立即彻底销毁 `WKWebView` 与 `WebContent` 进程（守住隐私与内存边界），并将键盘焦点精准无缝归还给唤起前的原应用。
- **Mode B（常驻工具抽屉）**：通过保活机制换取零白屏瞬切，同时用可配置的后台智能休眠、动态 App Nap 控制与多账号沙盒隔离，在「0ms 响应」与「内存克制」之间取得平衡。

### 4. 原生 AppKit 骨架 + 系统 WebKit 血肉的反 Electron 工程美学（Native Micro-Shell, Zero Electron）
一个轻量级桌面效率工具，不该背负上百 MB 的 Electron 包体与动辄数百 MB 的常驻内存税（Glint 最终 Release 安装包仅 **~1.8 MB ZIP / ~2.1 MB DMG**）：
- **Swift 6 + 原生 AppKit** 牢牢掌控所有系统级体验：窗口几何、全屏空间穿透、`.hudWindow` 毛玻璃质感、触控板手势与焦点归属。
- **系统内置 `WKWebView`** 承接现代网页渲染能力，不重复打包一份冗余的浏览器内核。

---

## 核心架构与体验闭环

```mermaid
flowchart LR
    EXT["外部点击链接\n（IM / 终端 / 笔记 / Velja）"] --> ROUTE["Glint 智能路由\n（追踪参数清洗 + 4 级分流）"]
    ROUTE -->|"命中 Mode B 已注册工具"| MODEB["Mode B · 常驻工具抽屉\n手风琴分组 · 子标签 · 多账号隔离 · 自动休眠"]
    ROUTE -->|"命中 Zen 固定/Essentials 标签"| ZEN["Zen Browser\n（直达接管）"]
    ROUTE -->|"命中 directToMainBrowserDomains"| MAIN["主力浏览器\n（mainBrowserBundleId）"]
    ROUTE -->|"默认（其余所有野生链接）"| MODEA["Mode A · 瞬态预览窗\nQuick Look for URL page"]

    MODEB -->|"点击外部链接"| MODEA
    MODEA -->|"⌘O / 点击顶栏域名"| MAIN
    MODEA -->|"⌥⌘O / Fn+点击"| VELJA["Velja 浏览器选择器"]
    MODEA -->|"Esc / ⌘W / 三指轻拍"| BURN["销毁 WebView 并精准归还焦点"]
```

### 一、Mode A · 瞬态预览窗（`Quick Look for URL page`）

专为那 80%「只想看 10 秒」的外部链接设计：

- **全屏空间穿透**：基于 `NSPanel`（`.canJoinAllSpaces` + `.fullScreenAuxiliary`），无论你在全屏 IDE、终端还是文档里点击链接，预览窗直接在当前画面上方浮出，绝不触发桌面空间横滑。
- **默认无痕，按需切登录态**：默认运行在 `WKWebsiteDataStore.nonPersistent()` 纯内存沙盒，不留 Cookie 与历史；遇到需要登录的页面按 **`⌘⇧A`** 即可原地切换至 Glint 共享登录态（顶栏亮起琥珀金 `共享登录态` 徽章），也可通过 `authenticatedDomains` 为常用站点自动开启。
- **阅后即焚与焦点归还**：按 **`Esc`**（窗口可见期间动态注册 Carbon 全局热键）、**`⌘W`** 或 **触控板三指轻拍**，立即销毁 `WKWebView` 与底层 `WebContent` 进程，并将键盘焦点精准归还给唤起前的原应用。
- **丝滑晋升与浏览器分流**：
  - **`⌘O` / `⌘Return`**（或点击顶栏居中域名）：将当前重定向后的最终地址一键移交主力浏览器打开，同时自毁预览窗。
  - **`⌥⌘O` / `Fn + 点击` 顶栏域名**：唤起 Velja 交互式浏览器选择器（未安装 Velja 时优雅降级为系统已装浏览器菜单），选中后即刻自毁。
  - **页内 `⌘ + 左键点击`**：后台静默投递至主力浏览器，不打断当前预览。
  - **页内 `Fn + 左键点击`**：在 Velja 中选浏览器打开，保持当前预览窗不关闭。
- **追踪参数自动清洗**：进入预览与 **`⌘⇧C`** 复制链接时自动剥离 `utm_*`、`spm`、`fbclid`、`igshid`、`gclid`、`mc_cid`、`mc_eid` 等追踪尾巴，并弹出电弧青 `Copied` 轻提示。
- **极简视觉克制**：仅 `28pt` 深空雾灰毛玻璃顶栏，展示安全锁图标与精简主域名（悬停看完整 URL）、`1.5pt` 电弧青细线进度条，默认偏右上弹出（`800×540`）并自动记忆用户拖拽后的尺寸。

### 二、Mode B · 常驻工具抽屉（Keep-Alive Tool Drawer）

直接启动 Glint（通过 Spotlight、Alfred、Raycast 或 `open -a Glint`），即可在任意全屏空间上方呼出桌面宽屏比例的工具抽屉（默认 `1080×820`，支持贴右/贴左停靠、自由拖拽并持久记忆窗口位置与尺寸）：

- **手风琴 Deck 分组 + `44pt` 毛玻璃侧轨**：按场景整理高频 Web 工具（邮箱、AI、研发、文档等），零白屏瞬切。
- **动态子标签 & 原生 OAuth 弹窗**：同服务内深链与 `target="_blank"` 自动在当前工具的子标签页打开（**`⌘W`** 优先关闭当前子标签，处于主标签时收起抽屉）；内置 `OAuthPopupController` 完整保留 `window.opener`，Google、GitHub、微信、飞书等第三方 SSO 登录顺畅闭环。
- **智能休眠与 App Nap 精准控制**：
  - 未置顶的后台工具在空闲超过设定时间（`5 / 15 / 30 / 60 分钟`，支持配置文件与右键菜单实时覆写）后自动休眠释放 WebView 内存，同时完整保留 `WKWebsiteDataStore` 登录态与最后访问 URL。
  - 置顶工具（`pinned: true` 或 `hibernateAfterMinutes: 0`）全天候保活，由 `ProcessInfo.beginActivity` 精准抑制系统 App Nap；所有活跃工具休眠后自动释放节能锁。
- **多账号沙盒物理隔离**：基于 macOS 14+ 原生 `WKWebsiteDataStore(forIdentifier:)` 确定性 UUID 映射。默认共享统一登录态（同体系 SSO 互通），也支持在配置或右键菜单中为任意工具指定独立 Profile（如 `"work"` / `"personal"`），同域名多账号并存互不干扰。
- **抽屉内外闭环路由**：在工具内点击外部链接默认直接唤起 Mode A 瞬态预览窗，看完按 `Esc` 焦点直接回到抽屉；同源附件 CDN 与常见 SSO 域名留在抽屉内无感完成。

### 三、全局智能分流与效率生态集成

- **4 级智能入站路由（`IncomingURLRoutingPolicy`）**：
  1. **已注册 Mode B 工具**（`routeRegisteredToolsToModeB`）：命中已配置工具域名时直接切入对应工具（深链自动在子标签打开）。
  2. **Zen Browser 固定 / Essentials 标签感知**（`routeZenPinnedToMainBrowser`）：内置 `ZenPinnedStore` 直接解析 Zen 的 LZ4 会话存储，命中固定标签的链接自动直达 Zen Browser——即便你的 `mainBrowserBundleId` 设为了 Chrome 或其他浏览器。
  3. **主力浏览器直通白名单**（`directToMainBrowserDomains`）：如 `github.com`、`linear.app` 等重度工作台域名直接移交主力浏览器。
  4. **Mode A 瞬态预览兜底**：其余链接秒开 Mode A 预览窗（可通过 `glint://peek?url=...&force=peek` 强制走预览窗）。
- **系统级全局 `Fn + 点击` 抓链选择器**：基于 `CGEventTap` + 辅助功能（`AXUIElement`）实现，兼容 Chromium、Electron、Gecko 及 macOS 原生应用，并内置 **3 秒意图宽限期（`intentGraceSeconds`）** 以覆盖异步跳转类应用，全局任意位置 `Fn + 点击` 即可唤起 Velja 选浏览器。
- **Bitwarden（`rbw`）原生自动填充（`⌘⇧L`）**：Mode A 与 Mode B 均支持，结合域名与中英文服务别名智能匹配、多账号选择弹窗及 React/Vue/原生表单填充。
- **原生下载、文件上传与动态 Safari UA**：完整支持 `WKDownload` 附件下载（带顶栏进度提示与重名安全去重）与 `NSOpenPanel` 文件上传；自动探测宿主机 Safari 版本生成实时 User-Agent，告别 Gmail 等严格站点的「浏览器版本过旧」拦截。
- **本地代理 & TUN 模式自适应**：优先读取 `config.json` 的 `proxyUrl`，自动过滤 IDE 注入的内部 RPC 代理环境变量；系统代理关闭时自动探测常见本地 Clash / Surge / v2ray 端口（`7898` / `7890` / `7897` / `6152` / `10808`），在 TUN 模式下自动清空陈旧代理并关闭多余的 SafeBrowsing XPC 延迟。

---

## 视觉设计规范（Design Tokens）

无标题栏毛玻璃悬浮设计，用极克制的边框微光与状态徽章传达窗口生命周期：

| 语义角色 | 名称 | 色值 / 材质 | 适用场景 |
| :--- | :--- | :--- | :--- |
| **瞬态预览强调色** | **Ion Cyan（电弧青）** | `#2DD4BF` | Mode A `1pt` 边框微光（35% 透明）、`1.5pt` 加载进度线、`Copied` 与下载提示 |
| **常驻 / 登录态强调色** | **Pulse Amber（琥珀金）** | `#F59E0B` | Mode B 抽屉边框微光（38% 透明）、激活工具指示条、Mode A 共享登录态徽章 |
| **提醒 / 异常色** | **Signal Coral（珊瑚红）** | `#EF4444` | 未读提醒与错误反馈轻提示 |
| **窗口毛玻璃底色** | **Obsidian Glass（深空雾灰）** | `#0F172A` @ 78% + `.hudWindow` | Mode A `28pt` 顶栏与 Mode B `44pt` 侧边窄轨 |
| **几何圆角** | Continuous Corner Curve | `14pt` | Mode A / Mode B 统一连续平滑圆角 |

---

## 安装与上手

### 系统要求

- **macOS 14.0+**（Sonoma / Sequoia 及以上）
- 预编译 Release 安装包面向 **Apple Silicon（`arm64`）**（Intel Mac 可通过 Swift 6 从源码编译）
- 推荐搭档（可选）：
  - [Velja](https://sindresorhus.com/velja) — 强烈推荐，用于系统默认浏览器路由及 `Fn + 点击` 交互式选浏览器
  - [`rbw`](https://github.com/doy/rbw) — Bitwarden 非官方 CLI，用于 `⌘⇧L` 自动填充密码

### 方式一：直接下载预编译 Release（推荐）

1. 前往 [Releases](https://github.com/catclever/glint/releases) 页面下载 **`Glint-v0.1.0-macos-arm64.dmg`**（或 `.zip`）。
2. 将 **`Glint.app`** 拖入 **`/Applications`**（应用程序目录）。
3. **首次打开说明（无付费公证的个人开源构建）**：
   由于本开源版本采用 Ad-hoc 签名而未经过 Apple Developer 付费公证，首次打开时 macOS Gatekeeper 可能会提示「无法打开」或「已损坏」。在终端执行一次移除隔离属性命令即可正常启动：
   ```bash
   xattr -cr /Applications/Glint.app
   open -a /Applications/Glint.app
   ```

### 方式二：从源码编译安装（Swift 6）

```bash
git clone https://github.com/catclever/glint.git
cd glint

# 可选（推荐开发者执行）：一次性生成本地自签代码签名证书
# 避免每次重新编译后丢失 macOS 辅助功能（Accessibility）权限
bash scripts/setup_codesign_cert.sh

# 编译 Release 版本、签名打包 Glint.app、安装至 /Applications 并刷新 LaunchServices
bash scripts/build_app.sh --release --install
```

### 30 秒接入 Velja（最佳实践）

Glint 在 `Info.plist` 中同时声明了 `http`/`https`（`CFBundleURLTypes`）与 `public.html`（`CFBundleDocumentTypes`），系统与 Velja 会自动将其识别为完整浏览器：

1. 将 **Velja** 设为 macOS 默认浏览器。
2. 打开 **Velja → Settings → General**，将 **Default Browser** 选为 **Glint**。
3. （可选）在 Velja 中为特定应用或域名配置独立分流规则。
4. 现在在任何软件里点击链接，Glint 都会直接在当前空间上方秒开预览！

---

## 快捷键与手势速查

### Mode A · 瞬态预览窗

| 快捷键 / 手势 | 行为 |
| :--- | :--- |
| `Esc` / `⌘W` | 阅后即焚：立即销毁 WebView 并归还焦点至原活跃应用 |
| **触控板三指轻拍** | 快捷关闭：同上，流畅销毁并归还焦点 |
| `⌘O` / `⌘Return` / 点击顶栏域名 | 一键晋升：用主力浏览器打开当前页面并自毁预览窗 |
| `⌥⌘O` / `Fn + 点击` 顶栏域名 | 唤起 Velja 浏览器选择器（或系统浏览器菜单），选中后自毁 |
| `⌘⇧C` | 复制清洗后的干净 URL（闪烁电弧青 `Copied` 提示） |
| `⌘⇧A` | 将当前页面切换至 Glint 共享登录态重新加载 |
| `⌘⇧L` | 触发 Bitwarden（`rbw`）密码自动填充 |
| `⌘[` / `⌘]` / `⌘R` | 页面后退 / 前进 / 刷新 |
| 页内 `⌘ + 左键点击` | 后台静默投递至主力浏览器打开 |
| 页内 `Fn + 左键点击` | 唤起 Velja 选浏览器打开（不关闭当前预览窗） |

### Mode B · 常驻工具抽屉

| 快捷键 / 手势 | 行为 |
| :--- | :--- |
| 直接打开 `Glint.app`（Spotlight / Alfred / Raycast） | 在当前空间上方呼出 Mode B 工具抽屉 |
| `⌘W` | 智能关闭：当前在子标签时关闭子标签；在主标签时隐藏抽屉（保活不销毁） |
| **触控板三指轻拍** | 快捷隐藏抽屉（保留后台状态） |
| `⌘⇧L` | 在当前标签页触发 Bitwarden（`rbw`）自动填充 |
| `⌘[` / `⌘]` / `⌘R` | 当前标签页后退 / 前进 / 刷新 |
| 页内 `⌘ + 左键点击` | 在主力浏览器打开链接 |
| 页内 `Fn + 左键点击` | 唤起 Velja 浏览器选择器 |
| 右键点击侧轨工具图标 | 置顶/取消置顶、调整休眠时间（`5/15/30/60m` 或永不休眠）、切换多账号 Profile、重载或立即休眠 |

### 全局手势

| 操作 | 行为 |
| :--- | :--- |
| 全局任意处 `Fn + 左键点击` | 通过辅助功能 API（或 3 秒意图宽限期）捕获链接并呼出 Velja 浏览器选择器 |

---

## 配置文件说明（`~/.config/glint/config.json`）

无配置文件时 Glint 会自动以内置默认配置启动；创建 `~/.config/glint/config.json` 即可深度定制你的工作流：

```json
{
  "proxyUrl": null,
  "mainBrowserBundleId": "app.zen-browser.zen",
  "drawerEdge": "right",
  "directToMainBrowserDomains": [
    "github.com",
    "linear.app"
  ],
  "authenticatedDomains": [
    "notion.so",
    "docs.google.com"
  ],
  "routeZenPinnedToMainBrowser": true,
  "routeRegisteredToolsToModeB": true,
  "globalLinkPicker": {
    "enabled": true,
    "modifier": "fn",
    "sanitizeURL": true,
    "promptAccessibilityOnLaunch": true,
    "intentGraceSeconds": 3.0
  },
  "decks": [
    {
      "id": "mail",
      "name": "邮箱",
      "icon": "envelope.fill",
      "tools": [
        {
          "id": "gmail",
          "name": "Gmail",
          "url": "https://mail.google.com",
          "icon": "envelope.badge.fill",
          "profile": null,
          "pinned": true,
          "hibernateAfterMinutes": 0
        },
        {
          "id": "work-mail",
          "name": "工作邮箱",
          "url": "https://mail.google.com",
          "icon": "building.2.fill",
          "profile": "work",
          "pinned": false,
          "hibernateAfterMinutes": 15
        }
      ]
    },
    {
      "id": "ai",
      "name": "AI 工具",
      "icon": "sparkles",
      "tools": [
        {
          "id": "claude",
          "name": "Claude",
          "url": "https://claude.ai",
          "icon": "bubble.left.and.sparkles.fill",
          "pinned": false,
          "hibernateAfterMinutes": 15
        }
      ]
    }
  ]
}
```

### 字段详解

| 配置项 | 类型 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `proxyUrl` | `String?` | `null` | 手动指定代理（如 `http://127.0.0.1:7890`、`socks5://...`），填 `"direct"` 或 `"none"` 强制直连；留 `null` 自动适配系统代理 / TUN / 常见本地代理端口。 |
| `mainBrowserBundleId` | `String` | `"app.zen-browser.zen"` | 主力浏览器 Bundle ID（如 `"com.google.Chrome"`、`"company.thebrowser.Browser"`、`"com.apple.Safari"`）。 |
| `drawerEdge` | `"right" \| "left"` | `"right"` | Mode B 工具抽屉默认停靠边缘。 |
| `directToMainBrowserDomains` | `[String]` | `["github.com", "linear.app"]` | 外部点击命中这些域名时直接移交主力浏览器打开。 |
| `authenticatedDomains` | `[String]` | `[]` | 命中这些域名时，Mode A 预览窗自动启用共享登录态。 |
| `routeZenPinnedToMainBrowser` | `Bool` | `true` | 命中 Zen Browser 固定/Essentials 标签的链接自动直达 Zen Browser。 |
| `routeRegisteredToolsToModeB` | `Bool` | `true` | 命中 Mode B 已注册工具的链接自动切入对应工具打开。 |
| `globalLinkPicker` | `Object` | `enabled: true, modifier: "fn"` | 全局 `Fn + 点击` 抓链开关、修饰键、URL 清洗、启动辅助功能提示与 `intentGraceSeconds`（默认 `3.0` 秒）。 |
| `decks` | `[Deck]` | 默认邮箱分组 | 工具分组列表（`id`、`name`、SF Symbol `icon`、及 `tools` 数组，支持独立 `profile`、`pinned` 与 `hibernateAfterMinutes`）。 |

---

## 命令行与自定义协议（`glint://`）

方便集成到 Raycast、Alfred、Hammerspoon 或 Shell 自动化脚本：

```bash
# 用 Mode A 预览指定链接（自动清洗追踪参数）
open "glint://peek?url=https%3A%2F%2Fexample.com%3Futm_source%3Dnewsletter"

# 强制走 Mode A 预览（跳过 Mode B / Zen 智能分流）
open "glint://peek?url=https%3A%2F%2Fgithub.com&force=peek"

# 直接以 Glint 打开普通 HTTP(S) 链接（与 Velja 分发行为一致）
open -a /Applications/Glint.app "https://example.com"

# 呼出 Mode B 常驻工具抽屉
open -a /Applications/Glint.app
```

---

## 工程结构与二次开发

项目采用纯 SwiftPM 组织，将**无 UI 纯策略层（`GlintCore`）**与 **AppKit / WebKit 界面编排层（`Glint`）** 清晰解耦，全面开启 **Swift 6 严格并发检查**（`@MainActor` 界面隔离 + `Sendable` 核心模型）：

```text
glint/
├── Package.swift                  # SwiftPM 清单（macOS 14+, Swift 6）
├── Resources/
│   ├── Info.plist                 # http/https + glint:// + public.html 协议声明
│   ├── AppIcon.icns               # 原生 macOS 应用图标
│   └── AppIcon.png                # README 展示图标
├── Sources/
│   ├── GlintCore/                 # 纯逻辑与策略核心（全覆盖单元测试）
│   │   ├── URLRouter.swift                  # 协议路由与追踪参数清洗
│   │   ├── IncomingURLRoutingPolicy.swift   # 4 级入站智能分流策略
│   │   ├── DrawerLinkPolicy.swift           # Mode B 内外链 / 子标签 / OAuth / Peek 策略
│   │   ├── GlintConfig.swift                # 配置解析、Profile UUID 映射与运行时覆写
│   │   ├── BrowserHandoff.swift             # 主力浏览器与 Velja 移交 + 防自递归保护
│   │   ├── ZenPinnedStore.swift             # Zen Browser LZ4 会话文件读取器
│   │   ├── HibernationPolicy.swift          # 后台 WebView 内存休眠与 App Nap 策略
│   │   ├── GlobalLinkPickerPolicy.swift     # AX 角色/应用规则与意图宽限期策略
│   │   ├── BitwardenModels.swift            # rbw 解析、域名/双语别名匹配与填充脚本生成
│   │   ├── DownloadPolicy.swift             # 附件下载启发式与文件名安全清洗
│   │   ├── ThreeFingerTapDetector.swift     # 纯触控板三指轻拍状态机
│   │   ├── ProxySettings.swift              # 本地代理 / TUN 探测与排除规则
│   │   └── GlintTheme.swift                 # 视觉 Tokens、窗口几何算法与动态 Safari UA
│   └── Glint/                     # AppKit + WebKit 原生界面层
│       ├── GlintApp.swift                   # NSApplicationDelegate 与 AppleEvent 路由
│       ├── PeekPanel.swift / PeekHeaderView.swift / PeekWindowController.swift
│       ├── ToolWindowPanel.swift / ToolRailView.swift / ToolSubTabBarView.swift / ToolWindowController.swift
│       ├── OAuthPopupController.swift       # 保留 window.opener 的 OAuth 弹窗容器
│       ├── GlobalLinkPickerMonitor.swift    # CGEventTap + AXUIElement 全局抓链监听
│       ├── EscapeHotKeyMonitor.swift        # 动态 Carbon Esc 全局热键
│       ├── TrackpadPinchMonitor.swift       # 触控板间接触摸桥接
│       ├── BitwardenService.swift           # rbw CLI 执行与凭据选择弹窗
│       └── DownloadManager.swift            # WKDownload 与 NSOpenPanel 管理
├── Tests/GlintTests/              # GlintCore 完整 XCTest 单元测试套件
└── scripts/
    ├── build_app.sh               # 本地编译、签名与 /Applications 安装脚本
    ├── setup_codesign_cert.sh     # 本地固定自签证书配置脚本
    └── package_release.sh         # Release 版 DMG + ZIP + SHA256 一键打包脚本
```

### 运行测试与本地打包 Release

```bash
# 运行全部单元测试
swift test

# 在 dist/ 目录生成 Ad-hoc 签名的 Release 版 DMG、ZIP 与 SHA256SUMS.txt
bash scripts/package_release.sh
```

---

## 姊妹生态 · 同源哲学的双生落子

Glint 是同一套 macOS 桌面效率哲学在**网页与工具流**维度上的体系化实现；在**本地文件**维度上，它还有一个同源姊妹工具 **Qled**（*Quick Look Editor*，面向本地 `.md` / `.json` 的 0ms 预热 HUD 编辑器）。两者共享同一套「后台隐身、全屏穿透、原生微壳、零心流打断」的灵魂，仅因承载对象（外部动态网页 vs 本地可信文本）的本质差异而自然分化：

| 对比维度 | **Glint**（外部网页 / Web 工具流） | [**Qled**](https://github.com/catclever/qled)（姊妹项目 · 本地 `.md` / `.json`） |
| :--- | :--- | :--- |
| **产品定位** | **Quick Look for URL page** + 常驻工具抽屉 | **可编辑的 Quick Look**（Typora 级 Live Preview + 零 AST 格式篡改） |
| **退场终点** | **消费即忘 / 向上晋升**：Mode A 阅后即焚，有价值才 `⌘O` 移交主力浏览器 | **安全落盘**：`Esc`/失焦触发校验与原子写入（JSON 非法时红框震动拦截防写坏配置） |
| **内存与生命周期** | **双模拆分**：Mode A 为隐私与内存彻底无痕销毁进程；Mode B 做多实例保活与智能休眠 | **单实例常驻预热**：本地编辑器极轻且可信，始终复用同一预热好的 `WKWebView` |
| **系统拓扑角色** | **分流中枢**：上游接 Velja 与全局 `Fn+点击` 抓链，下游分流至 Mode A / Mode B / Zen Browser | **终端节点**：承接 `qled://` 与文件打开唤起，绝不强抢 Finder 默认打开方式 |

> **真实工作流联动示例**：在任何终端或启动器中直接用 Qled 打开并安全编辑 Glint 的配置文件（享受 JSON 语法校验防写坏与原子保存）：
> ```bash
> open "qled://open?path=~/.config/glint/config.json"
> ```
> 前往姊妹项目仓库：**[github.com/catclever/qled](https://github.com/catclever/qled)**

---

## 开源协议

Copyright © 2026 Kael.Cai.

本项目采用 **[MIT-NC 协议（No Claude · 非商业开源）](LICENSE)** 发布：
- **No Claude / 禁止 Anthropic 使用**：未经作者事先书面许可，严禁 Anthropic（及其关联方与 Claude / Claude Code 等 Claude 系列模型、Agent 或服务）对本项目及文档进行使用、抓取、训练、评测、处理或再分发。
- **仅限非商业使用**：你可以免费用于个人使用、学习交流、学术研究及其他非商业开源用途；如需用于任何商业产品或盈利性分发，请先联系作者获取书面授权。
