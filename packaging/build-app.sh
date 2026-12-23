#!/bin/bash
# Builds dist/AC Control.app, with the helper inside, for the kind of Mac this runs on.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

# uv's own Python supports older versions of macOS than Homebrew's
export UV_PROJECT_ENVIRONMENT=build/venv
uv sync --locked --managed-python --no-editable --reinstall-package ge-ac
uv run --no-sync pyinstaller packaging/ac-helper.spec --noconfirm

xcodebuild -project mac/ACControl.xcodeproj -scheme ACControl -configuration Release \
    -derivedDataPath build/xcode-release ARCHS="$(uname -m)" -quiet build

app="dist/AC Control.app"
rm -rf "$app"
ditto "build/xcode-release/Build/Products/Release/AC Control.app" "$app"
ditto dist/ac-helper "$app/Contents/Resources/ac-helper"
codesign --force --options runtime --sign - "$app"  # again, now that the helper is inside
codesign --verify --deep --strict "$app"
echo "Built $app"
