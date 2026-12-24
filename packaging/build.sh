#!/bin/bash
# Builds dist/ACtrl.app, with the helper inside, and a disk image of it,
# for the kind of Mac this runs on.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

# uv's own Python supports older versions of macOS than Homebrew's
export UV_PROJECT_ENVIRONMENT=build/venv
uv sync --locked --managed-python --no-editable --reinstall-package ge-ac
uv run --no-sync pyinstaller packaging/ac-helper.spec --noconfirm

# The version in pyproject.toml counts for the app too. The build number is the number
# of commits, so it goes up with every change and is the same wherever this runs.
build_number=$(git rev-list --count HEAD)
xcodebuild -project mac/ACControl.xcodeproj -scheme ACControl -configuration Release \
    -derivedDataPath build/xcode-release ARCHS="$(uname -m)" \
    MARKETING_VERSION="$(uv version --short)" CURRENT_PROJECT_VERSION="$build_number" -quiet build

app="dist/ACtrl.app"
rm -rf "$app"
ditto "build/xcode-release/Build/Products/Release/ACtrl.app" "$app"
ditto dist/ac-helper "$app/Contents/Resources/ac-helper"
cp dist/Licenses.txt "$app/Contents/Resources/"
codesign --force --options runtime --sign - "$app"  # again, now that the helper is inside
codesign --verify --deep --strict "$app"

# The disk image shows the app next to a shortcut to Applications
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/ACtrl.app"
ln -s /Applications "$staging/Applications"
dmg="dist/ACtrl-$(uname -m).dmg"
hdiutil create -volname "ACtrl" -srcfolder "$staging" -format UDZO -ov "$dmg"
echo "Built $app and $dmg"
