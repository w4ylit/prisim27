#!/usr/bin/env python3
"""Cross-check our own API surface against its call sites.

Without a Swift compiler in this environment, an unknown member is the most
common silent break: `Theme.corrner`, `player.clearQueue`, `Fmt.timecode`.
This reads the declarations out of Prism/App, then every `Type.member` use of
those types, and reports anything that is not declared and is not a known
Swift/SwiftUI/Foundation member.

It is a heuristic, not a type checker: it cannot see generics, key paths or
members supplied by extensions in other files. Everything it reports should be
verified by reading the site before changing it.
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Prism" / "App"

# Members the language, Foundation or SwiftUI supply. Kept deliberately small:
# a false "unknown" is cheap to check, a missed typo is a failed build.
KNOWN = {
    # Swift / stdlib
    "init", "self", "Type", "description", "hashValue", "hash", "id", "rawValue",
    "allCases", "self", "none", "some", "max", "min", "first", "last", "count",
    "isEmpty", "map", "flatMap", "compactMap", "filter", "reduce", "forEach",
    "sorted", "prefix", "suffix", "dropFirst", "dropLast", "contains", "index",
    "append", "insert", "remove", "removeAll", "removeFirst", "removeLast",
    "reversed", "enumerated", "joined", "split", "components", "trimmingCharacters",
    "replacingOccurrences", "lowercased", "uppercased", "hasPrefix", "hasSuffix",
    "localizedCaseInsensitiveContains", "localizedStandardCompare", "range",
    "formatted", "isFinite", "rounded", "lazy", "underestimatedCount",
    # SwiftUI / UIKit
    "main", "standard", "default", "shared", "current", "self",
    "systemName", "system", "bold", "medium", "semibold", "regular",
    "black", "white", "red", "green", "blue", "clear", "gray", "secondary",
    "primary", "accentColor", "tint", "background", "foregroundColor",
    "font", "frame", "padding", "overlay", "clipShape", "cornerRadius",
    "animation", "transition", "opacity", "scaleEffect", "offset", "shadow",
    "contentShape", "onTapGesture", "gesture", "simultaneousGesture",
    "highPriorityGesture", "buttonStyle", "onAppear", "onDisappear",
    "onChange", "onReceive", "task", "sheet", "environmentObject",
    "environment", "navigationTitle", "navigationBarTitleDisplayMode",
    "navigationBarHidden", "navigationViewStyle", "toolbar", "ignoresSafeArea",
    "safeAreaInset", "preferredColorScheme", "accessibilityLabel",
    "accessibilityHint", "accessibilityAddTraits", "accessibilityElement",
    "accessibilityHidden", "disabled", "lineLimit", "minimumScaleFactor",
    "fixedSize", "multilineTextAlignment", "tracking", "blur", "id",
    "thumb", "thumbTint", "positions",
    # Foundation
    "defaults", "standard", "documentDirectory", "userDomainMask",
    "fileExists", "copyItem", "removeItem", "contentsOfDirectory",
    "appendingPathComponent", "appendingPathExtension", "deletingPathExtension",
    "deletingLastPathComponent", "lastPathComponent", "pathExtension", "path",
    "resourceValues", "fileSize", "url", "absoluteString", "stringArray",
    "double", "integer", "set", "string", "data", "null", "now", "ms",
}

DECL_RE = re.compile(
    r"^\s*(?:@\w+\s+)*(?:public |private |fileprivate |internal )*"
    # `private(set) var` / `internal(set) var` are declarations too, and missing them
    # turns every read-only published property into a false positive.
    r"(?:private\(set\) |internal\(set\) |fileprivate\(set\) )?"
    r"(?:static |final |class )*"
    r"(?:let|var|func)\s+(\w+)",
    re.MULTILINE,
)
CASE_RE = re.compile(r"^\s*case\s+(\w+)", re.MULTILINE)
TYPE_RE = re.compile(
    r"^(?:@\w+\s+)*(?:public |internal |open |final )*(?:struct|class|enum|protocol|actor)\s+(\w+)",
    re.MULTILINE,
)


def declared_members(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    members = set(DECL_RE.findall(text))
    members |= set(CASE_RE.findall(text))
    # Enum cases with associated values / raw values.
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("case ") and "," in stripped:
            for part in stripped[5:].split(","):
                name = part.strip().split("(")[0].split("=")[0].strip()
                if name.isidentifier():
                    members.add(name)
    return members


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    files = sorted(APP.rglob("*.swift"))
    type_to_files: dict[str, list[Path]] = defaultdict(list)
    type_members: dict[str, set[str]] = defaultdict(set)

    for path in files:
        text = path.read_text(encoding="utf-8")
        for name in TYPE_RE.findall(text):
            type_to_files[name].append(path)
            type_members[name] |= declared_members(path)

    # Only our own types, and only those we can enumerate confidently.
    ours = {name: members for name, members in type_members.items() if members}

    problems: list[str] = []
    seen: set[tuple[str, str, str]] = set()

    for path in files:
        text = path.read_text(encoding="utf-8")
        for type_name, members in ours.items():
            pattern = re.compile(rf"(?<![\w.]){re.escape(type_name)}\.(\w+)")
            for match in pattern.finditer(text):
                member = match.group(1)
                if member in members or member in KNOWN:
                    continue
                # `LocalPlayer.RepeatMode`, `LyricsDocument.Source`: a nested
                # type, not a member. Upper-case means type reference.
                if member[:1].isupper():
                    continue
                key = (type_name, member, path.name)
                if key in seen:
                    continue
                seen.add(key)
                line = text[: match.start()].count("\n") + 1
                problems.append(
                    f"{path.relative_to(ROOT)}:{line}: {type_name}.{member} — not declared on {type_name}"
                )

    # NOTE: assignments to a `let` were attempted here and removed. A brace-based
    # scope model cannot tell an implicit-`self` property write (`current = nil`)
    # from an assignment to a local constant, and it desynchronises on braces
    # inside string interpolation. A checker that reports false positives gets
    # ignored, which is worse than no checker. The compiler catches this class in
    # one cycle; this file sticks to what it can prove.

    # Duplicate top-level declarations across the app tree.
    duplicates = {name: files_ for name, files_ in type_to_files.items() if len(files_) > 1}

    print(f"checked {len(files)} files, {len(ours)} own types")
    if duplicates:
        print("\nduplicate top-level declarations:")
        for name, paths in sorted(duplicates.items()):
            print(f"  {name}: " + ", ".join(str(p.relative_to(ROOT)) for p in paths))

    if problems:
        print(f"\npossibly unknown members ({len(problems)}):")
        for problem in sorted(problems):
            print("  " + problem)
        sys.exit(1)

    print("\nno unknown members found")
    if args.verbose:
        for name in sorted(ours):
            print(f"  {name}: {len(ours[name])} members")


if __name__ == "__main__":
    main()
