#!/usr/bin/env bash
set -euo pipefail

# Build a GitHub pull request and install it as "Preview++ PR", next to your normal Preview++.
#
# Usage:
#   ./scripts/install-pr.sh <PR number or PR link>
#
# Your checkout, your normal Preview++ and the ppp command are not touched.

APP_NAME="Preview++ PR"
BUNDLE_ID="com.previewplusplus.app.pr"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# A separate copy of the code, kept between runs so later builds are faster.
WORK_DIR="${HOME}/Library/Caches/previewplusplus-pr"

if [[ "${1:-}" =~ ^([0-9]+)$ || "${1:-}" =~ github\.com/CptChangotra/PreviewPlusPlus/pull/([0-9]+) ]]; then
    PR="${BASH_REMATCH[1]}"
else
    echo "Usage: $0 <PR number or PR link>" >&2
    exit 1
fi

echo "==> Downloading PR #${PR}"
git -C "${ROOT_DIR}" fetch -q origin main
git -C "${ROOT_DIR}" fetch -q origin "pull/${PR}/head"
COMMIT="$(git -C "${ROOT_DIR}" rev-parse FETCH_HEAD)"
git -C "${ROOT_DIR}" log -1 --format='    %h %s (%an)' "${COMMIT}"

BEHIND="$(git -C "${ROOT_DIR}" rev-list --count "${COMMIT}..origin/main")"
if [[ "${BEHIND}" != 0 ]]; then
    echo "    Note: this PR is ${BEHIND} commit(s) behind main, so the app will not include them."
fi

# Building runs code on your Mac. Changes to the build itself deserve a look first.
BUILD_CHANGES="$(git -C "${ROOT_DIR}" diff --name-only "origin/main...${COMMIT}" -- Package.swift Package.resolved scripts)"
if [[ -n "${BUILD_CHANGES}" ]]; then
    echo "This PR changes how the app is built:"
    echo "${BUILD_CHANGES}"
    read -r -p "Read those changes on GitHub first. Build anyway? [y/N] " ANSWER
    [[ "${ANSWER}" == [yY] ]] || exit 1
fi

if [[ -e "${WORK_DIR}/.git" ]]; then
    git -C "${WORK_DIR}" checkout -q --force --detach "${COMMIT}"
else
    git -C "${ROOT_DIR}" worktree prune
    git -C "${ROOT_DIR}" worktree add -q --force --detach "${WORK_DIR}" "${COMMIT}"
fi

echo "==> Building (the first time takes a few minutes)"
PREVIEW_APP_NAME="${APP_NAME}" PREVIEW_BUNDLE_ID="${BUNDLE_ID}" "${WORK_DIR}/scripts/install.sh" --build-only

echo "==> Installing"
DEST="/Applications/${APP_NAME}.app"
# Ask an open copy to quit, so it can save before it is replaced.
osascript -e "if application id \"${BUNDLE_ID}\" is running then tell application id \"${BUNDLE_ID}\" to quit"
# pgrep reads a pattern, so the plus signs in the name need a backslash.
RUNNING="${DEST//+/\\+}/Contents/MacOS/"
for _ in {1..20}; do
    pgrep -f "${RUNNING}" >/dev/null || break
    sleep 0.5
done
if pgrep -f "${RUNNING}" >/dev/null; then
    echo "${APP_NAME} is still open. Quit it, then run this again." >&2
    exit 1
fi
rm -rf "${DEST}"
cp -R "${WORK_DIR}/build/${APP_NAME}.app" "${DEST}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST}"
open "${DEST}"
echo "Done. PR #${PR} is installed as ${APP_NAME}."
