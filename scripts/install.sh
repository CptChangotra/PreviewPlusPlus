#!/usr/bin/env bash
set -euo pipefail

# Build Preview++.app + ppp CLI in Release mode and optionally install locally.
#
# Usage:
#   [ENV...] ./scripts/install.sh [OPTIONS]
#
# Options:
#   --build-only               Build into ./build/ without installing into /Applications or launching
#   --no-launch                Install app, ppp CLI symlink, and zsh completion without opening the app
#   --universal                Build universal binary (--arch arm64 --arch x86_64)
#   --lg                       Build/install as "Preview++ LG" (com.previewplusplus.app.lg)
#   --disable-swiftpm-sandbox  Pass --disable-sandbox to swift build
#
# Environment:
#   PREVIEW_VERSION            CFBundleShortVersionString (default: 2.3.2)
#   PREVIEW_BUILD_NUMBER       CFBundleVersion (default: 1)
#   PREVIEW_APP_NAME           Bundle/display name (default: Preview++)
#   PREVIEW_BUNDLE_ID          CFBundleIdentifier (default: com.previewplusplus.app)
#   PREVIEW_SCRATCH_PATH       Custom SwiftPM --scratch-path directory
#   DEVELOPER_DIR              Xcode Developer path (auto-uses /Applications/Xcode.app/Contents/Developer)
#
# Examples:
#   ./scripts/install.sh --build-only
#   PREVIEW_VERSION=2.3.2 PREVIEW_BUILD_NUMBER=1 ./scripts/install.sh --build-only --universal
#   ./scripts/install.sh --no-launch

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="${PREVIEW_APP_NAME:-Preview++}"
EXECUTABLE_NAME="Preview++"
BUNDLE_ID="${PREVIEW_BUNDLE_ID:-com.previewplusplus.app}"
MIN_MACOS="26.0"
APP_VERSION="${PREVIEW_VERSION:-2.3.2}"
BUILD_NUMBER="${PREVIEW_BUILD_NUMBER:-1}"

BUILD_ONLY=false
LAUNCH=true
ARCH_FLAGS=()
SWIFT_FLAGS=()
for arg in "$@"; do
    case "${arg}" in
        --build-only) BUILD_ONLY=true ;;
        --no-launch) LAUNCH=false ;;
        --universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
        --lg)
            APP_NAME="Preview++ LG"
            BUNDLE_ID="com.previewplusplus.app.lg"
            ;;
        --disable-swiftpm-sandbox)
            SWIFT_FLAGS+=(--disable-sandbox)
            ;;
    esac
done
if [[ -n "${PREVIEW_SCRATCH_PATH:-}" ]]; then
    SWIFT_FLAGS+=(--scratch-path "${PREVIEW_SCRATCH_PATH}")
fi

# Prefer full Xcode toolchain when installed (avoids CLT/SDK version mismatches).
if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "Building ${APP_NAME} v${APP_VERSION} and ppp CLI (Release)..."
swift build --package-path "${ROOT_DIR}" -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product "${EXECUTABLE_NAME}"
swift build --package-path "${ROOT_DIR}" -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product "ppp"
swift build --package-path "${ROOT_DIR}" -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product "PreviewQuickLook"
swift build --package-path "${ROOT_DIR}" -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product "PreviewDockTile"

BIN_DIR="$(swift build --package-path "${ROOT_DIR}" -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"
BIN_PATH="${BIN_DIR}/${EXECUTABLE_NAME}"
CLI_BIN_PATH="${BIN_DIR}/ppp"

if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

APP_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

MARKDOWN_RESOURCES="${BIN_DIR}/PreviewPlusPlusKit_PreviewMarkdown.bundle"
if [[ ! -d "${MARKDOWN_RESOURCES}" ]]; then
    echo "Error: Markdown resource bundle not found at ${MARKDOWN_RESOURCES}" >&2
    exit 1
fi

cp "${BIN_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"
if [[ -f "${CLI_BIN_PATH}" ]]; then
    cp "${CLI_BIN_PATH}" "${MACOS_DIR}/ppp"
    chmod +x "${MACOS_DIR}/ppp"
    "${CLI_BIN_PATH}" --zsh-completion > "${RESOURCES_DIR}/_ppp"
fi

ICON_BUNDLE="${ROOT_DIR}/Sources/PreviewApp/Resources/AppIcon.icon"
ASSETS_DIR="${ROOT_DIR}/Sources/PreviewApp/Resources/Assets.xcassets"
if [[ -d "${ICON_BUNDLE}" ]] && command -v xcrun >/dev/null 2>&1; then
    xcrun actool "${ICON_BUNDLE}" \
        --compile "${RESOURCES_DIR}" \
        --platform macosx \
        --minimum-deployment-target "${MIN_MACOS}" \
        --app-icon AppIcon \
        --output-partial-info-plist /tmp/preview-actool-info.plist >/dev/null 2>&1 || true
fi
if [[ ! -f "${RESOURCES_DIR}/Assets.car" && -d "${ASSETS_DIR}" ]] && command -v xcrun >/dev/null 2>&1; then
    xcrun actool "${ASSETS_DIR}" \
        --compile "${RESOURCES_DIR}" \
        --platform macosx \
        --minimum-deployment-target "${MIN_MACOS}" \
        --app-icon AppIcon \
        --output-partial-info-plist /tmp/preview-actool-info.plist >/dev/null 2>&1 || true
fi
if [[ ! -f "${RESOURCES_DIR}/AppIcon.icns" && -f "${ROOT_DIR}/resources/icon/light/AppIcon-light.icns" ]]; then
    cp "${ROOT_DIR}/resources/icon/light/AppIcon-light.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
if [[ -f "${ROOT_DIR}/resources/icon/light/AppIcon-light.icns" ]]; then
    cp "${ROOT_DIR}/resources/icon/light/AppIcon-light.icns" "${RESOURCES_DIR}/AppIcon-light.icns"
fi
if [[ -f "${ROOT_DIR}/resources/icon/dark/AppIcon-dark.icns" ]]; then
    cp "${ROOT_DIR}/resources/icon/dark/AppIcon-dark.icns" "${RESOURCES_DIR}/AppIcon-dark.icns"
fi

sed \
    -e "s/\$(EXECUTABLE_NAME)/${EXECUTABLE_NAME}/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}/g" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${MIN_MACOS}/g" \
    "${ROOT_DIR}/Sources/PreviewApp/Resources/Info.plist" > "${CONTENTS_DIR}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${CONTENTS_DIR}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${CONTENTS_DIR}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName ${APP_NAME}" "${CONTENTS_DIR}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName ${APP_NAME}" "${CONTENTS_DIR}/Info.plist"

printf "APPL????" > "${CONTENTS_DIR}/PkgInfo"

# Finder's space-bar preview for Markdown
QUICKLOOK_SOURCE="${ROOT_DIR}/Sources/PreviewQuickLook/Resources"
QUICKLOOK_DIR="${CONTENTS_DIR}/PlugIns/PreviewQuickLook.appex"
mkdir -p "${QUICKLOOK_DIR}/Contents/MacOS" "${QUICKLOOK_DIR}/Contents/Resources"
cp "${BIN_DIR}/PreviewQuickLook" "${QUICKLOOK_DIR}/Contents/MacOS/PreviewQuickLook"
# Math and diagram scripts. The preview's sandbox can't read the app's Resources, so the app reads them from here.
cp -R "${MARKDOWN_RESOURCES}" "${QUICKLOOK_DIR}/Contents/Resources/"
sed \
    -e "s/\$(EXECUTABLE_NAME)/PreviewQuickLook/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}.quicklook/g" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${MIN_MACOS}/g" \
    "${QUICKLOOK_SOURCE}/Info.plist" > "${QUICKLOOK_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${QUICKLOOK_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${QUICKLOOK_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName ${APP_NAME}" "${QUICKLOOK_DIR}/Contents/Info.plist"

# The Dock icon's workspace menu while the app is closed
DOCK_DIR="${CONTENTS_DIR}/PlugIns/PreviewDockTile.docktileplugin"
mkdir -p "${DOCK_DIR}/Contents/MacOS"
cp "${BIN_DIR}/libPreviewDockTile.dylib" "${DOCK_DIR}/Contents/MacOS/PreviewDockTile"
sed \
    -e "s/\$(EXECUTABLE_NAME)/PreviewDockTile/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}.docktile/g" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${MIN_MACOS}/g" \
    "${ROOT_DIR}/Sources/PreviewDockTile/Resources/Info.plist" > "${DOCK_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${DOCK_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${DOCK_DIR}/Contents/Info.plist"

# Ad-hoc sign from the inside out. `--deep` would strip the preview's sandbox entitlement, and macOS
# refuses to load a preview without it.
codesign --force --sign - "${MACOS_DIR}/ppp"
codesign --force --sign - --entitlements "${QUICKLOOK_SOURCE}/PreviewQuickLook.entitlements" "${QUICKLOOK_DIR}"
codesign --force --sign - "${DOCK_DIR}"
codesign --force --sign - "${APP_DIR}"
codesign --verify --deep --strict "${APP_DIR}"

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
touch "${DEST_APP}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST_APP}" >/dev/null 2>&1 || true
/usr/bin/pluginkit -a "${DEST_APP}/Contents/PlugIns/PreviewQuickLook.appex" >/dev/null 2>&1 || true
/System/Library/CoreServices/pbs -update >/dev/null 2>&1 || true
/System/Library/CoreServices/pbs -flush >/dev/null 2>&1 || true

echo "Installed to ${DEST_APP}"

# Install/symlink ppp CLI onto PATH
CLI_TARGET=""
for candidate in "/opt/homebrew/bin" "/usr/local/bin"; do
    if [[ -d "${candidate}" && -w "${candidate}" ]]; then
        CLI_TARGET="${candidate}/ppp"
        break
    fi
done
if [[ -z "${CLI_TARGET}" ]]; then
    mkdir -p "${HOME}/.local/bin"
    CLI_TARGET="${HOME}/.local/bin/ppp"
fi
ln -sf "${DEST_APP}/Contents/MacOS/ppp" "${CLI_TARGET}"
echo "Installed CLI to ${CLI_TARGET}"

ZSH_COMPLETION_DIR="${CLI_TARGET%/bin/ppp}/share/zsh/site-functions"
if ! mkdir -p "${ZSH_COMPLETION_DIR}" 2>/dev/null || [[ ! -w "${ZSH_COMPLETION_DIR}" ]]; then
    ZSH_COMPLETION_DIR="${HOME}/.local/share/zsh/site-functions"
    mkdir -p "${ZSH_COMPLETION_DIR}"
fi
ln -sf "${DEST_APP}/Contents/Resources/_ppp" "${ZSH_COMPLETION_DIR}/_ppp"
echo "Installed Zsh completion to ${ZSH_COMPLETION_DIR}/_ppp"

if [[ "${LAUNCH}" == true ]]; then
    open "${DEST_APP}"
fi
