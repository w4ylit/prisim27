# Porting the donor tree

`Prism/Donor/` is vendored BitChord code (`tools/donor_import.py`). It is **not
in the build**: `Prism/project.yml` lists `App`, `Compat` and the asset catalog
only. The donor is written for iOS 17 and this app targets iOS 15, so compiling
all 51 files at once cost 74 errors on the first build that reached the
compiler — every one of them in code the UI does not call yet.

Port **one module at a time**: copy or adapt the files you need, fix the items
below that apply, and add the file path to `sources:` in `Prism/project.yml`
only when the UI actually uses it. That way each build validates a small diff.

## The measured taxonomy

From the first build that compiled (`run_unit_tests.log (7)`, 76 primary
errors: 74 donor, 2 ours — ours are fixed).

| Error | Count | Where | What it means |
|---|---|---|---|
| `'ObservationIgnored()' is only available in iOS 17.0 or newer` | **51** | `PlaybackQueueController`, `AppSettings` | Stored properties marked to keep the Observation macro out of them. `Compat/Observation.swift` already provides a no-op registrar, so the attribute can simply be **deleted** in a port — nothing observes these properties in our app |
| `'appending(path:directoryHint:)'` iOS 16 | 6 | `JSONFileStore`, `DiagnosticLog`, `SearchHistory` | Swap for `appendingPathComponent(_:)` |
| `cannot be declared public because ... uses an internal type` | 7 | `Autoplay`, `SleepTimer`, `PlaybackQualityCeiling` | `public` members whose parameter types are internal `Compat` types. One module, so **strip `public`** rather than widening the compat types |
| `'path(percentEncoded:)'` iOS 16 | 2 | `Song`, `TrackLog` | Use `.path` |
| `'applicationSupportDirectory'` iOS 16 | 2 | `JSONFileStore` | Use `.libraryDirectory`, append `"Application Support"`, create on demand. Our music lives in Documents; this is the donor's own JSON store |
| `enum 'CompatClock' is internal and cannot be referenced from a default argument` | 1 | `SleepTimer` | Make the `Compat` types `public`, or drop the default argument |
| reference to property `lock` / `directSource` in closure requires explicit `self` | 2 | `PlaybackQueueController` | Add `self.` — the closures are escaping |
| call to `setCeilings` in closure requires explicit `self` | 1 | `PlaybackQualityCeiling` | Add `self.` |
| `'Regex'` iOS 16 | 1 | `JSONFileStore` | `NSRegularExpression` or plain string work; regex literals are out at this floor |

## Module order

1. **`PlaybackQueue/`** — queue, shuffle, history, sleep timer. 49 of the 74
   errors are here, almost all `@ObservationIgnored` plus the two `self`
   captures. Port it as a unit; its files reference each other.
2. **`PlaybackPolicy/`** — the quality ceiling (one file, 3 errors).
3. **`BitChordCore/`** — settings, models, JSON store, diagnostics. Our
   `AppState`/`LocalLibrary` already cover the local-file model layer.
4. **`UI/`** — not planned. The player is ours; BitChord's is the reference.

## Rules that survive every port

- Never copy from `btopn/Kaset-iOS` (no licence). The donor is GPL-3.0, personal use only.
- Rewrite, do not re-vendor: the point is code that compiles at iOS 15 against our engine.
- `tools/audit_api.py` catches unknown members; it cannot catch availability errors, so check each API you touch against its iOS version.
- Duplicate top-level names are fatal: before adding a donor file, confirm its types do not already exist in `App/`.
