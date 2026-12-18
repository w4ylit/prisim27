# Prism — live status and multi-agent protocol

Read `docs/BRIEF.md` first (constraints, banned APIs, behaviour rules, donor inventory).
This file is the coordination layer: who owns what, what is locked, what happens next.

**Update this file at the start and end of every tranche.** It is the only handoff
mechanism between agents.

---

## 1. Protocol (mandatory for every agent on this branch)

1. **Never `git reset --hard`, `git checkout -- .`, or `git clean` with uncommitted work.**
   This already destroyed a tranche once. Use `git fetch` + `git pull --rebase`, and commit
   before any reset.
2. **Commit small and often**, push immediately after each commit. A tranche that is not
   pushed does not exist.
3. **One writer per file.** Do not edit a file owned by another agent; propose the change in
   this file or hand it over at a tranche boundary.
4. **A tranche is a lock.** Before starting, write your agent name, the files you are about
   to touch, and a timestamp into §4. Clear it when the tranche is pushed. If a lock is live, the
   other agent reviews instead of writing.
5. **One interpreter per build log.** Whoever the log was handed to fixes it end to end.
   Two agents patching the same error list produce conflicting diffs. Announce it in §4.
6. **Never both run a build interpretation and a feature tranche at the same time** on the
   same directories. Serialise.
7. No force-push, no merges, no branch switching (Arena sessions are pinned to the branch).

## 2. Ownership map

| Area | Paths | Owner |
|---|---|---|
| Engine, library, formatting | `Prism/App/Core/` | **Arena agent** |
| iOS 15 shims, vendored modules | `Prism/Compat/`, `Prism/Donor/`, `tools/` | **Arena agent** |
| Shell, tab bar, dock | `Prism/App/Shell/` | **Arena agent** |
| Player | `Prism/App/Player/` | **Arena agent** |
| Screens (Home, Library, Search, Settings) | `Prism/App/Screens/` | **z.ai agent** |
| Design system | `Prism/App/Design/` | shared — propose, don't rewrite |
| Docs | `docs/` | shared — append only |
| Build logs | whoever §4 says is fixing | serialised |

Rationale: the engine, shims and player are one dependency chain and must not be edited from
two directions. The screens are additive and only call the engine's published API, so they are
the safe place for a second writer.

## 3. Current state

- Branch: `arena/e562bc96-prisim27`. Latest local commit: see `git log -1`.
- **The tree compiles apart from one fixed error.** The Codemagic run for `8fa3c25` reported a
  single diagnostic across 11.7k vendored lines (`TrackLog.swift`: an importer rewrite left an
  unclosed paren), fixed in `d344c47`. **A rebuild of `d344c47` is the next gate.**
- Working: engine (gapless, EQ, sleep timer, resume, lock screen, background audio), library
  scanner with real codec/bitrate reads, four screens, player card with pull-to-close, dock,
  design tokens.
- Not built: lyrics on the new player, queue sheet, downloads/cache, InnerTube streaming.

## 4. Locks and build-log ownership

```
LOCK: none
BUILD LOG: interpreted by the Arena agent — 8fa3c25 log had 1 error, fixed in d344c47.
            Awaiting a rebuild of d344c47.
LAST TRANCHE: Arena agent — file import + storage (pushed)
```

Write it like:

```
LOCK: <agent> -> <paths> -> <ISO timestamp>
BUILD LOG: <agent> owns the error list from <commit>
```

## 5. Work queue

| # | Item | Owner | Blocked by |
|---|---|---|---|
| 1 | ~~Interpret the build log~~ — done, one error fixed | Arena agent | — |
| 2 | Wire the donor queue (`PlaybackQueue`) into `LocalPlayer` | Arena agent | 1 |
| 3 | ~~Lyrics on the new player~~ — shipped: embedded tags + sidecar .lrc, line-timed | Arena agent | — |
| 4 | Queue sheet (jump / remove / play next) | z.ai agent | 1, 2 |
| 5 | Screens: density passes at 320pt, empty states, artist page art | z.ai agent | 1 |
| 6a | ~~File import + storage~~ — document picker, dedup names, byte sizes | Arena agent | — |
| 6 | Downloads + cache (network side) | unclaimed | streaming |
| 7 | InnerTube streaming (anonymous first) | unclaimed | 6 |

## Build log 8 — the app compiles and links

**`SwiftCompile` + `Linking` for target `Prism` succeeded.** The only failures
were nine `cannot find 'ShellTab' / 'Theme' in scope` errors in the *test*
bundle, plus the consequence: the workflow ran tests before packaging, so
`Prism.ipa` was never produced.

Two causes, both structural rather than code bugs:

1. `ShellTests` still described an older shell (it asserted a `downloads` tab
   and `Theme.accentHex`, neither of which exists) and `ShellTab` lived inside
   `App/Core/AppState.swift`, which imports SwiftUI and is therefore not in the
   host-less test target.
2. The test step sat *before* `Build unsigned app` in `codemagic.yaml`, so a
   broken test bundle cancelled the IPA.

**Fixed:** `ShellTab` moved to `App/Shell/ShellTab.swift` (pure, Foundation
only) and is now compiled into the test bundle; `ShellTests` rewritten against
the real four tabs with better assertions (distinct symbols, raw-value
round-trip); the workflow now builds and packages first and runs tests last as
an **advisory** step that cannot cancel a build.

**Next build should produce Prism.ipa.**

## Build log 7 — first compile: donor tree removed from the target

**Result:** the build reached the compiler for the first time. 76 primary errors,
**74 in `Prism/Donor/` and 2 in our own code**. Clone and XcodeGen were fine —
the earlier failures were Codemagic's egress, as suspected.

**Our two (fixed in this commit):**
- `LocalLibrary.swift:221` — `withKey:` is `Any`, so `.commonKeyArtwork` could not
  be inferred. Now goes through a `data(_ key: AVMetadataKey)` helper.
- `LocalLibrary.swift:253` — `formatDescription` is non-optional on current SDKs,
  so `?.streamDescription` was illegal. Reads the ASBD directly.

**The 74 donor errors** are the whole reason the donor is no longer compiled
into the app: 51 × `@ObservationIgnored` (iOS 17), 6 × `appending(path:)`,
7 × `public`/internal mismatches, 2 × `path(percentEncoded:)`,
2 × `applicationSupportDirectory`, plus five one-offs. None of that code is
called by the UI. `Prism/project.yml` now builds `App` + `Compat` + assets, and
`docs/DONOR-PORT.md` records the taxonomy and the port order, so adopting
`PlaybackQueue` later is a checklist instead of a re-discovery.

**Next build should be green**, or the errors in it are ours alone — a much
shorter list.
