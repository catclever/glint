# Building, Testing & Packaging Glint

> [README.md](README.md) &nbsp;·&nbsp; [README.zh-CN.md](README.zh-CN.md)

## Requirements

- macOS 14.0+ (Sonoma / Sequoia or newer)
- Swift 6 toolchain (Xcode 16+ recommended for running `XCTest` unit tests)

---

## 1. Build & Install from Source

```bash
git clone https://github.com/catclever/glint.git
cd glint

# Optional (recommended for local development):
# Create a persistent self-signed code-signing identity so macOS Accessibility
# permissions survive across local rebuilds
bash scripts/setup_codesign_cert.sh

# Build Release binary, assemble & sign Glint.app, install to /Applications,
# and refresh LaunchServices (so macOS & Velja recognize Glint)
bash scripts/build_app.sh --release --install
```

---

## 2. Run Unit Tests

```bash
swift test
```

> If `xcode-select` points to CommandLineTools rather than Xcode.app, specify `DEVELOPER_DIR`:
> ```bash
> DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
> ```

---

## 3. Package a Public Release (DMG + ZIP + SHA-256)

```bash
bash scripts/package_release.sh
```

This builds a clean Release binary, signs `Glint.app` with an ad-hoc signature (`-`) for public portability (overrideable via `GLINT_RELEASE_SIGN_IDENTITY`), and writes artifacts to `dist/`:

- `dist/Glint-v<version>-macos-<arch>.dmg`
- `dist/Glint-v<version>-macos-<arch>.zip`
- `dist/SHA256SUMS.txt`

---

## 4. Visual Design Tokens (Reference)

| Semantic Role | Token Name | Value | Usage |
| :--- | :--- | :--- | :--- |
| **Transient Peek** | **Ion Cyan** | `#2DD4BF` | Mode A `1pt` border glow (35% alpha), `1.5pt` progress bar, `"Copied"` & download toasts |
| **Keep-Alive / Auth** | **Pulse Amber** | `#F59E0B` | Mode B drawer accent border (38% alpha), active tool indicator, Mode A shared-login badge |
| **Alert / Error** | **Signal Coral** | `#EF4444` | Unread indicators & error feedback toasts |
| **Chrome Surface** | **Obsidian Glass** | `#0F172A` @ 78% + `.hudWindow` | `28pt` Mode A header & `44pt` Mode B rail backdrop |
| **Geometry** | Continuous Corners | `14pt` radius | Unified squircle framing across Mode A & Mode B |
