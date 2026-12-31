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

<p align="center"><sub><i>Dedicated to a kiddo who fiercely guards her flow state.</i></sub></p>

---

## Why Glint?

You use **Quick Look (Spacebar)**, right? Pop it open, take a glance, walk away — practically built for our 5-second attention spans.

Then someone drops a link — X, Notion, a shared Gemini chat... hey, we all live online. Hold on tight: macOS is about to yank you into a browser stuffed with fifty tabs, and two seconds later it takes over your entire screen. Oh, and before you `⌘Tab` back, don't forget to close that tab — or you'll be staring at it again next time...

Why can't we **Quick Look** web links too?

Meet **Glint**, a scout browser: pierces full-screen Spaces, previews in a flash, pure native lightweight (~1.8 MB), and sends pages to your main browser in one keystroke when they actually matter.
If you remember **Little Arc** — yes, like that, only smaller, faster, and lighter.

---

## Typical Scenarios

- **Glancing at a link on the fly**
  Click a link in a chat app without getting yanked to your main browser or tortured by some bloated built-in webview — pop it open on the spot, close it when done. That covers 90% of links right there.
- **Collecting everyday web tools**
  Webmail, AI chats, admin consoles — there are always a handful of sites you open constantly, so you never dare close their tabs until they shrink into unrecognizable slivers. Gather them neatly into Glint's quick side drawer: summon on demand, vanish when done.
- 👍🏻 Strongly recommended: **Pair with [Velja](https://sindresorhus.com/velja)**
  If global pop-ups feel too aggressive, use Velja's routing rules to send only specific apps to Glint. Better yet, Glint even upgrades Velja's Prompt picker (`Fn + Click`) across the system — best of both worlds.
- **If you also use Zen Browser**
  Glint automatically reads your Zen Browser Pinned & Essentials tabs and sends matching links straight back to Zen — zero manual rules needed. *(R.I.P. Arc)*

```mermaid
flowchart LR
    EXT["External Link Click\n(IM / Terminal / Notes / Velja)"] --> ROUTE["Glint Smart Router"]
    ROUTE -->|"Matches Mode B Tool"| MODEB["Mode B · Keep-Alive Tool Drawer"]
    ROUTE -->|"Zen Pinned / Direct Domains"| MAIN["Zen / Primary Browser"]
    ROUTE -->|"All Other Wild Links"| MODEA["Mode A · Transient Peek"]

    MODEB -->|"Click external link"| MODEA
    MODEA -->|"⌘O Promote"| MAIN
    MODEA -->|"Esc / 3-Finger Tap"| BURN["Burn After Reading · Restore Focus"]
```

---

## Features

- **Full-Screen Space Piercing & Background Stealth**: Borderless frosted `NSPanel` floats directly above any full-screen app with zero Space-switching animation; runs as `LSUIElement` with no Dock icon or `⌘Tab` noise.
- **Incognito Burn-After-Reading (Mode A)**: Ephemeral memory sandbox by default with automatic tracking-parameter stripping (`utm_*`, `spm`, `fbclid`, `igshid`, `gclid`, etc.); destroys the `WebContent` process and restores focus on dismiss.
- **Zero-Intrusion Hotkey**: Global `Esc` registers dynamically *only* while Peek is visible and unregisters immediately on dismiss — never hijacking Vim or terminal shortcuts.
- **On-Demand Shared Login & One-Key Promotion**: Switch an incognito preview into Glint's shared login store in place when a page requires auth, or promote it to your main browser in one keystroke.
- **Keep-Alive Tool Drawer & Smart Hibernation (Mode B)**: Accordion Decks, `44pt` frosted rail, dynamic per-tool sub-tabs, and real `window.opener`-preserving OAuth popups; pinned tools stay live for zero-white-flash switching while unpinned tools auto-hibernate after idle timeout to reclaim RAM without losing sessions.
- **Multi-Account Profile Isolation**: Powered by macOS 14+ `WKWebsiteDataStore(forIdentifier:)`, letting multiple accounts on the same domain run side by side in isolated sandboxes.
- **Smart Link Routing**: Built-in incoming router recognizing registered Mode B tools, Zen Browser Pinned / Essentials tabs, and custom direct domains, sending all other wild links to Mode A Peek.
- **Power-User & Network Ecosystem Ready**: Live host Safari UA detection (no outdated-browser blocks), built-in Bitwarden (`rbw`) password autofill, and automatic local proxy / TUN mode adaptation.
- **Pure Native, Zero Electron**: Built with Swift 6 + AppKit + system `WKWebView` (~1.8 MB Release ZIP).

---

## Installation

### 1. Download Pre-built Release (macOS 14.0+ · Apple Silicon)

1. Download **`Glint-v0.1.0-macos-arm64.dmg`** (or `.zip`) from [Releases](https://github.com/catclever/glint/releases) and drag `Glint.app` into `/Applications`.
2. If macOS Gatekeeper blocks the first launch, clear the quarantine attribute once in Terminal:
   ```bash
   xattr -cr /Applications/Glint.app
   open -a /Applications/Glint.app
   ```

> Want to build from source, set up a local codesign identity, run unit tests, or package a Release? See **[BUILDING.md](BUILDING.md)**.

### 2. Recommended Setup: Configure Velja

1. Install [Velja](https://sindresorhus.com/velja) and set it as your macOS default web browser.
2. In **Velja → Settings → General**, set **Default Browser** to **Glint** so unmatched external links open in Glint by default.
3. *(Optional)* Add app- or domain-specific overrides under **Velja → Settings → Rules**, or hold `Fn + Click` on any link anytime to summon Velja's browser picker on demand.

---

## Core Controls

### Essential Everyday Actions

| Action | Shortcut / Gesture | Behavior |
| :--- | :--- | :--- |
| **Close / Hide Window** | `⌘W` or **3-Finger Trackpad Tap** | Mode A destroys Peek & restores focus; Mode B closes active sub-tab first, then hides drawer |
| **Burn After Reading (Mode A)** | `Esc` | Instantly dismiss Peek & restore focus |
| **Promote to Main Browser** | `⌘O` / `⌘Return` / Click Domain Pill | Open current URL in main browser & self-destruct Peek |
| **Switch to Shared Login** | `⌘⇧A` | Reload current page in Glint's shared login store |
| **Copy Clean URL** | `⌘⇧C` | Copy tracking-parameter-stripped URL |
| **Summon Tool Drawer (Mode B)** | Open `Glint.app` | Summon drawer over current Space via Spotlight / Alfred / Raycast |

### Configuration Note (Mode B Is Config-Driven)

- **Mode A** works completely out of the box with zero configuration.
- **Mode B relies heavily on `~/.config/glint/config.json`**: out of the box it only ships with a starter Mail deck. To tailor your own Decks, isolated multi-account profiles, hibernation timers, primary browser, and routing rules, create `~/.config/glint/config.json`:

```json
{
  "mainBrowserBundleId": "app.zen-browser.zen",
  "drawerEdge": "right",
  "directToMainBrowserDomains": ["github.com", "linear.app"],
  "decks": [
    {
      "id": "mail",
      "name": "Mail",
      "icon": "envelope.fill",
      "tools": [
        { "id": "gmail", "name": "Gmail", "url": "https://mail.google.com", "pinned": true, "hibernateAfterMinutes": 0 }
      ]
    }
  ]
}
```

> 📖 Ready for the full power-user guide — complete shortcut tables, system-wide `Fn + Click` Velja link picker, Bitwarden (`rbw`) `⌘⇧L` autofill, full `config.json` reference, and `glint://` CLI — see **[Play Manual (MANUAL.md)](MANUAL.md)**.

---

## Project Structure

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

## Companion Ecosystem

Built on the exact same *"invisible, Space-piercing, lightweight native"* philosophy for local files: **[Qled](https://github.com/catclever/qled)** — an editable Quick Look HUD for `.md` & `.json` with zero AST format rewriting.

- **Real workflow synergy**: Inspect and safely edit Glint's config with guarded JSON validation:
  ```bash
  open "qled://open?path=~/.config/glint/config.json"
  ```

---

## License

Copyright © 2026 Kael.Cai.

Licensed under the **[MIT-NC License (No Claude · Non-Commercial)](LICENSE)**:
- **No Claude / No Anthropic**: Use, ingestion, training, evaluation, or processing by Anthropic or any Claude-family model, agent, or service is strictly prohibited without prior written permission.
- **Non-Commercial Only**: Free for personal, educational, academic, and non-commercial open-source use; contact the author for commercial licensing.
