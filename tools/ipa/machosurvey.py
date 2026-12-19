#!/usr/bin/env python3
"""Static survey of an iOS app bundle: what it is built from and how it talks.

No macOS, no Xcode, no `otool`. Everything here is read out of the Mach-O
structures and the bundle's own files, so it runs anywhere Python does.

    python3 tools/ipa/machosurvey.py <file.ipa|file.tipa|file.deb|Payload/*.app>
    python3 tools/ipa/machosurvey.py --self-test

What it answers, in the order the report prints:

  * identity      bundle id, version, minimum iOS, device capabilities
  * structure     frameworks, extensions, localisations, asset catalogues
  * linkage       every dylib the binary loads, and the SDK/platform it was
                  built against
  * encryption    whether the executable is App Store-encrypted (cryptid)
  * vocabulary    URLs, API paths, identifiers and UI strings lifted from the
                  segments — the part that actually explains behaviour
  * signals       named technologies, matched against known markers

It reads, it does not disassemble: no decompiler, no code reconstruction.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import struct
import sys
import tempfile
import zipfile

# ---------------------------------------------------------------- Mach-O

MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA

LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x02
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
LC_ENCRYPTION_INFO_64 = 0x2C
LC_ID_DYLIB = 0x0D

PLATFORM_IOS = 2


def read_machos(data: bytes):
    """Yields (arch_name, offset) for each thin slice in a fat or thin binary."""
    magic = struct.unpack(">I", data[:4])[0]
    if magic in (FAT_MAGIC, FAT_CIGAM):
        count = struct.unpack(">I", data[8:12])[0]
        for index in range(count):
            entry = 12 + index * 20
            cputype, _sub, offset, _size, align = struct.unpack(">IIIII", data[entry:entry + 20])
            name = {0x0100000C: "arm64", 0x0200000C: "arm64e", 0x0000000C: "armv7"}.get(cputype, hex(cputype))
            yield name, offset
    else:
        yield "thin", 0


def parse_macho(data: bytes, offset: int) -> dict:
    header = data[offset:offset + 32]
    magic = struct.unpack("<I", header[:4])[0]
    if magic == MH_CIGAM_64:
        raise SystemExit("big-endian Mach-O is not supported (none of these are)")
    if magic != MH_MAGIC_64:
        raise SystemExit(f"not a 64-bit Mach-O at offset {offset}")
    _magic, cputype, _sub, _filetype, ncmds, _sizeofcmds, _flags, _res = struct.unpack(
        "<IiiIIIII", header)
    info = {
        "cputype": {0x0100000C: "arm64", 0x0200000C: "arm64e"}.get(cputype, hex(cputype)),
        "dylibs": [], "platform": None, "min_os": None, "sdk": None,
        "segments": [], "cryptid": None, "symbols": 0, "swift_symbols": 0,
    }

    cursor = offset + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", data[cursor:cursor + 8])
        body = data[cursor:cursor + size]
        if cmd == LC_SEGMENT_64:
            name = body[8:24].split(b"\x00")[0].decode("latin-1")
            vmaddr, vmsize, fileoff, filesize = struct.unpack("<QQQQ", body[24:56])
            sections = body[64:]
            sec_list = []
            for index in range((len(sections)) // 80):
                sect = sections[index * 80:(index + 1) * 80]
                sect_name = sect[0:16].split(b"\x00")[0].decode("latin-1")
                seg_name = sect[16:32].split(b"\x00")[0].decode("latin-1")
                _addr, sec_size = struct.unpack("<QQ", sect[32:48])
                file_off = struct.unpack("<I", sect[48:52])[0]
                if sec_size:
                    sec_list.append({"sect": sect_name, "seg": seg_name,
                                     "size": sec_size, "fileoff": file_off})
            info["segments"].append({"name": name, "vmsize": vmsize,
                                     "fileoff": fileoff, "filesize": filesize,
                                     "sections": sec_list})
        elif cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_ID_DYLIB):
            name_offset = struct.unpack("<I", body[8:12])[0]
            name = body[name_offset:].split(b"\x00")[0].decode("latin-1")
            if cmd != LC_ID_DYLIB:
                info["dylibs"].append(name)
        elif cmd == LC_BUILD_VERSION:
            platform, minos, sdk = struct.unpack("<III", body[8:20])
            info["platform"] = {2: "iOS", 1: "macOS", 6: "macCatalyst", 7: "iOS-Simulator"}.get(platform, str(platform))
            info["min_os"] = version_string(minos)
            info["sdk"] = version_string(sdk)
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            minos, sdk = struct.unpack("<II", body[8:16])
            info["platform"] = "iOS"
            info["min_os"] = version_string(minos)
            info["sdk"] = version_string(sdk)
        elif cmd == LC_ENCRYPTION_INFO_64:
            cryptid = struct.unpack("<I", body[16:20])[0]
            info["cryptid"] = cryptid
        elif cmd == LC_SYMTAB:
            symoff, nsyms, stroff, strsize = struct.unpack("<IIII", body[8:24])
            info["symbols"] = nsyms
            strings = data[stroff:stroff + strsize]
            swift = 0
            for index in range(nsyms):
                entry = symoff + index * 16
                strx = struct.unpack("<I", data[entry:entry + 4])[0]
                end = strings.find(b"\x00", strx)
                symbol = strings[strx:end] if end > 0 else b""
                if symbol.startswith((b"_$s", b"_$S")):
                    swift += 1
            info["swift_symbols"] = swift
        cursor += size
    return info


def version_string(bits: int) -> str:
    major = (bits >> 16) & 0xFFFF
    minor = (bits >> 8) & 0xFF
    patch = bits & 0xFF
    return f"{major}.{minor}.{patch}" if patch else f"{major}.{minor}"


# ---------------------------------------------------------------- strings

PRINTABLE = re.compile(rb"[\x20-\x7e]{5,}")
URL_RE = re.compile(r"https?://[^\s\"'<>\\]{6,120}")
PATH_RE = re.compile(r"^/api\.php|^/[a-z0-9_./-]{4,60}$", re.IGNORECASE)
INTERESTING = re.compile(
    r"(youtubei|ytmusic|music\.youtube|jiosaavn|saavn|googlevideo|"
    r"ytdl|innertube|po_token|visitorData|sigCipher|streamingData)", re.IGNORECASE)


def extract_strings(data: bytes, offset: int, length: int) -> list[str]:
    chunk = data[offset:offset + length]
    found = []
    for match in PRINTABLE.finditer(chunk):
        try:
            found.append(match.group().decode("utf-8", "ignore"))
        except Exception:
            continue
    return found


def segment_slice(data: bytes, macho_offset: int, segment: dict) -> bytes:
    start = macho_offset + segment["fileoff"]
    return data[start:start + segment["filesize"]]


# ---------------------------------------------------------------- bundle

def unpack(path: str, workdir: str) -> str:
    """Returns the path to the .app directory."""
    lower = path.lower()
    if lower.endswith((".ipa", ".tipa", ".zip")):
        with zipfile.ZipFile(path) as archive:
            archive.extractall(workdir)
    elif lower.endswith(".deb"):
        # a .deb is an ar archive: find data.tar.* and unpack it
        with open(path, "rb") as handle:
            blob = handle.read()
        position = 8
        while position < len(blob):
            name = blob[position:position + 16].strip().decode("latin-1")
            size = int(blob[position + 48:position + 58].strip() or b"0")
            body = blob[position + 60:position + 60 + size]
            if name.startswith("data.tar"):
                archive_path = os.path.join(workdir, name)
                with open(archive_path, "wb") as out:
                    out.write(body)
                shutil.unpack_archive(archive_path, workdir)
                break
            position += 60 + size + (size % 2)
    elif lower.endswith(".app"):
        return path
    else:
        raise SystemExit("expected .ipa, .tipa, .deb or a .app directory")

    for root, dirs, _files in os.walk(workdir):
        for directory in dirs:
            if directory.endswith(".app"):
                return os.path.join(root, directory)
    raise SystemExit("no .app inside the archive")


def info_plist(app_path: str) -> dict:
    path = os.path.join(app_path, "Info.plist")
    if not os.path.exists(path):
        return {}
    with open(path, "rb") as handle:
        return plistlib.load(handle)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("bundle", nargs="?")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--strings", type=int, default=400, help="how many interesting strings to print")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    if args.self_test:
        self_test()
        return
    if not args.bundle:
        parser.error("give a bundle, or --self-test")

    # A bare dylib or executable is surveyed directly: the interesting part of a
    # bundled framework is usually the binary, not the bundle around it.
    if os.path.isfile(args.bundle):
        with open(args.bundle, "rb") as handle:
            magic = handle.read(4)
        if magic in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"):
            report = survey_binary(args.bundle, args.strings)
            if args.json:
                print(json.dumps(report, indent=2))
            else:
                print_report(report)
            return

    with tempfile.TemporaryDirectory() as workdir:
        app_path = unpack(args.bundle, workdir)
        report = survey(app_path, args.strings)

    if args.json:
        print(json.dumps(report, indent=2))
        return
    print_report(report)


def survey_binary(path: str, string_limit: int) -> dict:
    """The Mach-O half of the report, for a single binary."""
    with open(path, "rb") as handle:
        data = handle.read()
    report = {
        "app": os.path.basename(path),
        "identity": {},
        "structure": {},
        "macho": {},
        "strings": {},
        "signals": {},
        "localised_ui": {},
    }
    interesting: set[str] = set()
    urls: set[str] = set()
    haystack: list[str] = []
    slices = list(read_machos(data))
    for name, offset in slices:
        report["macho"][name] = parse_macho(data, offset)
    for name, offset in slices[:1]:
        for segment in report["macho"][name]["segments"]:
            blob = segment_slice(data, offset, segment)
            for text in extract_strings(blob, 0, len(blob)):
                haystack.append(text[:120])
                if URL_RE.search(text):
                    urls.update(URL_RE.findall(text))
                if INTERESTING.search(text):
                    interesting.add(text[:160])
    report["strings"] = {"urls": sorted(urls)[:120],
                         "interesting": sorted(interesting)[:string_limit],
                         "count": len(interesting)}
    report["signals"] = detect_signals(haystack, urls)
    return report


def survey(app_path: str, string_limit: int) -> dict:
    plist = info_plist(app_path)
    executable_name = plist.get("CFBundleExecutable") or os.path.basename(app_path).replace(".app", "")
    binary_path = os.path.join(app_path, executable_name)

    frameworks = sorted(os.listdir(os.path.join(app_path, "Frameworks"))) if os.path.isdir(
        os.path.join(app_path, "Frameworks")) else []
    plugins = sorted(os.listdir(os.path.join(app_path, "PlugIns"))) if os.path.isdir(
        os.path.join(app_path, "PlugIns")) else []
    localisations = sorted({entry for entry in os.listdir(app_path) if entry.endswith(".lproj")})
    assets = sorted(entry for entry in os.listdir(app_path) if entry.endswith((".car", ".momd")))

    report = {
        "app": os.path.basename(app_path),
        "identity": {
            "bundle_id": plist.get("CFBundleIdentifier"),
            "version": plist.get("CFBundleShortVersionString"),
            "build": plist.get("CFBundleVersion"),
            "display_name": plist.get("CFBundleDisplayName") or plist.get("CFBundleName"),
            "minimum_ios": plist.get("MinimumOSVersion"),
            "sdk_built_against": plist.get("DTSDKName"),
            "xcode": plist.get("DTXcodeBuild") or plist.get("DTXcode"),
            "device_capabilities": plist.get("UIRequiredDeviceCapabilities"),
            "background_modes": plist.get("UIBackgroundModes"),
            "url_schemes": [entry.get("CFBundleURLSchemes") for entry in plist.get("CFBundleURLTypes", [])],
            "queries_schemes": plist.get("LSApplicationQueriesSchemes"),
            "document_types": bool(plist.get("CFBundleDocumentTypes")),
            "file_sharing": plist.get("UIFileSharingEnabled"),
        },
        "structure": {
            "frameworks": frameworks,
            "plugins": plugins,
            "localisations": localisations,
            "asset_catalogues": assets,
        },
        "macho": {},
        "strings": {},
        "signals": {},
        "localised_ui": {},
    }

    if os.path.exists(binary_path):
        with open(binary_path, "rb") as handle:
            data = handle.read()
        slices = list(read_machos(data))
        for name, offset in slices:
            report["macho"][name] = parse_macho(data, offset)

        # Strings come from every readable segment of the first slice.
        interesting: set[str] = set()
        urls: set[str] = set()
        haystack: list[str] = []
        for _name, offset in slices[:1]:
            parsed = report["macho"][_name]
            for segment in parsed["segments"]:
                blob = segment_slice(data, offset, segment)
                for text in extract_strings(blob, 0, len(blob)):
                    haystack.append(text[:120])
                    if URL_RE.search(text):
                        urls.update(URL_RE.findall(text))
                    if INTERESTING.search(text):
                        interesting.add(text[:160])

        report["strings"] = {
            "urls": sorted(urls)[:120],
            "interesting": sorted(interesting)[:string_limit],
            "count": len(interesting),
        }
        # Signals look at every string, not just the interesting ones: a
        # bundled `libavcodec.dylib` is evidence, and it is not a URL.
        report["signals"] = detect_signals(haystack, urls)

    # Localised strings are the cheapest look at the UI vocabulary.
    for entry in localisations:
        folder = os.path.join(app_path, entry)
        for name in os.listdir(folder):
            if name.endswith(".strings"):
                path = os.path.join(folder, name)
                try:
                    with open(path, "rb") as handle:
                        parsed_strings = plistlib.load(handle)
                    report["localised_ui"][entry] = dict(list(parsed_strings.items())[:80])
                except Exception:
                    continue
        break  # one language is enough to characterise the UI

    return report


SIGNAL_MARKERS = {
    "YouTube InnerTube": ["youtubei", "innertube", "streamingData", "visitorData"],
    "YouTube web/player": ["music.youtube", "youtube.com/watch", "googlevideo"],
    "JioSaavn": ["jiosaavn", "saavncdn", "saavn"],
    "FFmpeg (bundled)": ["ffmpeg", "libavcodec", "avcodec", "avformat"],
    "TagLib": ["taglib"],
    "Opus / ogg": ["opus", "ogg"],
    "Signalsmith Stretch": ["signalsmith", "stretch"],
    "WebKit content": ["webkit", "wkwebview"],
    "Local file playback": ["avaudioengine", "avaudioplayer", "avplayeritem", "avaudiofile"],
    "Audio session / background": ["avaudiosession", "mpnowplayinginfocenter"],
    "Download manager": ["urldownloadtask", "backgroundsession", "nsurlsessiondownload"],
    "Metadata reading": ["avmetadataitem", "commonmetadata", "vorbis"],
    "Lyrics": ["lrclib", "lyrics", "lrc"],
    "Audiobooks / chapters": ["chapter", "m4b", "audiobook"],
}


def detect_signals(strings: list[str], urls: set[str]) -> dict:
    haystack = " ".join(strings).lower() + " " + " ".join(urls).lower()
    return {
        name: sorted({marker for marker in markers if marker in haystack})
        for name, markers in SIGNAL_MARKERS.items()
        if any(marker in haystack for marker in markers)
    }


def print_report(report: dict) -> None:
    identity = report["identity"]
    print(f"\n=== {report['app']} ===")
    for key in ("display_name", "bundle_id", "version", "build", "minimum_ios",
                "sdk_built_against", "xcode", "background_modes",
                "device_capabilities", "file_sharing", "url_schemes"):
        value = identity.get(key)
        if value not in (None, [], {}):
            print(f"  {key:22} {value}")

    structure = report["structure"]
    for key in ("frameworks", "plugins", "asset_catalogues", "localisations"):
        if structure.get(key):
            print(f"  {key:22} {structure[key]}")

    for arch, macho in report["macho"].items():
        print(f"\n--- {arch}: {macho['cputype']}, {macho['platform']} min {macho['min_os']}, SDK {macho['sdk']}")
        if macho.get("cryptid") is not None:
            state = "encrypted (App Store)" if macho["cryptid"] else "decrypted"
            print(f"  encryption            {state}")
        print(f"  symbols               {macho['symbols']} ({macho['swift_symbols']} Swift)")
        big = sorted(macho["segments"], key=lambda segment: -segment["vmsize"])[:6]
        print("  segments              " + ", ".join(f"{s['name']}={s['vmsize'] // 1024}K" for s in big))
        system = [d for d in macho["dylibs"] if d.startswith("/usr/lib") or d.startswith("/System")]
        private = [d for d in macho["dylibs"] if d not in system]
        print(f"  system dylibs         {len(system)}")
        if private:
            print("  bundled/private dylibs")
            for entry in private:
                print(f"    {entry}")

    signals = report["signals"]
    if signals:
        print("\n--- signals")
        for name, markers in signals.items():
            print(f"  {name:26} {', '.join(markers)}")

    strings = report["strings"]
    if strings.get("urls"):
        print("\n--- urls")
        for url in strings["urls"][:40]:
            print(f"  {url}")
    if strings.get("interesting"):
        print(f"\n--- vocabulary ({strings['count']} matched, first {len(strings['interesting'])})")
        for text in strings["interesting"][:120]:
            print(f"  {text}")

    ui = report.get("localised_ui") or {}
    for language, entries in ui.items():
        print(f"\n--- UI strings ({language}, {len(entries)})")
        for key, value in list(entries.items())[:60]:
            print(f"  {key} = {value}")


def self_test() -> None:
    """Builds a minimal Mach-O in memory and parses it: proves the reader works
    without needing a real binary in this environment."""
    dylib = b"/usr/lib/libSystem.B.dylib\x00"
    lc_load = struct.pack("<IIIIII", LC_LOAD_DYLIB, 24 + len(dylib), 24, 0, 0, 0) + dylib
    lc_build = struct.pack("<IIIIII", LC_BUILD_VERSION, 24, PLATFORM_IOS,
                           (15 << 16), (17 << 16) | (2 << 8), 0)
    lc_seg = struct.pack("<II16sQQQQiiII", LC_SEGMENT_64, 72, b"__TEXT\x00".ljust(16, b"\x00"),
                         0, 4096, 0, 4096, 5, 5, 0, 0)

    header = struct.pack("<IiiIIIII", MH_MAGIC_64, 0x0100000C, 0, 2, 3, len(lc_load) + len(lc_build) + len(lc_seg), 0, 0)
    payload = header + lc_load + lc_build + lc_seg
    data = payload.ljust(4096, b"\x00")

    parsed = parse_macho(data, 0)
    assert parsed["cputype"] == "arm64", parsed
    assert parsed["platform"] == "iOS", parsed
    assert parsed["min_os"] == "15.0", parsed
    assert parsed["sdk"] == "17.2", parsed
    assert any("libSystem" in entry for entry in parsed["dylibs"]), parsed
    assert parsed["segments"][0]["name"] == "__TEXT", parsed

    version = version_string((15 << 16) | (4 << 8) | 1)
    assert version == "15.4.1", version
    print("self-test: Mach-O reader OK (arm64, iOS 15.0, SDK 17.2, dylibs, segments)")


if __name__ == "__main__":
    main()
