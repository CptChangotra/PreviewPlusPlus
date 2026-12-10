#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="${1:-1.2.0}"
BUILD_NUMBER="${PREVIEW_BUILD_NUMBER:-1}"
UNIVERSAL=false

for arg in "$@"; do
    case "${arg}" in
        --universal) UNIVERSAL=true ;;
    esac
done

DIST_DIR="${ROOT_DIR}/dist"
TAP_DIR="${DIST_DIR}/homebrew-tap"
ARCHIVE_NAME="PreviewPlusPlus-v${APP_VERSION}-macos.zip"
ARCHIVE_PATH="${DIST_DIR}/${ARCHIVE_NAME}"

mkdir -p "${DIST_DIR}" "${TAP_DIR}/Casks"

INSTALL_ARGS=(--build-only)
if [[ "${UNIVERSAL}" == true ]]; then
    INSTALL_ARGS+=(--universal)
fi

echo "==> Building Preview++ v${APP_VERSION}..."
PREVIEW_VERSION="${APP_VERSION}" PREVIEW_BUILD_NUMBER="${BUILD_NUMBER}" \
    "${ROOT_DIR}/scripts/install.sh" "${INSTALL_ARGS[@]}"

APP_BUNDLE="${ROOT_DIR}/build/Preview++.app"
if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: Expected bundle not found at ${APP_BUNDLE}" >&2
    exit 1
fi

rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
echo "==> Archiving ${ARCHIVE_NAME} with ditto..."
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ARCHIVE_PATH}"

SHA256="$(shasum -a 256 "${ARCHIVE_PATH}" | awk '{print $1}')"
echo "${SHA256}  ${ARCHIVE_NAME}" > "${ARCHIVE_PATH}.sha256"

# Update Casks/previewplusplus.rb in this repo and mirror into dist/homebrew-tap/Casks/
CASK_TARGET="${ROOT_DIR}/Casks/previewplusplus.rb"
sed \
    -e "s/version \"[^\"]*\"/version \"${APP_VERSION}\"/" \
    -e "s/sha256 \"[^\"]*\"/sha256 \"${SHA256}\"/" \
    "${CASK_TARGET}" > "${CASK_TARGET}.tmp"
mv "${CASK_TARGET}.tmp" "${CASK_TARGET}"
cp "${CASK_TARGET}" "${TAP_DIR}/Casks/previewplusplus.rb"

cat > "${TAP_DIR}/README.md" <<EOF
# CptChangotra's Homebrew Tap

Personal Homebrew tap for [Preview++](https://github.com/CptChangotra/PreviewPlusPlus).

## Install Preview++

\`\`\`zsh
brew tap cptchangotra/tap
brew install --cask previewplusplus
\`\`\`

Or in a single command:

\`\`\`zsh
brew install --cask cptchangotra/tap/previewplusplus
\`\`\`

> Note: Preview++ builds are ad-hoc signed. The Cask automatically clears macOS Gatekeeper quarantine attributes (\`com.apple.quarantine\`) during \`postflight\` and registers Finder right-click Services.
EOF

echo ""
echo "Release build ready!"
echo "  Archive: ${ARCHIVE_PATH}"
echo "  SHA-256: ${SHA256}"
echo "  Cask:    ${CASK_TARGET}"
echo "  Tap dir: ${TAP_DIR}"
