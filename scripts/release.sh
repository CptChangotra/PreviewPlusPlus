#!/usr/bin/env bash
set -euo pipefail

# Build, zip, SHA-256 hash, and update Casks/previewplusplus.rb for a release.
#
# Usage:
#   ./scripts/release.sh [VERSION[,BUILD] | VERSION [BUILD]] [--universal]
#   PREVIEW_BUILD_NUMBER=<N> ./scripts/release.sh [VERSION] [--universal]
#
# Options & Arguments:
#   VERSION[,BUILD]   Release version (default: 1.4.0), optionally with comma build (e.g. 1.4.0,4)
#   BUILD             Optional second positional positive-integer build number (e.g. 1.4.0 4)
#   --universal       Build universal arm64 + x86_64 binary via install.sh --universal
#
# Environment:
#   PREVIEW_BUILD_NUMBER   Alternative way to pass the build number (e.g. 5)
#
# Examples:
#   ./scripts/release.sh 1.4.0,4 --universal
#   ./scripts/release.sh 1.4.0 4 --universal
#   PREVIEW_BUILD_NUMBER=4 ./scripts/release.sh 1.4.0 --universal
#   ./scripts/release.sh 1.4.0
#
# Output:
#   With build number: dist/PreviewPlusPlus-v<VERSION>-build<BUILD>-macos.zip and version "<VERSION>,<BUILD>"
#   Without build:     dist/PreviewPlusPlus-v<VERSION>-macos.zip and version "<VERSION>"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_VERSION=""
POSITIONAL_BUILD=""
UNIVERSAL=false

for arg in "$@"; do
    case "${arg}" in
        --universal) UNIVERSAL=true ;;
        --*)
            echo "Unknown option: ${arg}" >&2
            exit 1
            ;;
        *)
            if [[ -z "${RAW_VERSION}" ]]; then
                RAW_VERSION="${arg}"
            elif [[ -z "${POSITIONAL_BUILD}" ]]; then
                POSITIONAL_BUILD="${arg}"
            else
                echo "Unexpected argument: ${arg}" >&2
                exit 1
            fi
            ;;
    esac
done

RAW_VERSION="${RAW_VERSION:-1.4.0}"
if [[ "${RAW_VERSION}" == *,* ]]; then
    APP_VERSION="${RAW_VERSION%%,*}"
    BUILD_NUMBER="${RAW_VERSION#*,}"
    EXPLICIT_BUILD_NUMBER=true
elif [[ -n "${POSITIONAL_BUILD}" ]]; then
    APP_VERSION="${RAW_VERSION}"
    BUILD_NUMBER="${POSITIONAL_BUILD}"
    EXPLICIT_BUILD_NUMBER=true
elif [[ -n "${PREVIEW_BUILD_NUMBER:-}" ]]; then
    APP_VERSION="${RAW_VERSION}"
    BUILD_NUMBER="${PREVIEW_BUILD_NUMBER}"
    EXPLICIT_BUILD_NUMBER=true
else
    APP_VERSION="${RAW_VERSION}"
    BUILD_NUMBER="1"
    EXPLICIT_BUILD_NUMBER=false
fi

if [[ "${EXPLICIT_BUILD_NUMBER}" == true ]]; then
    if ! [[ "${BUILD_NUMBER}" =~ ^[0-9]+$ ]] || [[ "${BUILD_NUMBER}" -lt 1 ]]; then
        echo "Error: Build number must be a positive integer (got '${BUILD_NUMBER}')." >&2
        exit 1
    fi
    ARCHIVE_VERSION="${APP_VERSION}-build${BUILD_NUMBER}"
    CASK_VERSION="${APP_VERSION},${BUILD_NUMBER}"
else
    ARCHIVE_VERSION="${APP_VERSION}"
    CASK_VERSION="${APP_VERSION}"
fi

DIST_DIR="${ROOT_DIR}/dist"
TAP_DIR="${DIST_DIR}/homebrew-tap"
ARCHIVE_NAME="PreviewPlusPlus-v${ARCHIVE_VERSION}-macos.zip"
ARCHIVE_PATH="${DIST_DIR}/${ARCHIVE_NAME}"

mkdir -p "${DIST_DIR}" "${TAP_DIR}/Casks"

INSTALL_ARGS=(--build-only)
if [[ "${UNIVERSAL}" == true ]]; then
    INSTALL_ARGS+=(--universal)
fi

echo "==> Building Preview++ v${CASK_VERSION}..."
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
    -e "s/version \"[^\"]*\"/version \"${CASK_VERSION}\"/" \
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
