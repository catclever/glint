#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION=""
ARCH="$(uname -m)"
SIGN_IDENTITY="${GLINT_RELEASE_SIGN_IDENTITY:--}"
OUT_DIR="${PROJECT_ROOT}/dist"

usage() {
    cat <<EOF
Usage: $(basename "$0") [--version <semver>] [--out-dir <path>]

Builds Glint in Release mode and packages a clean public distribution into:
  - Glint-v<version>-macos-<arch>.zip
  - Glint-v<version>-macos-<arch>.dmg
  - SHA256SUMS.txt

Uses ad-hoc code signing ('-') by default so distributed builds run cleanly on
other Macs without relying on a local self-signed dev certificate. Override via
GLINT_RELEASE_SIGN_IDENTITY if signing with a Developer ID certificate.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="$2"
            shift 2
            ;;
        --out-dir)
            OUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            usage >&2
            exit 1
            ;;
    esac
done

cd "${PROJECT_ROOT}"

if [[ -z "${VERSION}" ]]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${PROJECT_ROOT}/Resources/Info.plist")"
fi

echo "==> Building Glint v${VERSION} (${ARCH}, release)..."
swift build --disable-sandbox -c release --product Glint
BIN_DIR="$(swift build --disable-sandbox -c release --show-bin-path)"
EXECUTABLE_SRC="${BIN_DIR}/Glint"

if [[ ! -f "${EXECUTABLE_SRC}" ]]; then
    echo "Error: Release binary not found at ${EXECUTABLE_SRC}" >&2
    exit 1
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/glint-release-XXXXXX")"
trap 'rm -rf "${STAGING_DIR}"' EXIT

APP_BUNDLE="${STAGING_DIR}/Glint.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Assembling ${APP_BUNDLE}..."
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${OUT_DIR}"
cp "${EXECUTABLE_SRC}" "${MACOS_DIR}/Glint"
chmod +x "${MACOS_DIR}/Glint"
strip -x "${MACOS_DIR}/Glint" 2>/dev/null || true

cp "${PROJECT_ROOT}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
if [[ -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_ROOT}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    echo "==> Ad-hoc signing Glint.app for public distribution..."
    codesign --force --deep --sign - "${APP_BUNDLE}"
else
    echo "==> Signing Glint.app with '${SIGN_IDENTITY}'..."
    codesign --force --deep --options runtime --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
fi

codesign --verify --deep --strict "${APP_BUNDLE}"

ARCHIVE_BASE="Glint-v${VERSION}-macos-${ARCH}"
ZIP_PATH="${OUT_DIR}/${ARCHIVE_BASE}.zip"
DMG_PATH="${OUT_DIR}/${ARCHIVE_BASE}.dmg"
DMG_ROOT="${STAGING_DIR}/dmg-root"

rm -f "${ZIP_PATH}" "${DMG_PATH}"

echo "==> Creating ZIP archive: ${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

echo "==> Creating DMG installer: ${DMG_PATH}"
mkdir -p "${DMG_ROOT}"
cp -R "${APP_BUNDLE}" "${DMG_ROOT}/Glint.app"
ln -s /Applications "${DMG_ROOT}/Applications"

hdiutil create \
    -volname "Glint v${VERSION}" \
    -srcfolder "${DMG_ROOT}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${DMG_PATH}"

echo "==> Generating SHA256SUMS.txt..."
(
    cd "${OUT_DIR}"
    shasum -a 256 "${ARCHIVE_BASE}.dmg" "${ARCHIVE_BASE}.zip" > SHA256SUMS.txt
)

echo "==> Release artifacts ready in ${OUT_DIR}:"
ls -lh "${DMG_PATH}" "${ZIP_PATH}" "${OUT_DIR}/SHA256SUMS.txt"
cat "${OUT_DIR}/SHA256SUMS.txt"
