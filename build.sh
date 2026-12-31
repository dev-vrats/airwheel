#!/bin/bash
set -euo pipefail

APP_NAME="AirWheel"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

echo "Generating icon..."
python3 "${SCRIPT_DIR}/make_icon.py" "${RESOURCES_DIR}/AppIcon.icns"

echo "Compiling ${APP_NAME}..."
swiftc \
    -swift-version 5 \
    -O \
    -framework AppKit \
    -framework AVFoundation \
    -framework Vision \
    -framework ApplicationServices \
    -framework Carbon \
    -o "${MACOS_DIR}/${APP_NAME}" \
    "${SCRIPT_DIR}/Sources/StabilityFilters.swift" \
    "${SCRIPT_DIR}/Sources/KeyDriver.swift" \
    "${SCRIPT_DIR}/Sources/WheelTracker.swift" \
    "${SCRIPT_DIR}/Sources/WheelHUD.swift" \
    "${SCRIPT_DIR}/Sources/App.swift"

cp "${SCRIPT_DIR}/Info.plist" "${CONTENTS}/Info.plist"
chmod +x "${MACOS_DIR}/${APP_NAME}"

echo "Ad-hoc signing ${APP_NAME}.app..."
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "Built: ${APP_BUNDLE}"
