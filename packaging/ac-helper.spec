# PyInstaller recipe for the helper inside "ACtrl.app". Run packaging/build.sh instead.
import sys
from pathlib import Path

sys.path.insert(0, SPECPATH)
from licenses import write_licenses

root = Path(SPECPATH).parent
analysis = Analysis([str(root / "packaging" / "helper_entry.py")])
exe = EXE(PYZ(analysis.pure), analysis.scripts, exclude_binaries=True, name="ac-helper")
COLLECT(exe, analysis.binaries, analysis.datas, name="ac-helper")
write_licenses((name for name, *_ in analysis.pure), Path(DISTPATH, "Licenses.txt"))
