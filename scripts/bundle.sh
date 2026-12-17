#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-debug}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="${ROOT_DIR}/build/Gaze.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

echo "==> Building Gaze (${CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${CONFIG}"

BIN_PATH="${ROOT_DIR}/.build/${CONFIG}/Gaze"
if [[ ! -f "${BIN_PATH}" ]]; then
  BIN_PATH="$(swift build -c "${CONFIG}" --show-bin-path)/Gaze"
fi

echo "==> Packaging ${APP_DIR}..."
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
cp "${BIN_PATH}" "${MACOS_DIR}/Gaze"
chmod +x "${MACOS_DIR}/Gaze"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Gaze</string>
  <key>CFBundleIdentifier</key>
  <string>com.squaredorito.gaze</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Gaze</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSCameraUsageDescription</key>
  <string>Gaze uses the webcam locally with Apple Vision to estimate your screen gaze region. No video ever leaves your Mac.</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

# Prefer a real local Apple Development certificate so macOS TCC (Accessibility/Camera)
# persists cleanly across rebuilds instead of resetting on every ad-hoc CDHash change.
SIGN_ID="${GAZE_SIGN_IDENTITY:-}"
if [[ -z "${SIGN_ID}" ]]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}' || true)"
fi

if [[ -n "${SIGN_ID}" ]]; then
  echo "==> Signing ${APP_DIR} with '${SIGN_ID}' (persistent TCC permissions)..."
  codesign --force --deep --sign "${SIGN_ID}" --timestamp=none "${APP_DIR}"
else
  echo "==> Ad-hoc signing ${APP_DIR} (no Apple Development cert found)..."
  codesign --force --deep --sign - "${APP_DIR}"
fi

echo ""
echo "Built: ${APP_DIR}"
echo "Launch with: open \"${APP_DIR}\""
