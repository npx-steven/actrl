#!/bin/bash
# Builds dist/AC Control.app, with the helper inside, and a disk image of it,
# for the kind of Mac this runs on.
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

# The disk image shows the app next to a shortcut to Applications
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/AC Control.app"
ln -s /Applications "$staging/Applications"
dmg="dist/AC-Control-$(uname -m).dmg"
hdiutil create -volname "AC Control" -srcfolder "$staging" -format UDZO -ov "$dmg"
echo "Built $app and $dmg"
