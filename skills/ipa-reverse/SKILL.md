# Skill: reading a closed-source iOS app

Crest has no source. Its IPA does, in fact, explain a great deal — the deployment
target, the frameworks, the API hosts, the UI vocabulary — without a single line of
decompiled code. This skill is that workflow, and `tools/ipa/machosurvey.py` is the
tool.

## Why bother

Three questions a closed app answers better than any blog post:

1. **How does it stay on iOS 15?** Deployment target, SDK, and which frameworks are
   weak-linked versus bundled tell you whether it ships FFmpeg or leans on the system.
2. **Where does the audio come from?** API hosts and paths are string literals in
   `__TEXT`. `youtubei/v1/player` means InnerTube; `saavncdn` means JioSaavn; the
   presence of `po_token` / `visitorData` means attestation.
3. **What is the UI called?** `.lproj/*.strings` is the app's own wording. That is
   the shortest path to matching someone's information architecture.

## Running it

```
python3 tools/ipa/machosurvey.py /path/to/App.ipa      # or .tipa, .deb, or a .app
python3 tools/ipa/machosurvey.py App.ipa --json        # machine-readable
python3 tools/ipa/machosurvey.py --self-test           # proves the reader works
```

It needs nothing but Python 3: no Xcode, no `otool`, no `nm`, no decompiler.

## What it can and cannot see

| Can | Cannot |
|---|---|
| Bundle identity, min iOS, SDK, capabilities, URL schemes | Anything inside encrypted code |
| Every linked dylib, and which are bundled vs system | Swift function bodies (no disassembly) |
| Segment map and sizes | Class hierarchies beyond what names leak |
| String literals: URLs, API paths, UI vocabulary, framework markers | Anything the compiler inlined into constants |
| `.lproj` UI strings, asset catalogues, extensions | Encrypted/obfuscated string tables |

**`cryptid` matters.** An App Store binary is FairPlay-encrypted; its `__TEXT` is
noise. Sideload/TrollStore builds from a release page are already decrypted, which is
exactly the case here. The report prints the cryptid state so you know which answer
you are reading.

## The rules

- **Understanding, not transplanting.** Read the API hosts, the framework choice, the
  UI wording. Do not lift decompiled code into Prism: it is unlicensed, and its
  structure is somebody else's mistakes.
- **Personal use only.** Same standing rule as the rest of this project.
- Findings go into `docs/`, with the app version they came from. An IPA analysis is a
  snapshot, not a fact: the next release changes it.

## Practical notes learned the hard way

- Release assets (`release-assets.githubusercontent.com`) are outside this sandbox's
  allowlist. Fetching an IPA here fails with a 302 and zero bytes — the file has to be
  uploaded to the session instead.
- A `.deb` from some repos is an `ar` archive containing `data.tar.*`; the tool
  unpacks that too, so Pacman-style releases are workable without an IPA.
- Segment sizes are virtual, not file sizes. A `__TEXT` reported as `0K` in a tiny
  fixture is honest; a real app shows tens of megabytes.
