# Glint Play Manual · 完整操作与进阶配置手册

> 返回主页：[README.zh-CN.md](README.zh-CN.md) &nbsp;·&nbsp; English Version: [MANUAL.md](MANUAL.md)

---

## 1. 全量快捷键与手势

### Mode A · 瞬态预览窗

| 快捷键 / 手势 | 行为 |
| :--- | :--- |
| `Esc` / `⌘W` | 阅后即焚：立即销毁 WebView 并归还焦点至原活跃应用 |
| **触控板三指轻拍** | 快捷关闭：同上，销毁并归还焦点 |
| `⌘O` / `⌘Return` / 点击顶栏域名 | 一键晋升：用主力浏览器打开当前页面并自毁预览窗 |
| `⌥⌘O` / `Fn + 点击` 顶栏域名 | 唤起 Velja 浏览器选择器（未装 Velja 时降级为已装浏览器菜单），选中后自毁 |
| `⌘⇧C` | 复制清洗后的干净 URL（闪烁 `Copied` 提示） |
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

---

## 2. 系统级全局 `Fn + 点击` 抓链选择器（需配合 Velja）

本功能需要安装 **[Velja](https://sindresorhus.com/velja)**，开启 `globalLinkPicker.enabled`（默认开启）并授予 Glint macOS **辅助功能（Accessibility）** 权限：

- 在 macOS 任意应用（兼容 Chromium、Electron、Gecko 与原生应用）中按住 **`Fn` + 左键点击链接**，Glint 会通过 `CGEventTap` + `AXUIElement` 捕获链接并直接唤起 **Velja** 交互式浏览器选择器。
- 针对部分点击后异步跳转的应用，内置 **3 秒意图宽限期（`intentGraceSeconds`）**：只要点击后 3 秒内链接路由进入 Glint，仍会自动识别为「本次想选浏览器」并交由 Velja 处理。

---

## 3. Bitwarden（`rbw`）自动填充（`⌘⇧L`）

1. 安装并登录开源 Bitwarden CLI [`rbw`](https://github.com/doy/rbw)（`brew install rbw && rbw login`）。
2. 在 Mode A 或 Mode B 任意登录页按 **`⌘⇧L`**，Glint 会根据当前域名与中英文服务别名自动匹配凭据；命中单条直接填充，命中多条弹出选择器，兼容 React / Vue 及原生表单输入。

---

## 4. 完整配置文件参考（`~/.config/glint/config.json`）

> Mode B 重度依赖此配置文件定制你的工具分组、多账号隔离与休眠策略；Mode A 可零配置直接使用。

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

### 全量字段说明

| 配置项 | 类型 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `proxyUrl` | `String?` | `null` | 手动指定代理（如 `http://127.0.0.1:7890`、`socks5://...`），填 `"direct"` 或 `"none"` 强制直连；留 `null` 自动适配系统代理、TUN 模式或常见本地 Clash / Surge / v2ray 端口（`7898`/`7890`/`7897`/`6152`/`10808`）。 |
| `mainBrowserBundleId` | `String` | `"app.zen-browser.zen"` | 主力浏览器 Bundle ID（如 `"com.google.Chrome"`、`"company.thebrowser.Browser"`、`"com.apple.Safari"`）。 |
| `drawerEdge` | `"right" \| "left"` | `"right"` | Mode B 工具抽屉默认停靠边缘。 |
| `directToMainBrowserDomains` | `[String]` | `["github.com", "linear.app"]` | 外部点击命中这些域名时直接移交主力浏览器打开。 |
| `authenticatedDomains` | `[String]` | `[]` | 命中这些域名时，Mode A 预览窗自动启用共享登录态。 |
| `routeZenPinnedToMainBrowser` | `Bool` | `true` | 命中 Zen Browser 固定/Essentials 标签的链接自动直达 Zen Browser（独立于 `mainBrowserBundleId`）。 |
| `routeRegisteredToolsToModeB` | `Bool` | `true` | 命中 Mode B 已注册工具的链接自动切入对应工具打开（深链自动在子标签打开）。 |
| `globalLinkPicker` | `Object` | `enabled: true, modifier: "fn"` | 全局 `Fn + 点击` 抓链开关、修饰键、URL 清洗、启动辅助功能提示与 `intentGraceSeconds`（默认 `3.0` 秒）。 |
| `decks` | `[Deck]` | 默认邮箱分组 | 工具分组数组（`id`、`name`、SF Symbol `icon`、及 `tools` 列表；每个工具支持独立 `profile`、`pinned` 与 `hibernateAfterMinutes`）。 |

---

## 5. 命令行与自定义协议（`glint://`）

适合集成到 Raycast、Alfred、Hammerspoon 或自动化脚本：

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
