# Glint Play Manual · Complete Controls & Configuration Guide

> Back to Overview: [README.md](README.md) &nbsp;·&nbsp; 中文版：[MANUAL.zh-CN.md](MANUAL.zh-CN.md)

---

## 1. Complete Shortcuts & Trackpad Gestures

### Mode A · Transient Peek

| Shortcut / Gesture | Action |
| :--- | :--- |
| `Esc` / `⌘W` | Burn after reading — destroy WebView and restore focus to previous app |
| **Three-Finger Trackpad Tap** | Quick dismiss — same clean teardown & focus restoration |
| `⌘O` / `⌘Return` / Click Domain Pill | Promote current URL to main browser and self-destruct Peek |
| `⌥⌘O` / `Fn + Click` Domain Pill | Open Velja browser picker (or native installed-browser fallback menu) and self-destruct |
| `⌘⇧C` | Copy sanitized clean URL (flashes `"Copied"` badge) |
| `⌘⇧A` | Reload current page using Glint's shared persistent login store |
| `⌘⇧L` | Trigger Bitwarden (`rbw`) credential autofill |
| `⌘[` / `⌘]` / `⌘R` | Navigate Back / Forward / Reload |
| `⌘ + Click` link | Open link in main browser in the background |
| `Fn + Click` link | Open link in Velja browser picker without closing Peek |

### Mode B · Keep-Alive Tool Drawer

| Shortcut / Gesture | Action |
| :--- | :--- |
| Open `Glint.app` (Spotlight / Alfred / Raycast) | Summon Mode B drawer on the current Space |
| `⌘W` | Close active sub-tab; if on the main tool tab, hide the drawer (preserving state) |
| **Three-Finger Trackpad Tap** | Hide the drawer cleanly (preserving live sessions) |
| `⌘⇧L` | Trigger Bitwarden (`rbw`) credential autofill on the active tab |
| `⌘[` / `⌘]` / `⌘R` | Navigate Back / Forward / Reload active tab |
| `⌘ + Click` link | Open link in main browser |
| `Fn + Click` link | Open link in Velja browser picker |
| Right-click tool icon in rail | Pin/unpin, set hibernation timer (`5/15/30/60m` or never), switch isolated profile, reload, or hibernate now |

---

## 2. System-Wide `Fn + Click` Global Link Picker (Requires Velja)

Requires **[Velja](https://sindresorhus.com/velja)** installed, `globalLinkPicker.enabled` set to `true` (default), and macOS **Accessibility** permission granted to Glint:

- Hold **`Fn` + Left Click** on any link in Chromium, Electron, Gecko, or native macOS apps — Glint captures the link via `CGEventTap` + `AXUIElement` and hands it directly to **Velja's** interactive browser picker.
- For apps that perform asynchronous URL redirects before opening links, Glint maintains a configurable **3.0-second intent grace window (`intentGraceSeconds`)** so the arriving URL is still routed straight to Velja's picker.

---

## 3. Bitwarden (`rbw`) Native Autofill (`⌘⇧L`)

1. Install and sign in to [`rbw`](https://github.com/doy/rbw) (`brew install rbw && rbw login`).
2. Press **`⌘⇧L`** on any login page in Mode A or Mode B. Glint ranks vault entries by exact host, domain, and bilingual service aliases — filling single matches immediately or presenting a picker for multiple accounts, compatible with React, Vue, and standard DOM inputs.

---

## 4. Full Configuration Reference (`~/.config/glint/config.json`)

> Mode B is heavily config-driven for custom Decks, multi-account profiles, and hibernation rules; Mode A works out of the box without a config file.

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

### Configuration Fields

| Key | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `proxyUrl` | `String?` | `null` | Explicit proxy (`http://...`, `socks5://...`) or `"direct"` / `"none"` to force direct connections. Leave `null` for automatic System Proxy, TUN, or local Clash / Surge / v2ray port detection (`7898`, `7890`, `7897`, `6152`, `10808`). |
| `mainBrowserBundleId` | `String` | `"app.zen-browser.zen"` | Bundle ID of your primary browser (e.g. `"com.google.Chrome"`, `"company.thebrowser.Browser"`, `"com.apple.Safari"`). |
| `drawerEdge` | `"right" \| "left"` | `"right"` | Screen edge where Mode B anchors. |
| `directToMainBrowserDomains` | `[String]` | `["github.com", "linear.app"]` | Domains automatically forwarded to `mainBrowserBundleId`. |
| `authenticatedDomains` | `[String]` | `[]` | Domains that automatically open Mode A Peek using Glint's shared persistent login store. |
| `routeZenPinnedToMainBrowser` | `Bool` | `true` | Routes URLs matching Zen Browser Pinned / Essentials tabs directly to Zen Browser (independent of `mainBrowserBundleId`). |
| `routeRegisteredToolsToModeB` | `Bool` | `true` | Routes incoming URLs matching a configured Mode B tool directly into Mode B (spawning a sub-tab for deep links). |
| `globalLinkPicker` | `Object` | `enabled: true, modifier: "fn"` | Controls global `Fn + Click` capture, URL sanitization, Accessibility prompt, and `intentGraceSeconds` (default `3.0`). |
| `decks` | `[Deck]` | Default Mail Deck | Tool groups (`id`, `name`, SF Symbol `icon`, and `tools` array with `id`, `name`, `url`, `icon`, `profile`, `pinned`, `hibernateAfterMinutes`). |

---

## 5. CLI & Custom URL Scheme (`glint://`)

Ideal for Raycast, Alfred, Hammerspoon, or shell scripts:

```bash
# Open a URL in Mode A Peek (with automatic tracking-parameter stripping)
open "glint://peek?url=https%3A%2F%2Fexample.com%3Futm_source%3Dnewsletter"

# Force Mode A Peek even if the URL matches a Mode B tool or Zen pinned tab
open "glint://peek?url=https%3A%2F%2Fgithub.com&force=peek"

# Open a regular HTTP(S) URL directly with Glint (same path Velja uses)
open -a /Applications/Glint.app "https://example.com"

# Summon Mode B Keep-Alive Tool Drawer
open -a /Applications/Glint.app
```
