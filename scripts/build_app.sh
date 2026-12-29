#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

BUILD_CONFIG="debug"
INSTALL_APP=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [--debug | --release] [--install]

Options:
  --debug     Build Glint in debug configuration (default)
  --release   Build Glint in release configuration
  --install   Copy build/Glint.app to /Applications/Glint.app and register with LaunchServices
  -h, --help  Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --release)
            BUILD_CONFIG="release"
            shift
            ;;
        --debug)
            BUILD_CONFIG="debug"
            shift
            ;;
        --install)
            INSTALL_APP=true
            shift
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

echo "==> Building Glint (${BUILD_CONFIG})..."
swift build -c "${BUILD_CONFIG}" --product Glint
BIN_DIR="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)"
EXECUTABLE_SRC="${BIN_DIR}/Glint"

if [[ ! -f "${EXECUTABLE_SRC}" ]]; then
    echo "Error: Compiled binary not found at ${EXECUTABLE_SRC}" >&2
    exit 1
fi

APP_BUNDLE="${PROJECT_ROOT}/build/Glint.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# [Bug Fix — Unconditional LaunchServices Registration & Stale Daemon Cleanup]
# 1. Problem Fixed: Previously `lsregister -f` only ran when `--install` was passed, so
#    `open -a build/Glint.app "https://..."` failed to recognize `build/Glint.app`'s
#    `CFBundleURLTypes` (`http`/`https`/`glint`); additionally, any stale background `LSUIElement`
#    `Glint` process from an earlier build remained alive and intercepted subsequent `open -a` calls.
# 2. Resolution Logic: Terminate any running `Glint` process before replacing the bundle, and ALWAYS
#    register `build/Glint.app` with `lsregister -f` right after `codesign` (as well as `/Applications/Glint.app`
#    when `--install` is specified).
# 3. Caveats for Subsequent Development: Keep `codesign` immediately prior to `lsregister -f` so
#    LaunchServices indexes a valid code signature and `Info.plist` URL scheme table.
if pgrep -x "Glint" >/dev/null 2>&1; then
    echo "==> Stopping existing running Glint instance..."
    pkill -x "Glint" >/dev/null 2>&1 || true
    sleep 0.2
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
touch "${PROJECT_ROOT}/build/.metadata_never_index"

cp "${EXECUTABLE_SRC}" "${MACOS_DIR}/Glint"
chmod +x "${MACOS_DIR}/Glint"
cp "${PROJECT_ROOT}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
if [[ -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_ROOT}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

DEFAULT_LOCAL_SIGN_IDENTITY="Glint Local Dev Signing"
SIGN_IDENTITY="${GLINT_CODESIGN_IDENTITY:-}"

if [[ -z "${SIGN_IDENTITY}" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${DEFAULT_LOCAL_SIGN_IDENTITY}\""; then
        SIGN_IDENTITY="${DEFAULT_LOCAL_SIGN_IDENTITY}"
    else
        SIGN_IDENTITY="-"
    fi
fi

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    echo "==> Ad-hoc signing ${APP_BUNDLE} (tip: run 'bash scripts/setup_codesign_cert.sh' to preserve macOS Accessibility TCC across rebuilds)..."
    codesign --force --deep --sign - "${APP_BUNDLE}"
else
    echo "==> Signing ${APP_BUNDLE} with '${SIGN_IDENTITY}'..."
    codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
fi

if [[ "${INSTALL_APP}" == true ]]; then
    INSTALL_TARGET="/Applications/Glint.app"

    echo "==> Installing to ${INSTALL_TARGET}..."
    rm -rf "${INSTALL_TARGET}"
    cp -R "${APP_BUNDLE}" "${INSTALL_TARGET}"

    if [[ -x "${LSREGISTER}" ]]; then
        echo "==> Unregistering local ${APP_BUNDLE} from LaunchServices..."
        "${LSREGISTER}" -u "${APP_BUNDLE}" >/dev/null 2>&1 || true
    fi
    rm -rf "${APP_BUNDLE}"

    touch "${INSTALL_TARGET}"
    if [[ -x "${LSREGISTER}" ]]; then
        echo "==> Registering ${INSTALL_TARGET} with LaunchServices..."
        "${LSREGISTER}" -f "${INSTALL_TARGET}"
    fi

    echo "==> Done: ${INSTALL_TARGET} (cleaned up local build bundle)"
else
    if [[ -x "${LSREGISTER}" ]]; then
        echo "==> Registering ${APP_BUNDLE} with LaunchServices..."
        "${LSREGISTER}" -f "${APP_BUNDLE}"
    fi

    echo "==> Done: ${APP_BUNDLE}"
fi
