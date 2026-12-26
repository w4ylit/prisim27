#!/usr/bin/env python3
"""Guard the vendored libraries against surprises that only show up at link time.

The Opus build failed with "duplicate symbol '_main'" because a demo program
(`celt/opus_custom_demo.c`) had been left in the source tree. It compiles fine,
sits there quietly, and then collides with the app's own `main` — a failure that
costs a full CI build to discover.

This checks the vendored trees for the two things that actually bite:
  * any C file defining `main`
  * any C file that was excluded by name from the package but still present
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
VENDOR = ROOT / "Packages"

MAIN = re.compile(r"\bint\s+main\s*\(")
FORBIDDEN = ("opus_demo.c", "opus_compare.c", "repacketizer_demo.c",
             "opus_custom_demo.c", "test_opus_api.c", "test_opus_decode.c")


def main() -> int:
    problems = []
    for path in VENDOR.rglob("*.c"):
        if ".build" in path.parts:
            continue
        text = path.read_text(errors="ignore")
        if MAIN.search(text):
            problems.append(f"{path.relative_to(ROOT)} defines main()")
        if path.name in FORBIDDEN:
            problems.append(f"{path.relative_to(ROOT)} is a demo/test and must not ship")

    for path in VENDOR.rglob("*"):
        if path.is_dir() and path.name in ("tests", "test", "dump_modes"):
            problems.append(f"{path.relative_to(ROOT)} is a test directory inside vendored code")

    if problems:
        print("vendored code problems:")
        for problem in problems:
            print("  -", problem)
        return 1
    print(f"vendored code clean ({len(list(VENDOR.rglob('*.c')))} C files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
