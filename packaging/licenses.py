"""Collects the licenses of everything that ends up inside the app.

ac-helper.spec calls this while it packages the helper. The result, Licenses.txt,
goes into the app: most of these licenses ask for a copy with every download.
"""

import re
import sysconfig
from collections.abc import Iterable
from importlib import metadata
from pathlib import Path

# The parts that no Python package brings a license for: three.js, and the C
# libraries inside Python.
OTHER_LICENSES = Path(__file__).with_name("other-licenses.txt")

LICENSE_FILE = re.compile(r"(licen[cs]e|copying|notice)", re.IGNORECASE)
RULE = "=" * 78


def write_licenses(modules: Iterable[str], output: Path) -> None:
    """Write one text file with every license.

    Args:
        modules: The names of the Python modules that are packaged.
        output: The file to write.

    Raises:
        FileNotFoundError: A package has no license file, so someone has to look up
            its license and add it to other-licenses.txt.
    """
    packages = metadata.packages_distributions()
    top_level = {module.partition(".")[0] for module in modules}
    names = {name for module in top_level for name in packages.get(module, ())} - {"ge-ac"}

    python = Path(sysconfig.get_path("stdlib"), "LICENSE.txt")
    parts = [
        "ACtrl contains the software below. Each part has its own license.",
        section(f"Python {sysconfig.get_python_version()}, https://www.python.org", [python]),
        *(package_section(metadata.distribution(name)) for name in sorted(names, key=str.lower)),
        OTHER_LICENSES.read_text(encoding="utf-8").strip(),
    ]
    output.write_text("\n\n".join(parts) + "\n", encoding="utf-8")


def package_section(package: metadata.Distribution) -> str:
    """Return the licenses of one package, and of the packages it has inside."""
    name, version = package.metadata["Name"], package.version
    files = [
        Path(package.locate_file(file))
        for file in package.files or ()
        if file.suffix not in (".py", ".pyc")
        and (LICENSE_FILE.match(file.name) or "licenses" in file.parts)
    ]
    if not files:
        raise FileNotFoundError(f"{name} {version} has no license file")
    # The link leads to the source code, which the MPL asks for.
    return section(f"{name} {version}, https://pypi.org/project/{name}/{version}/", files)


def section(title: str, files: list[Path]) -> str:
    """Return a heading with the text of these files under it, without repeats."""
    texts = dict.fromkeys(file.read_text(encoding="utf-8").strip() for file in files)
    return "\n\n".join([f"{RULE}\n{title}\n{RULE}", *texts])
