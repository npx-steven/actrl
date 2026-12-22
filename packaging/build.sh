#!/bin/bash
# Builds dist/AC-Menu-<arch>.dmg for the kind of Mac this runs on.
set -euo pipefail
cd "$(dirname "$0")/.."

# uv's own Python supports older versions of macOS. Homebrew's only supports
# recent ones, and the app would inherit that limit.
export UV_PROJECT_ENVIRONMENT=build/venv
uv sync --locked --managed-python --no-editable
uv run --no-sync pyinstaller packaging/ac-menu.spec --noconfirm

app="dist/AC Menu.app"
codesign --verify --deep --strict "$app"

# The disk image shows the app next to a shortcut to Applications
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/AC Menu.app"
ln -s /Applications "$staging/Applications"

dmg="dist/AC-Menu-$(uname -m).dmg"
hdiutil create -volname "AC Menu" -srcfolder "$staging" -format UDZO -ov "$dmg"
echo "Built $dmg"
