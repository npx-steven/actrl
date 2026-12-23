# PyInstaller recipe for "AC Menu.app". Run packaging/build.sh instead of using this directly.
import tomllib
from pathlib import Path

root = Path(SPECPATH).parent
version = tomllib.loads((root / "pyproject.toml").read_text())["project"]["version"]

analysis = Analysis([str(root / "packaging" / "entry.py")])
exe = EXE(
    PYZ(analysis.pure),
    analysis.scripts,
    exclude_binaries=True,
    name="AC Menu",
    console=False,
)
app = BUNDLE(
    COLLECT(exe, analysis.binaries, analysis.datas, name="AC Menu"),
    name="AC Menu.app",
    icon=str(root / "packaging" / "icon.icns"),
    bundle_identifier="io.github.npx-steven.ac-menu",
    version=version,
    info_plist={
        "LSUIElement": True,  # menu bar only, no Dock icon
        "LSMinimumSystemVersion": "13.0",  # Start at Login needs it
    },
)
