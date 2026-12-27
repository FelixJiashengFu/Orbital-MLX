"""Build-time path relocation for the bundled standalone CPython (macOS arm64)."""

import ast
import pprint
import subprocess
import sys
from pathlib import Path


def relocate(runtime: Path) -> None:
    runtime = runtime.resolve()
    if not (runtime / "bin/python3.12").is_file() or runtime.name != "runtime":
        raise ValueError("Expected a staged Orbital runtime directory")
    lib = runtime / "lib"
    dylib = lib / "libpython3.12.dylib"
    (config,) = (lib / "python3.12").glob("_sysconfigdata__darwin*.py")
    module = ast.parse(config.read_text(encoding="utf-8"))
    table = next(
        n.value
        for n in module.body
        if isinstance(n, ast.Assign)
        and isinstance(n.targets[0], ast.Name)
        and n.targets[0].id == "build_time_vars"
    )
    values = ast.literal_eval(table)
    original = values.get("prefix")
    if not isinstance(original, str) or not original.startswith("/") or original == "/":
        raise ValueError("Expected an absolute CPython build prefix")
    # Leave paths for system frameworks and system tools unchanged.
    portable = {
        k: v.replace(original, "@ORBITAL_RUNTIME@") if isinstance(v, str) else v
        for k, v in values.items()
    }
    text = (
        "# CPython sysconfig data with a relocatable installation prefix.\n"
        "import sys as _sys\nbuild_time_vars = "
        + pprint.pformat(portable, sort_dicts=True, width=112)
        + "\nbuild_time_vars = {k: v.replace('@ORBITAL_RUNTIME@', _sys.base_prefix) "
        "if isinstance(v, str) else v for k, v in build_time_vars.items()}\n"
    )
    if original in text:
        raise ValueError("Build prefix still present in Python configuration")
    compile(text, config.name, "exec")
    config.write_text(text, encoding="utf-8")
    subprocess.run(
        ["/usr/bin/install_name_tool", "-id", "@rpath/libpython3.12.dylib", str(dylib)], check=True
    )
    subprocess.run(
        ["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(dylib)], check=True
    )
    if original.encode() in dylib.read_bytes():
        raise ValueError("Build prefix still present in CPython library")


if __name__ == "__main__":
    relocate(Path(sys.argv[1]))
