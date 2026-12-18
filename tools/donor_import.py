#!/usr/bin/env python3
"""Import a BitChordKit module into Prism's iOS 15 target.

The donor ships as separate SwiftPM modules that all compile as one app target
here, so this rewrites module boundaries (drops cross-module imports), downlevels
the post-iOS-15 API surface, and reports anything it could not translate.

Usage:
    python3 tools/donor_import.py <module> [<module> ...] --source DIR [--dry-run]

Each module lands in Prism/Donor/<Module>/ preserving the donor's file layout.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEST_ROOT = ROOT / "Prism" / "Donor"

MODULES = [
    "BitChordCore", "InnerTube", "StreamResolution", "PlaybackQueue", "AudioDSP",
    "AudioCache", "PlaybackPolicy", "Playback", "Automix", "Lyrics", "Downloads",
    "Sources", "NetworkLibrary", "ListenTogether", "Integrations", "Replay",
    "Canvas", "Theming",
]

# `import BitChordCore` / `import PlaybackQueue` … become nothing: one target.
MODULE_IMPORT = re.compile(
    r"^import (?:" + "|".join(MODULES) + r")\s*$\n?", re.MULTILINE
)

# iOS 16/17 Observation framework.
OBSERVATION_IMPORT = re.compile(r"^import Observation\s*$\n?", re.MULTILINE)

# Donor API → iOS 15 shim. Ordered: longest first so prefixes win.
REWRITES: list[tuple[re.Pattern[str], str, str]] = [
    # Monotonic clock + duration (Prism/Compat/CompatClock.swift)
    (re.compile(r"\bContinuousClock\.Instant\b"), "CompatClock.Instant", "clock"),
    # `ContinuousClock.now - someInstant` cannot be rewritten mechanically: the
    # end of the expression is unknown, so a substitution leaves an unclosed
    # paren. It is reported below and fixed by hand.
    (re.compile(r"\bContinuousClock\.now\b"), "CompatClock.now", "clock"),
    (re.compile(r"\bSuspendingClock\b"), "CompatClock", "clock"),
    (re.compile(r"\bDuration\b"), "CompatDuration", "clock"),
    (re.compile(r"\.seconds\((\d+)\)"), r".seconds(\1)", "clock"),
    # Task.sleep(for:) is iOS 16+.
    (re.compile(r"Task\.sleep\(for:\s*"), "Task.sleep(compat: ", "concurrency"),
    (re.compile(r",\s*clock:\s*\.continuous\s*\)"), ")", "concurrency"),
    (re.compile(r",\s*clock:\s*\.suspending\s*\)"), ")", "concurrency"),
    (re.compile(r",\s*tolerance:\s*[^)]*\)"), ")", "concurrency"),
]

# Attributes/properties that only exist with the Observation macro.
ATTRIBUTE_DROPS = ["@Observable", "@ObservationIgnored", "@ObservationTracked"]

# Things we know we cannot translate, reported so they get hand-written.
RISK_PATTERNS = [
    (re.compile(r"\bContinuousClock\.now\s*-"), "ContinuousClock.now subtraction — rewrite to CompatClock.elapsed(since:) by hand"),
    (re.compile(r"\bwithObservationTracking\b"), "@Observable tracking loop"),
    (re.compile(r"\bObservations\b"), "Observations sequence"),
    (re.compile(r"\b@Bindable\b"), "@Bindable (needs ObservableObject bridge)"),
    (re.compile(r"\bObservableObject\b"), "already ObservableObject"),
    (re.compile(r"\bString\(localized:"), "String(localized:) (iOS 15 ok but needs catalog)"),
    (re.compile(r"\bAttributedString\b"), "AttributedString (iOS 15 ok, markdown run only)"),
    (re.compile(r"\bfileprivate\s+let\s+logger\b"), None),
    (re.compile(r"#available"), "availability check"),
    (re.compile(r"\bimport (?!Foundation|Swift|Network|Security|os|UIKit|AVFoundation|MediaPlayer|Combine|CryptoKit|CommonCrypto|Darwin|Accelerate|CoreGraphics|QuartzCore)\w+"), "foreign import"),
]

# `@Observable final class X {` → `final class X {`; the class becomes a plain
# model. Prism mirrors what the UI needs through ObservableObject adapters.
CLASS_DECL = re.compile(
    r"^(?P<indent>[ \t]*)(?P<visibility>public |internal |open )?(?P<final>final )?class (?P<name>\w+)",
    re.MULTILINE,
)


def rewrite_source(text: str) -> tuple[str, list[str]]:
    notes: list[str] = []
    original = text

    text, n = MODULE_IMPORT.subn("", text)
    if n:
        notes.append(f"dropped {n} cross-module import(s)")
    text, n = OBSERVATION_IMPORT.subn("", text)
    if n:
        notes.append("dropped `import Observation`")

    for attr in ATTRIBUTE_DROPS:
        if attr in text:
            text = re.sub(r"^[ \t]*" + re.escape(attr) + r"[ \t]*$\n?", "", text, flags=re.MULTILINE)
            notes.append(f"stripped {attr}")

    for pattern, replacement, tag in REWRITES:
        text, n = pattern.subn(replacement, text)
        if n:
            notes.append(f"{tag}: {n}× {pattern.pattern} → {replacement.strip()}")

    # Collapse blank runs left behind by removed lines/imports.
    text = re.sub(r"\n{3,}", "\n\n", text).lstrip("\n")
    if text != original and not text.endswith("\n"):
        text += "\n"
    return text, notes


def scan_risks(path: Path, text: str) -> list[str]:
    found = []
    for ln, line in enumerate(text.splitlines(), 1):
        stripped = line.lstrip()
        if stripped.startswith("//") or stripped.startswith("///"):
            continue
        for pattern, label in RISK_PATTERNS:
            if label and pattern.search(line):
                found.append(f"{path.name}:{ln}: {label} — {line.strip()[:110]}")
                break
    return found


def import_module(module: str, source: Path, dry_run: bool) -> dict:
    src_dir = source / module
    if not src_dir.is_dir():
        sys.exit(f"no such donor module: {src_dir}")

    dest_dir = DEST_ROOT / module
    files = sorted(src_dir.rglob("*.swift"))
    notes: list[str] = []
    risks: list[str] = []
    lines = 0

    for path in files:
        raw = path.read_text(encoding="utf-8")
        text, file_notes = rewrite_source(raw)
        lines += text.count("\n")
        notes.extend(f"{path.relative_to(src_dir)}: {note}" for note in file_notes)
        risks.extend(scan_risks(path, text))

        if not dry_run:
            target = dest_dir / path.relative_to(src_dir)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")

    return {
        "module": module,
        "files": len(files),
        "lines": lines,
        "notes": notes,
        "risks": risks,
        "dest": dest_dir,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("modules", nargs="+")
    parser.add_argument("--source", required=True, help="donor BitChordKit/Sources directory")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--report", help="write a markdown report here")
    args = parser.parse_args()

    source = Path(args.source).expanduser().resolve()
    results = [import_module(m, source, args.dry_run) for m in args.modules]

    report: list[str] = []
    total_files = sum(r["files"] for r in results)
    total_lines = sum(r["lines"] for r in results)
    print(f"{'DRY RUN — ' if args.dry_run else ''}{total_files} files, {total_lines} lines")

    report.append("# Donor import report\n")
    report.append(f"`{'DRY RUN' if args.dry_run else 'written'}` — {total_files} files, {total_lines} lines.\n")

    for result in results:
        print(f"\n== {result['module']}: {result['files']} files, {result['lines']} lines")
        report.append(f"\n## {result['module']} — {result['files']} files, {result['lines']} lines\n")
        if result["notes"]:
            print("  rewrites:")
            report.append("Rewrites:\n")
            for note in result["notes"][:40]:
                print(f"    {note}")
                report.append(f"- {note}")
            if len(result["notes"]) > 40:
                report.append(f"- … {len(result['notes']) - 40} more")
        if result["risks"]:
            print(f"  NEEDS HAND-WORK ({len(result['risks'])}):")
            report.append(f"\nNeeds hand-work ({len(result['risks'])}):\n")
            for risk in result["risks"][:60]:
                print(f"    {risk}")
                report.append(f"- `{risk}`")
            if len(result["risks"]) > 60:
                report.append(f"- … {len(result['risks']) - 60} more")
        else:
            print("  no unmatched API surface")
            report.append("No unmatched API surface.\n")

    if args.report:
        Path(args.report).write_text("\n".join(report) + "\n", encoding="utf-8")
        print(f"\nreport → {args.report}")


if __name__ == "__main__":
    main()
