# Glint（掠光）— macOS 瞬态预览与常驻工具引擎规格书

## 1. 项目概览与系统定位

**Glint** 是一款基于 macOS 原生 `Swift + AppKit + WKWebView` 构建的极轻量双模网页容器（零 Electron 依赖）。它在桌面工作流中与 **Velja**（全局链接路由）及 **Zen Browser**（主力工作台）协同，承担两项核心职责：

1. **Mode A · 瞬态预览窗（Little Arc 模式）**：接管外部软件（IM、终端、文档）点击的野生链接，在当前全屏/桌面空间正上方秒开无痕悬浮窗，阅后按 `Esc` 即焚，需深度处理则按 `⌘O` 一键移交 Zen Browser。
2. **Mode B · 常驻工具抽屉（Keep-Alive 模式）**：承接高频、跨应用、强实时的 4～6 个核心 Web 工具（主力邮箱、核心 IM、快捷 AI/翻译），通过系统级防休眠与视图树驻留实现全天候后台保活与 0ms 全局呼出。

### 基础技术栈
- **系统要求**：macOS 14.0+ (Sonoma / Sequoia)
- **核心框架**：Swift 6, AppKit (`NSPanel`, `NSVisualEffectView`), WebKit (`WKWebView`, `WKWebsiteDataStore`)
- **Bundle ID**：`dev.local.glint`
- **URL Scheme**：原生注册 `http` / `https`（供 Velja 识别为浏览器）及自定义 `glint://`
- **配置文件路径**：`~/.config/glint/config.json`（支持文件变更热重载）

---

## 2. 视觉与主题色规范（Design Tokens）

整体采用无标题栏（Borderless）毛玻璃悬浮设计，通过边框与指示点颜色传递窗口生命周期语义：

| 语义角色 | 名称 | 色值 / 材质 | 适用场景 |
| :--- | :--- | :--- | :--- |
| **Primary Accent** | **Ion Cyan（电弧青）** | `#2DD4BF` (`rgb(45, 212, 191)`) | Mode A 瞬态窗 `1pt` 边框微光（35% 透明度）、顶部极细加载进度条、高亮按钮 |
| **Keep-Alive Accent** | **Pulse Amber（琥珀金）** | `#F59E0B` (`rgb(245, 158, 11)`) | Mode B 常驻抽屉的保活状态微点、当前激活工具指示条 |
| **Alert / Badge** | **Signal Coral（珊瑚红）** | `#EF4444` (`rgb(239, 68, 68)`) | Mode B 侧栏图标未读消息红点与数字角标 |
| **Window Surface** | **Obsidian Glass（深空雾灰）** | `#0F172A` @ 78% + `.hudWindow` 毛玻璃 | 顶部极简状态栏与 Mode B 侧边 `44pt` 图标窄轨背景 |

- **窗口圆角**：统一 `14pt` 连续平滑圆角（Continuous Corner Curve）
- **极简顶栏（Mode A）**：仅 `28pt` 高，居中显示安全锁图标与主域名（hover 显示完整 URL），底部贴合 `1.5pt` 电弧青加载进度线，加载完成后自动淡出。

---

## 3. 核心模块一：瞬态预览窗（Mode A — Little Arc）

### 3.1 唤起与路由接入
- 在 `Info.plist` 中声明 `http` 与 `https` 的 `CFBundleURLTypes`（Viewer 角色），使 **Velja** 可直接将 Glint 选作目标分流应用。
- 接收 `application(_:open urls:)` 回调后，自动执行 **URL 追踪参数清洗**（剥离 `utm_*`、`spm`、`fbclid`、`igshid` 等常见尾巴），随后拉起 Mode A 预览窗。
- 支持自定义协议调用：`glint://peek?url=<encoded_url>`。

### 3.2 窗口层级与全屏穿透
- 窗口基类采用 `NSPanel`，启用 `.titled` + `.fullSizeContentView` + `titleVisibility = .hidden`（保留系统级阴影与圆角裁切）。
- 空间行为配置：`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]` —— 在全屏终端或 IDE 中点击链接时，**直接在当前全屏画面正上方弹出，严禁触发 macOS 桌面空间横滑切换**。
- 默认尺寸：`960pt × 720pt` 居中偏上显示，支持拖拽边缘调大小并自动记忆上次尺寸。

### 3.3 无痕沙盒与彻底销毁
- 使用 `WKWebsiteDataStore.nonPersistent()` 纯内存无痕存储池，与常驻工具登录态物理隔离。
- 触发关闭时：立即停止加载、移除脚本 Handler、销毁 `WKWebView` 引用并释放底层 `WebContent` 进程，随后调用 `NSApp.hide(nil)` 或归还焦点给唤起前的前台应用。

### 3.4 快捷键与交互矩阵
| 快捷键 / 动作 | 行为定义 |
| :--- | :--- |
| `Esc` 或 `⌘W` | **阅后即焚**：立即销毁当前预览窗，无缝归还键盘焦点至原活跃应用 |
| 点击窗口外部（可选开关） | `dismissOnResignKey = true` 时，鼠标点回背后编辑器自动销毁预览窗 |
| `⌘O` 或 `⌘Return` | **一键晋升（Promote）**：取当前重定向后的最终 URL 抛给 `Zen Browser` 打开，同时立即自毁当前预览窗 |
| `⌘⇧C` | 复制清洗后的当前页面干净 URL，并在顶栏闪烁电弧青 `Copied` 轻提示 |
| `⌘[` / `⌘]` / `⌘R` | 页面后退、前进、刷新 |
| `⌘F` | 呼出右上角轻量页内查找条 |
| 页内普通点击 `target="_blank"` | 拦截新窗请求，在当前预览窗内原地跳转（保留前进后退栈） |
| 页内 `⌘ + 左键点击` 链接 | 直接将该链接投递给后台 `Zen Browser` 打开，不打断当前阅读 |

---

## 4. 核心模块二：常驻工具抽屉（Mode B — Keep-Alive Panel）

### 4.1 窗口形态与全局呼出
- 由全局快捷键（默认 `⌥Space` 呼出上次激活工具，支持 `⌥1` ～ `⌥6` 直达指定槽位）随时唤醒或收起。
- 贴屏幕右侧（可配置左侧）垂直居中悬浮，含一条 `44pt` 宽的毛玻璃侧边图标窄轨 + 主网页视口。
- **单工具独立宽度记忆**：每个工具可单独拖拽并保存宽度（例如 IM 保持 `420pt` 紧凑列，邮箱保持 `580pt` 宽屏列），切换工具时窗口边缘平滑过渡。
- 同样挂载 `.canJoinAllSpaces` 与 `.fullScreenAuxiliary`，支持在任意全屏应用上方即呼即走。

### 4.2 四重“真保活”机制（Zero-Reload Architecture）
1. **破除系统 App Nap**：应用启动时持有 `ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Glint Keep-Alive WebViews")`，防止后台隐藏期间 WebSocket 心跳与定时器被 macOS 冻结，同时不影响合盖系统睡眠。
2. **视图树驻留（禁止拆装视图）**：所有常驻工具的 `WKWebView` 同时挂载于同一个宿主 `NSView` 容器中，切换工具仅切换 `webView.isHidden` 布尔值，严禁调用 `removeFromSuperview()`，确保 GPU 渲染纹理不丢失，实现 **0ms 无白屏瞬切**。
3. **收起仅隐藏（Hide-Only）**：按 `Esc`、再次按下全局呼出热键或失焦自动收起时，仅执行 `panel.orderOut(nil)`，严禁释放实例。
4. **极端内存回收自愈**：实现 `WKNavigationDelegate.webViewWebContentProcessDidTerminate(_:)`，若遇系统极端内存压力强杀子进程，自动静默触发 `reload()` 恢复连接。

### 4.3 存储池与多账号支持
- 基于 macOS 14+ 原生 `WKWebsiteDataStore(forIdentifier: UUID)`：
  - 默认所有常驻工具共享同一个固定 `sharedStoreUUID`（持久保存登录态，支持同体系 SSO 互通）。
  - 若配置文件中某工具指定了独立的 `profileUUID`，则为其分配专属持久化沙盒，原生支持同域名多账号共存。

### 4.4 未读角标与内外闭环路由
- **未读监听**：向常驻工具注入轻量 `WKUserScript`（`MutationObserver` 监听 `<title>` 变化），正则提取 `(N)` / `[N]` 数字或未读标记，实时更新侧边栏图标上的珊瑚红角标。
- **抽屉内外链点击分流**：
  - **普通点击外链**（非当前工具根域名） $\rightarrow$ 直接拉起自身的 **Mode A 瞬态预览窗**（如点击邮件内验证链接、群聊技术文章，看完按 `Esc` 即焚，全程不惊动主浏览器）。
  - **`⌘ + 点击` 外链**（或命中配置中的 `directToMainBrowserDomains` 内网白名单） $\rightarrow$ 直接移交 **Zen Browser** 打开。

---

## 5. 声明式配置文件结构（`~/.config/glint/config.json`）

```json
{
  "mainBrowserBundleId": "app.zen-browser.zen",
  "theme": {
    "primaryHex": "#2DD4BF",
    "keepAliveHex": "#F59E0B"
  },
  "peekWindow": {
    "defaultWidth": 960,
    "defaultHeight": 720,
    "dismissOnClickOutside": false,
    "stripTrackingParams": true
  },
  "drawerWindow": {
    "edge": "right",
    "toggleShortcut": "opt+space",
    "hideOnFocusLoss": true
  },
  "directToMainBrowserDomains": [
    "github.com",
    "linear.app"
  ],
  "tools": [
    {
      "id": "mail-primary",
      "name": "主力邮箱",
      "url": "[https://mail.google.com](https://mail.google.com)",
      "icon": "envelope.fill",
      "width": 580,
      "shortcut": "opt+1",
      "isolatedProfileUUID": null
    },
    {
      "id": "im-work",
      "name": "即时通讯",
      "url": "[https://web.telegram.org](https://web.telegram.org)",
      "icon": "paperplane.fill",
      "width": 420,
      "shortcut": "opt+2",
      "isolatedProfileUUID": null
    }
  ]
}
```

---

## 6. 分阶段开发与配置路线（Roadmap）

- [ ] **Phase 1 · 跑通最小瞬态闭环**：初始化 SwiftPM / Xcode 工程，配通 `Info.plist` 协议注册 + 无边框电弧青 `NSPanel` + `Esc` 销毁 + `⌘O` 移交 Zen Browser，接入 `Velja` 完成日常外链实测。
- [ ] **Phase 2 · 打磨瞬态体验**：补齐 URL 追踪参数清洗、`⌘⇧C` 净链复制、电弧青加载进度细线、窗口尺寸记忆与页内 `⌘F` 搜索。
- [ ] **Phase 3 · 接入常驻保活抽屉**：实现 `config.json` 解析与热监听、全局热键监听、`beginActivity` 四重保活池、侧栏图标轨与未读红点，打通“抽屉点外链弹 Mode A / `⌘` 点进 Zen”的最终闭环。