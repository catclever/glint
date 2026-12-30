<p align="center">
  <img src="Resources/AppIcon.png" alt="Glint App Icon" width="104" height="104" />
</p>

<h1 align="center">Glint</h1>

<p align="center">
  <strong>Quick Look for URL page</strong>
</p>

<p align="center">
  A razor-fast, native macOS transient peek browser &amp; keep-alive web tool drawer built purely with Swift 6, AppKit, and WebKit — zero Electron.
</p>

<p align="center">
  <a href="README.md"><strong>English</strong></a> &nbsp;·&nbsp;
  <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-0F172A?style=flat-square&logo=apple&logoColor=2DD4BF" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-6.0-0F172A?style=flat-square&logo=swift&logoColor=F59E0B" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Stack-AppKit%20%2B%20WKWebView-0F172A?style=flat-square&color=2DD4BF" alt="AppKit + WKWebView" />
  <img src="https://img.shields.io/badge/Release-v0.1.0-0F172A?style=flat-square&color=F59E0B" alt="Release v0.1.0" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT--NC%20(No%20Claude%20%C2%B7%20Non--Commercial)-0F172A?style=flat-square&color=EF4444" alt="MIT-NC License (No Claude · Non-Commercial)" /></a>
</p>

---

## Why Glint?

macOS gave us **Quick Look (`Space`)** to glance at local files without ever opening a heavy editor. Yet clicking a single link in Slack, Feishu, WeChat, Terminal, or your notes still yanks you out of your full-screen Space, wakes a heavyweight multi-gigabyte browser with dozens of tabs, leaves junk history behind, and shatters your flow.

**Glint brings Quick Look to the web** — and pairs it with a lightweight, zero-friction **Keep-Alive Tool Drawer** for the everyday web apps (webmail, AI consoles, team chats) you glance at 50 times a day.

- **Stay in flow**: Floats directly above full-screen apps and every macOS Space — zero horizontal Space-switching whiplash.
- **Zero Dock / `⌘Tab` clutter**: Runs as a pure `LSUIElement` accessory app with native AppKit + `WKWebView` footprint.
- **Two modes, one closed loop**: Ephemeral **Mode A (Peek)** for wild links + persistent **Mode B (Tool Drawer)** for daily web tools, connected seamlessly with your main browser (e.g. Zen Browser / Chrome / Safari) and [Velja](https://sindresorhus.com/velja).

---

## Design Philosophy

Glint is built around a single macOS desktop interaction paradigm:

> **Invisible in the background · Piercing full-screen Spaces · Native micro-shell · 0ms responsiveness · Vanish on exit · Never encroaching on your primary apps.**

Four core pillars guide every product and engineering decision:

### 1. Zero Flow Interruption & Space Piercing
You should never be yanked out of a full-screen IDE, terminal, or writing environment—and forced to watch macOS slide across Spaces to wake an 80-tab browser—just to satisfy a 10-second micro-intent.
- Glint runs with `LSUIElement = true` (no Dock icon, zero `⌘Tab` clutter) and renders inside a borderless frosted `NSPanel` configured with `.canJoinAllSpaces`, `.fullScreenAuxiliary`, and `.transient`, floating directly over whatever full-screen Space you are currently focused on.

### 2. A Restrained Buffer Layer, Not a Replacement
Good tools know their boundaries. Glint is **not** trying to replace your primary workspace browser (such as Zen Browser or Chrome); it acts as a disciplined **frontline filter and HUD buffer layer** sitting *in front of* it:
- **Clean triage**: Ephemeral, throwaway browsing stays in **Mode A** and burns after reading so your main browser never accumulates one-off history clutter. Only pages worth deep reading or long-term work are explicitly promoted via **`⌘O`**.
- **Minimal OS intrusion**: Even the global `Esc` hotkey is registered dynamically *only* while the Mode A panel is visible on screen and immediately unregistered upon dismissal — never stealing `Esc` from Vim, terminals, or IDEs.

### 3. 0ms Responsiveness & "Summon at Will, Vanish on Exit" Lifecycle
High-frequency micro-interactions break down the moment you wait for a cold launch or have to clean up leftover tabs afterward. Glint splits lifecycle management across two modes tailored to the real nature of web content:
- **Mode A (Ephemeral Peek)**: Instant arrival with automatic tracking-parameter stripping; pressing `Esc`, `⌘W`, or performing a **Three-Finger Trackpad Tap** immediately tears down the `WKWebView` & `WebContent` process for privacy and memory hygiene while restoring keyboard focus seamlessly to the calling app.
- **Mode B (Keep-Alive Tool Drawer)**: Keeps your daily web tools ready for zero-white-flash switching, balanced by configurable idle memory hibernation, dynamic App Nap control, and per-tool multi-account isolation.

### 4. Native Micro-Shell + System WebKit (Anti-Electron Craft)
A lightweight desktop utility should never impose a 150 MB Electron runtime or hundreds of megabytes of idle RAM tax. Glint ships at **~1.8 MB (ZIP) / ~2.1 MB (DMG)**:
- **Native Swift 6 + AppKit skeleton** owns everything macOS-sensitive: window geometry, full-screen Space piercing, `.hudWindow` vibrancy, trackpad gestures, and focus restoration.
- **System `WKWebView`** handles modern web rendering with zero bundled browser engine bloat.

---

## Feature Overview

```mermaid
flowchart LR
    EXT["External Link Click\n(IM / Terminal / Notes / Velja)"] --> ROUTE["Glint Smart Router\n(URL Sanitizer + 4-Tier Policy)"]
    ROUTE -->|"Matches Mode B Tool"| MODEB["Mode B · Keep-Alive Tool Drawer\nDecks · Sub-Tabs · Profiles · Hibernation"]
    ROUTE -->|"Matches Zen Pinned / Essentials"| ZEN["Zen Browser\n(Direct Handoff)"]
    ROUTE -->|"Matches directToMainBrowserDomains"| MAIN["Primary Browser\n(mainBrowserBundleId)"]
    ROUTE -->|"Default (All Other Links)"| MODEA["Mode A · Transient Peek\nQuick Look for URL page"]

    MODEB -->|"Click external link"| MODEA
    MODEA -->|"⌘O / Click domain"| MAIN
    MODEA -->|"⌥⌘O / Fn+Click"| VELJA["Velja Browser Picker"]
    MODEA -->|"Esc / ⌘W / 3-Finger Tap"| BURN["Destroy WebView & Restore Focus"]
```

### 1. Mode A · Transient Peek Window (`Quick Look for URL page`)

Built for the 80% of links you only need to check for 10 seconds:

- **Full-Screen Space Piercing**: Uses `NSPanel` with `.canJoinAllSpaces` and `.fullScreenAuxiliary` so links clicked inside full-screen IDEs, terminals, or documents float right on top without switching macOS Spaces.
- **Incognito by Default, Shared Login on Demand**: Starts in an ephemeral `WKWebsiteDataStore.nonPersistent()` sandbox so throwaway links never pollute cookies or history. Press **`⌘⇧A`** anytime to reload the page in Glint's shared persistent login store (with a Pulse Amber badge), or configure `authenticatedDomains` for automatic login-state reuse.
- **Burn After Reading**: Press **`Esc`** (dynamic global Carbon hotkey while visible), **`⌘W`**, or perform a **Three-Finger Trackpad Tap** to immediately tear down the `WKWebView` & `WebContent` process and return keyboard focus to the exact app you came from.
- **One-Key Promotion & Browser Handoff**:
  - **`⌘O` / `⌘Return`** (or click the centered domain pill): Promote the final redirected URL to your main browser and self-destruct the Peek panel.
  - **`⌥⌘O` / `Fn + Click`** on the domain pill: Launch Velja's interactive browser picker (or a native installed-browser fallback menu) and self-destruct on selection.
  - **`⌘ + Click`** any in-page link: Open in your main browser in the background without leaving Peek.
  - **`Fn + Click`** any in-page link: Open Velja's browser picker while keeping Peek open.
- **Clean URLs by Default**: Automatically strips tracking query parameters (`utm_*`, `spm`, `fbclid`, `igshid`, `gclid`, `mc_cid`, `mc_eid`) on arrival and when copying with **`⌘⇧C`** (confirmed by an Ion Cyan `"Copied"` capsule).
- **Minimal Chrome & Remembered Geometry**: A `28pt` frosted Obsidian Glass title bar with lock indicator, clean host display, full-URL hover tooltip, `1.5pt` Ion Cyan progress bar, and persisted window size (`800×540` default, anchored toward the upper-right for quick glances).

### 2. Mode B · Keep-Alive Tool Drawer & Decks

Launch Glint directly (via Spotlight, Alfred, Raycast, or `open -a Glint`) to summon a floating desktop-landscape tool drawer (`1080×820` default, resizable and frame-remembered, dockable to the right or left edge):

- **Accordion Decks & `44pt` Frosted Rail**: Organize web tools into collapsible categories (e.g., Mail, AI, Ops, Docs) with zero-white-flash switching.
- **Dynamic Sub-Tabs & Native OAuth Popups**: Same-service deep links and `target="_blank"` navigations open cleanly in per-tool secondary sub-tabs (`⌘W` closes the active sub-tab first, then hides the drawer). Real OAuth/SSO popups (`OAuthPopupController`) preserve `window.opener` so Google, GitHub, WeChat, and Feishu sign-in flows complete reliably.
- **Smart Hibernation & App Nap Control**:
  - Unpinned background tools automatically hibernate after a configurable idle interval (`5 / 15 / 30 / 60 min`, adjustable per tool via right-click menu or `config.json`), releasing WebView RAM while keeping `WKWebsiteDataStore` cookies and last URL intact.
  - Pinning a tool (`pinned: true` or `hibernateAfterMinutes: 0`) keeps it live continuously with `ProcessInfo.beginActivity` App Nap suppression — automatically releasing App Nap once all active tools hibernate.
- **Multi-Account Profile Isolation**: Backed by macOS 14+ `WKWebsiteDataStore(forIdentifier:)` deterministic UUIDs. Share a single SSO profile across tools by default, or assign named isolated profiles (`"work"`, `"personal"`, etc.) in config or via the tool context menu to run multiple accounts side by side.
- **Self-Contained Link Loop**: Clicking external links inside a Mode B tool opens them in Mode A Peek instead of pulling you away to a full browser, while first-party companion CDNs and known SSO hosts stay seamlessly inside the tool's authenticated session.

### 3. System-Wide Smart Routing & Power-User Integrations

- **4-Tier Intelligent Incoming URL Router**:
  1. **Registered Mode B Tools** (`routeRegisteredToolsToModeB`): Opens matching service URLs directly inside the corresponding Mode B tool (automatically spawning a sub-tab for deep links).
  2. **Zen Browser Pinned & Essentials Awareness** (`routeZenPinnedToMainBrowser`): Reads Zen Browser's LZ4-compressed session store (`ZenPinnedStore`) and routes pinned/Essential tab URLs straight to Zen Browser — independent of your `mainBrowserBundleId` setting.
  3. **Direct Main-Browser Whitelist** (`directToMainBrowserDomains`): Hands off heavy workspace domains (default `github.com`, `linear.app`) straight to your primary browser.
  4. **Mode A Peek Fallback**: Everything else opens instantaneously in Mode A Peek. (Use `glint://peek?url=...&force=peek` to force Mode A anytime.)
- **Global `Fn + Click` Link Picker**: System-wide `CGEventTap` + Accessibility (`AXUIElement`) link detector supporting Chromium, Electron, Gecko, and native macOS apps, with a configurable `3.0s` intent grace window for apps that perform asynchronous URL redirection before handing off to Velja.
- **Bitwarden (`rbw`) Autofill (`⌘⇧L`)**: Works in both Mode A and Mode B with host/domain ranking, bilingual service aliases, interactive picker for multiple credentials, and native React/Vue/DOM input injection.
- **Native Downloads, File Uploads & Live Safari UA**: Full `WKDownload` attachment handling (with toast notifications and safe filename deduplication), native `NSOpenPanel` file uploads, and automatic host Safari version detection so strict web apps never reject the WebView.
- **Zero-Config Local Proxy & TUN Adaptation**: Honors `proxyUrl` in `config.json`, filters out internal IDE RPC proxy env vars, auto-probes common local Clash / Surge / v2ray ports (`7898`, `7890`, `7897`, `6152`, `10808`) when System Proxy is off, clears stale proxies cleanly under TUN mode, and disables redundant SafeBrowsing XPC latency.

---

## Design Language

Glint uses a borderless frosted-glass aesthetic where subtle accent lighting communicates window lifecycle at a glance:

| Semantic Role | Token Name | Value | Usage |
| :--- | :--- | :--- | :--- |
| **Transient Peek** | **Ion Cyan** | `#2DD4BF` | Mode A `1pt` border glow (35% alpha), `1.5pt` progress bar, `"Copied"` & download toasts |
| **Keep-Alive / Auth** | **Pulse Amber** | `#F59E0B` | Mode B drawer accent border (38% alpha), active tool indicator, Mode A shared-login badge |
| **Alert / Error** | **Signal Coral** | `#EF4444` | Unread indicators & error feedback toasts |
| **Chrome Surface** | **Obsidian Glass** | `#0F172A` @ 78% + `.hudWindow` | `28pt` Mode A header & `44pt` Mode B rail backdrop |
| **Geometry** | Continuous Corners | `14pt` radius | Unified smooth squircle framing across Mode A & Mode B |

---

## Installation

### Requirements

- **macOS 14.0+** (Sonoma / Sequoia or newer)
- **Apple Silicon (`arm64`)** for pre-built Release binaries (Intel Macs can build from source with Swift 6)
- Optional companions:
  - [Velja](https://sindresorhus.com/velja) — recommended for global default-browser routing into Glint and `Fn + Click` interactive browser picking
  - [`rbw`](https://github.com/doy/rbw) — optional Bitwarden CLI for `⌘⇧L` autofill

### Option 1: Download Pre-built Release (Recommended)

1. Download **`Glint-v0.1.0-macos-arm64.dmg`** (or `.zip`) from the [Releases](https://github.com/catclever/glint/releases) page.
2. Drag **`Glint.app`** into **`/Applications`**.
3. **First-launch Gatekeeper note (Ad-hoc signed open-source build)**:
   Because this indie release is ad-hoc signed rather than Apple Developer notarized, macOS may show *"Glint cannot be opened"* or *"is damaged"* on first launch. Clear the download quarantine attribute once:
   ```bash
   xattr -cr /Applications/Glint.app
   open -a /Applications/Glint.app
   ```

### Option 2: Build from Source (Swift 6)

```bash
git clone https://github.com/catclever/glint.git
cd glint

# Optional (recommended for developers): create a local self-signed codesign identity
# so macOS Accessibility permissions persist across rebuilds
bash scripts/setup_codesign_cert.sh

# Build Release binary, assemble & sign Glint.app, install to /Applications, and register with LaunchServices
bash scripts/build_app.sh --release --install
```

### Pairing with Velja (30-Second Setup)

Glint declares both `http`/`https` (`CFBundleURLTypes`) and `public.html` (`CFBundleDocumentTypes`) in `Info.plist`, so macOS and Velja automatically recognize Glint as a browser:

1. Set **Velja** as your macOS default web browser.
2. In **Velja → Settings → General**, set **Default Browser** to **Glint**.
3. (Optional) Configure Velja rules for specific apps or domains if you want them to bypass Glint altogether.
4. Click any link in Slack, Terminal, or Notes — Glint pops up instantly on your current Space!

---

## Keyboard Shortcuts & Trackpad Gestures

### Mode A · Transient Peek

| Shortcut / Gesture | Action |
| :--- | :--- |
| `Esc` / `⌘W` | Burn after reading — destroy WebView and restore focus to previous app |
| **Three-Finger Trackpad Tap** | Quick dismiss — same clean teardown & focus restoration |
| `⌘O` / `⌘Return` / Click Domain Pill | Promote current URL to main browser and self-destruct Peek |
| `⌥⌘O` / `Fn + Click` Domain Pill | Open Velja browser picker (or native browser menu) and self-destruct |
| `⌘⇧C` | Copy sanitized clean URL (flashes Ion Cyan `"Copied"`) |
| `⌘⇧A` | Reload current page using Glint's shared persistent login store |
| `⌘⇧L` | Trigger Bitwarden (`rbw`) credential autofill |
| `⌘[` / `⌘]` / `⌘R` | Navigate Back / Forward / Reload |
| `⌘ + Click` link | Open link in main browser in the background |
| `Fn + Click` link | Open link in Velja browser picker without closing Peek |

### Mode B · Keep-Alive Tool Drawer

| Shortcut / Gesture | Action |
| :--- | :--- |
| Launch `Glint.app` (Spotlight / Alfred / Raycast) | Summon Mode B drawer on the current Space |
| `⌘W` | Close active sub-tab; if on the main tool tab, hide the drawer (preserving state) |
| **Three-Finger Trackpad Tap** | Hide the drawer cleanly (preserving live sessions) |
| `⌘⇧L` | Trigger Bitwarden (`rbw`) credential autofill on the active tab |
| `⌘[` / `⌘]` / `⌘R` | Navigate Back / Forward / Reload active tab |
| `⌘ + Click` link | Open link in main browser |
| `Fn + Click` link | Open link in Velja browser picker |
| Right-click tool icon in rail | Pin/unpin, set hibernation timer (`5/15/30/60m` or never), switch isolated profile, reload, or hibernate now |

### System-Wide

| Gesture | Action |
| :--- | :--- |
| `Fn + Left Click` (anywhere on macOS) | Capture link via Accessibility API (or 3s intent grace window) and open Velja browser picker |

---

## Configuration (`~/.config/glint/config.json`)

Glint works out of the box with sensible defaults and automatically loads `~/.config/glint/config.json` (falling back safely if missing or partially malformed):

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
      "name": "Mail",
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
          "name": "Work Mail",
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
      "name": "AI & Tools",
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

### Key Configuration Fields

| Key | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `proxyUrl` | `String?` | `null` | Optional explicit proxy (`http://...`, `socks5://...`) or `"direct"` / `"none"` to force direct connections. Leave `null` for automatic System Proxy / TUN / local port detection. |
| `mainBrowserBundleId` | `String` | `"app.zen-browser.zen"` | Bundle ID of your primary browser for `⌘O` promotion and `directToMainBrowserDomains` handoffs (e.g., `"com.google.Chrome"`, `"company.thebrowser.Browser"`, `"com.apple.Safari"`). |
| `drawerEdge` | `"right" \| "left"` | `"right"` | Screen edge where Mode B anchors. |
| `directToMainBrowserDomains` | `[String]` | `["github.com", "linear.app"]` | Domains automatically forwarded to `mainBrowserBundleId`. |
| `authenticatedDomains` | `[String]` | `[]` | Domains that automatically open Mode A Peek using Glint's shared persistent login store. |
| `routeZenPinnedToMainBrowser` | `Bool` | `true` | Routes URLs matching Zen Browser Pinned / Essentials tabs directly to Zen Browser. |
| `routeRegisteredToolsToModeB` | `Bool` | `true` | Routes incoming URLs matching a configured Mode B tool directly into Mode B. |
| `globalLinkPicker` | `Object` | `enabled: true, modifier: "fn"` | Controls global `Fn + Click` capture, URL sanitization, Accessibility prompt, and `intentGraceSeconds` (default `3.0`). |
| `decks` | `[Deck]` | Default Mail Deck | Tool groups (`id`, `name`, `icon` SF Symbol, `tools` array with `id`, `name`, `url`, `icon`, `profile`, `pinned`, `hibernateAfterMinutes`). |

---

## CLI & Custom URL Scheme

Glint registers the `glint://` URL scheme and also accepts CLI URL arguments for scripts, Raycast, Alfred, or Hammerspoon workflows:

```bash
# Open a URL in Mode A Peek (with automatic tracking-parameter stripping)
open "glint://peek?url=https%3A%2F%2Fexample.com%3Futm_source%3Dnewsletter"

# Force Mode A Peek even if the URL matches a Mode B tool or Zen pinned tab
open "glint://peek?url=https%3A%2F%2Fgithub.com&force=peek"

# Open a regular HTTP(S) URL directly with Glint (same path Velja uses)
open -a /Applications/Glint.app "https://example.com"

# Launch Mode B Keep-Alive Tool Drawer
open -a /Applications/Glint.app
```

---

## Architecture & Development

Glint separates pure, testable policy logic (`GlintCore`) from AppKit / WebKit UI orchestration (`Glint`), built with **Swift 6 strict concurrency** (`@MainActor` UI isolation + `Sendable` core models):

```text
glint/
├── Package.swift                  # SwiftPM manifest (macOS 14+, Swift 6)
├── Resources/
│   ├── Info.plist                 # http/https + glint:// + public.html declarations
│   ├── AppIcon.icns               # Native macOS app icon bundle
│   └── AppIcon.png                # README visual asset
├── Sources/
│   ├── GlintCore/                 # Pure Sendable policies, models & parsers
│   │   ├── URLRouter.swift                  # URL scheme routing & tracking-param sanitizer
│   │   ├── IncomingURLRoutingPolicy.swift   # 4-tier smart incoming URL router
│   │   ├── DrawerLinkPolicy.swift           # Mode B in-place / sub-tab / OAuth / Peek policy
│   │   ├── GlintConfig.swift                # Config decoding, profiles & runtime overrides
│   │   ├── BrowserHandoff.swift             # Main browser & Velja handoff + anti-recursion
│   │   ├── ZenPinnedStore.swift             # Zen Browser LZ4 session store reader
│   │   ├── HibernationPolicy.swift          # Background WebView memory eviction & App Nap policy
│   │   ├── GlobalLinkPickerPolicy.swift     # AX role/bundle rules & intent grace window
│   │   ├── BitwardenModels.swift            # rbw parser, domain matcher & JS autofill builder
│   │   ├── DownloadPolicy.swift             # WKDownload heuristics & filename sanitization
│   │   ├── ThreeFingerTapDetector.swift     # Pure trackpad gesture state machine
│   │   ├── ProxySettings.swift              # Local proxy / TUN detection & exclusion rules
│   │   └── GlintTheme.swift                 # Design tokens, frame geometry & live Safari UA
│   └── Glint/                     # AppKit + WebKit macOS GUI layer
│       ├── GlintApp.swift                   # NSApplicationDelegate & AppleEvent router
│       ├── PeekPanel.swift / PeekHeaderView.swift / PeekWindowController.swift
│       ├── ToolWindowPanel.swift / ToolRailView.swift / ToolSubTabBarView.swift / ToolWindowController.swift
│       ├── OAuthPopupController.swift       # Real window.opener-preserving SSO popups
│       ├── GlobalLinkPickerMonitor.swift    # CGEventTap + AXUIElement global link capture
│       ├── EscapeHotKeyMonitor.swift        # Dynamic Carbon Esc hotkey
│       ├── TrackpadPinchMonitor.swift       # Indirect touch bridge for 3-finger tap
│       ├── BitwardenService.swift           # rbw CLI runner & autofill picker
│       └── DownloadManager.swift            # WKDownload & NSOpenPanel coordinator
├── Tests/GlintTests/              # Comprehensive XCTest suite covering GlintCore
└── scripts/
    ├── build_app.sh               # Local build, codesign & /Applications installer
    ├── setup_codesign_cert.sh     # One-time local self-signed codesign cert helper
    └── package_release.sh         # Reproducible Release DMG + ZIP + SHA256 packager
```

### Running Tests & Packaging a Release

```bash
# Run unit tests
swift test

# Package a clean ad-hoc signed Release DMG & ZIP in dist/
bash scripts/package_release.sh
```

---

## Companion Ecosystem · Same Philosophy, Two Dimensions

Glint is part of a personal macOS native HUD workflow exploring how the same **"invisible, Space-piercing, 0ms micro-shell"** philosophy applies across both **external web streams** and **local files**:

| Dimension | **Glint** (Web & Tool Streams) | [**Qled**](https://github.com/catclever/qled) (*Companion · Local `.md` / `.json`*) |
| :--- | :--- | :--- |
| **Role** | **Quick Look for URL page** + Keep-Alive Web Tool Drawer | **Editable Quick Look** HUD for Markdown & JSON (zero AST format rewrite) |
| **Exit Semantics** | **Consume & vanish / Promote**: Burn after reading in Mode A, or `⌘O` promote to main browser | **Guarded atomic save**: Validate & write atomically on `Esc`/blur (blocks invalid JSON with red shake alert) |
| **Lifecycle** | **Dual-mode split**: Ephemeral destruction in Mode A (privacy & RAM) + multi-instance keep-alive & hibernation in Mode B | **Single pre-warmed instance**: Reuses a lightweight pre-warmed `WKWebView` for instant local editing |
| **System Topology** | **Routing hub**: Upstream Velja & global `Fn + Click` capture → downstream Mode A / Mode B / Zen Browser | **Terminal HUD node**: Handles `qled://` & file-open triggers without hijacking Finder defaults |

> **Workflow Synergy Example**: Inspect and safely edit Glint's own configuration file from anywhere using Qled's guarded JSON HUD:
> ```bash
> open "qled://open?path=~/.config/glint/config.json"
> ```
> Explore the companion repository: **[github.com/catclever/qled](https://github.com/catclever/qled)**

---

## License

Copyright © 2026 Kael.Cai.

Licensed under the **[MIT-NC License (No Claude · Non-Commercial)](LICENSE)**:
- **No Claude / No Anthropic**: Use, ingestion, training, evaluation, or processing by Anthropic or any Claude-family model/tool is strictly prohibited without prior written permission.
- **Non-Commercial Only**: Free to use, modify, and share for personal, educational, academic, and non-commercial open-source purposes. For commercial licensing inquiries, please open an issue or contact the author.
