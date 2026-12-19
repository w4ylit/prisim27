"""Strict text patching, because a silent no-match has cost two builds.

`str.replace` returning the input unchanged looks exactly like success. Twice now
an edit anchored on text that had already moved: once adding a call without its
definition, once wiring `.onAppear` that never landed — and both times the script
printed its own success message and the build found the hole.

`replace()` below raises instead. Use it for every scripted edit to this repo.

    from swift_patch import replace, write
    text = replace(text, "old", "new")
    write(path, text)
"""


def replace(text: str, old: str, new: str, *, count: int = 1) -> str:
    """Replace `old` with `new`, insisting it matched exactly `count` times."""
    found = text.count(old)
    if found != count:
        raise SystemExit(
            f"patch did not apply: expected {count} match(es), found {found}\n"
            f"--- looked for ---\n{old[:300]}"
        )
    return text.replace(old, new)


def write(path: str, text: str) -> None:
    """Writes, and states what changed so the output is not self-congratulatory."""
    with open(path, "w") as handle:
        handle.write(text)
    print(f"patched {path}: {len(text.splitlines())} lines, braces balanced: "
          f"{text.count('{') == text.count('}')}")


def require(text: str, needle: str, why: str) -> None:
    """For the things that must survive an edit — a call site, a definition."""
    if needle not in text:
        raise SystemExit(f"missing after patch: {needle!r} ({why})")
