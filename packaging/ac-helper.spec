# PyInstaller recipe for the helper inside "AC Control.app". Run packaging/build-app.sh instead.
from pathlib import Path

root = Path(SPECPATH).parent
analysis = Analysis([str(root / "packaging" / "helper_entry.py")])
exe = EXE(PYZ(analysis.pure), analysis.scripts, exclude_binaries=True, name="ac-helper")
COLLECT(exe, analysis.binaries, analysis.datas, name="ac-helper")
