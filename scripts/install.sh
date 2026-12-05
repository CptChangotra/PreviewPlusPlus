#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Preview++"
EXECUTABLE_NAME="PreviewPlusPlus"
BUNDLE_ID="com.previewplusplus.app"
MIN_MACOS="15.0"

BUILD_ONLY=false
if [[ "${1:-}" == "--build-only" ]]; then
    BUILD_ONLY=true
fi

# Prefer full Xcode toolchain when installed (avoids CLT/SDK version mismatches).
if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "Building ${APP_NAME} (Release)..."
swift build --package-path "${ROOT_DIR}" -c release --product "${EXECUTABLE_NAME}"

BIN_DIR="$(swift build --package-path "${ROOT_DIR}" -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${EXECUTABLE_NAME}"

if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

APP_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

sed \
    -e "s/\$(EXECUTABLE_NAME)/${EXECUTABLE_NAME}/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}/g" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${MIN_MACOS}/g" \
    "${ROOT_DIR}/Sources/PreviewApp/Resources/Info.plist" > "${CONTENTS_DIR}/Info.plist"

printf "APPL????" > "${CONTENTS_DIR}/PkgInfo"

# Ad-hoc sign so macOS Gatekeeper / local launch runs smoothly
codesign --force --deep --sign - "${APP_DIR}" >/dev/null 2>&1 || true

echo "Built ${APP_DIR}"

if [[ "${BUILD_ONLY}" == true ]]; then
    exit 0
fi

INSTALL_BASE="/Applications"
if [[ ! -w "${INSTALL_BASE}" ]]; then
    INSTALL_BASE="${HOME}/Applications"
    mkdir -p "${INSTALL_BASE}"
fi

DEST_APP="${INSTALL_BASE}/${APP_NAME}.app"
rm -rf "${DEST_APP}"
cp -R "${APP_DIR}" "${DEST_APP}"

echo "Installed to ${DEST_APP}"
open "${DEST_APP}"
