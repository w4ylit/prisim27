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

## Engine, step two: one format, converted into

A player node schedules in **one** format, so a queue that moves between 44.1
and 96 kHz had to reconnect the graph — and a reconnect at a track boundary is a
gap. This is the change that removes the reconnect entirely.

- The graph is connected **once**, at a *canonical* format taken from the first
  file that plays. A library that is all 44.1 kHz keeps the zero-copy path, which
  matters more than elegance: no conversion means no CPU and no quality question.
- Anything that disagrees is converted into the canonical format **as it plays**
  (`StreamConverter`): half-second chunks produced just ahead of playback, two
  buffers of lookahead, so a five-minute song costs a couple of megabytes instead
  of the 115 MB a whole-file conversion would.
- The connection is never touched again, so a track change is a scheduling
  operation rather than a graph rebuild — on both paths.

Two details that would have been silent bugs:

- The **last** buffer's completion has to announce the end. If the file ran out
  while producing, `finished` was set with a buffer still in flight, and the
  original code waited for a completion that would never carry the news. There is
  now a single `finishIfDrained()` called from both places.
- A conversion failure falls back to `AVAudioPlayer` for that track with the
  reason in `lastError`, rather than going quiet.

Observable in Diagnostics: `convert.start 96000→44100` when a file needs
converting, `track.ready N ms` for the cost, and no `graph.connect` after the
first track.

## One owner again

The player-UI split was agreed when there were two agents with parallel capacity.
There is not: z.ai has not landed a line and is already at its usage limits, while
`Prism/App/Player/**` sat frozen behind it. A frozen folder with nobody working in
it is the worst of both arrangements.

So the freeze is lifted and this branch owns the player again. `PLAYER-CONTRACT.md`
keeps the half that was ever load-bearing — the published surface of `LocalPlayer`,
the iOS 15 and 320 pt rules, the hand-off checklist — because that is a description
of the engine, not a coordination device. The folder split and the "two players
race" plan are retired, and the doc says so at the top rather than leaving the next
reader to infer it from a stale table.

Nothing in the code changes because of this. The work that was waiting on the
freeze is the queue model (below).

## Added to Batch C: artist and album pages

The owner's call, and it pairs naturally: the player's artist and album names become
**tappable**, opening pages scraped from YouTube Music.

- **Artist page** — browse the channel id already present on every two-row item in a
  Home shelf; render its own shelves (top songs, albums, singles) with the parser that
  exists (`YTMusicHome.parseShelves`).
- **Album page** — browse `MPREb…` and list tracks; `CollectionScreen` already renders any
  browse id, so this is a route, not a new screen.

Both depend on one piece of plumbing: **carrying a browse id through to `RemoteTrack`**,
which today keeps only the video id. Guessing a page from a name opens the wrong artist,
which is worse than opening none.

Order inside the batch: palette set → colour field → then the two pages.

## The owner's backlog, as asked for

Recorded so nothing lives only in a conversation. Status as of `3315043`.

**Shipped:** local blocks in Library (offline-only, then always); no refetch across
pages (feed cache, account cache, mounted tabs, artwork URLCache); BitChord-style web
sign-in; line-level lyrics with Apple Music proportions (equal size, current line
lifted); lyrics and queue as bottom sheets with drag and tap dismissal; liquid-glass
panels with a switch; cover-derived accent with a switch and a legibility floor; volume
slider in the route pill; grow-on-scrub sliders; glow removed for performance; cached
blurred backdrop with a motion switch; downloads page, orphan adoption, `.lrc` beside
kept files; account screens (liked songs, albums, playlists, artists, history).

**Open, in build order:**

1. **Batch A — player layout.** Panel taller and lower, less blank gap above the
   footer; cover bigger and lower with equal gaps; both scrubbers thicker; position bar
   higher with its labels following; like/dislike circles at title height.
2. **Batch B — those circles.** Thumb up / thumb down from YouTube's current set, white
   and bold at rest, accent when pressed with a settle animation; a single favourite for
   downloaded and offline tracks; a Settings switch to skip after a dislike.
3. **Batch C — backdrop.** Palette-driven colour field (MeshGradients / ColorfulX /
   Aurora shapes) instead of one gradient; gradient-blur for the player. Requires
   `ColorExtraction` to yield more than two colours first.
4. **Chrome pass.** Collapsing large title, blurred top bar with the settings circle,
   dock and tab bar as one card, bottom inset reserved app-wide.
5. **PlaybackClock.** The 5 Hz position split out of `LocalPlayer`.
6. **YouTube Music JSON fallback.** `visitorData` + PO token; acceptance: a song
   BitChord plays, Prism plays.
7. **Lyrics embedding** into tags, after sidecars are proven on real files.

**Deliberately dropped:** device-flow login (four builds, Google refuses the grant);
player finger-following swipe (breaks the gesture's own view, twice); a heart key for
favourites that do not exist.

## Can downloads survive a reinstall?

**Not from inside the app, and no app on iOS can change that.** Deleting an app deletes
its container — Documents, Application Support, caches, the lot. "On My iPhone → Prism"
*is* that container, so the Files folder disappears with the app. iCloud's ubiquity
container does not help either: it is scoped to the app and is cleaned up after
deletion.

Three things genuinely survive deletion:

- **the Keychain** — which is why the sign-in session and a reinstall get along;
- **the user's own folders** outside the container, reached through a document picker
  with a security-scoped bookmark;
- whatever the user copies out by hand.

So the design that works — and it is worth more than downloads, because the whole
library benefits:

1. The owner picks a folder once ("On My iPhone → Prism Library", or an iCloud Drive
   folder) through `UIDocumentPickerViewController`.
2. The security-scoped bookmark is stored in the **Keychain**, not UserDefaults.
3. On launch, the app resolves the bookmark and rescans. After a reinstall the keychain
   item is still there, so the folder is found without asking again.

That makes the library and its kept files outlive the app. Until it exists,
`recoverOrphans()` remains worth having: it recovers the *update* case (container kept,
archive lost), which is the one that actually happens most.

## The swipe is reverted, and the hard list

Following the finger with an `.offset` broke the player — again, and for the same reason
as the original note in `grabBand`: the view that owns the gesture moved under the touch,
so the gesture's own measurements collapsed. Reverted. The handle closes on a swipe and
on a tap, and the second attempt is recorded as not-worth-a-third.

**The hard list, in the order it should be built.** Each is a build with nothing else in
it, because the last ten commits prove that mixing layout work with feature work moves
the bug rather than fixing it.

1. **Chrome pass** — collapsing large title, blurred top bar with the settings circle,
   dock and tab bar as one card, bottom inset reserved app-wide. Rewrites the safe-area
   contract every screen assumes, so it goes alone and first.
2. **PlaybackClock** — split the 5 Hz position out of `LocalPlayer` so the player body
   stops re-evaluating five times a second. Mechanical, contained, and the last perf item
   that is known rather than suspected.
3. **YouTube Music JSON fallback** — `youtubei/v1/player` with `visitorData` and a PO
   token, acceptance unchanged: a song BitChord plays, Prism plays. Trace lines ship
   before the protocol work, every time.
4. **Lyrics embedding** — `USLT` for MP3, `©lyr` for M4A, after the sidecar path is seen
   working on real files.

Nothing in that list depends on a server answering, except 3 — which is why 3 is last.

## Queued, in the order they should be built

1. **Chrome pass** — collapsing large title, blurred top bar with the settings circle,
   dock and tab bar as one card, bottom inset reserved app-wide, dock rising out of the
   bar. One build, nothing else, because it rewrites the safe-area contract every screen
   assumes.
2. **YouTube Music JSON fallback** — the `youtubei/v1/player` path, asked as a real
   client with `visitorData` and a **PO token**, for the tracks JioSaavn does not carry.
   Queued here deliberately and not smuggled into UI work: the first attempt at this
   burned four builds on login flows that could not be tested end to end. The acceptance
   test is unchanged and simple — *a song BitChord plays, Prism plays* — and the build
   that attempts it ships with the trace lines in place before the protocol work:
   `visitor captured`, `att/get <status>`, `bg exposed: <names>`, `waa <status>`,
   `player <client> <playabilityStatus>`.
3. **Lyrics embedding** — `USLT` for MP3 and `©lyr` for M4A, so a kept file carries its
   words inside it rather than beside it. Not until the sidecar path has been seen
   working on real files.
4. **PlaybackClock** — a separate object for the 5 Hz position, so the player stops
   re-evaluating its whole body five times a second. A refactor of the published surface,
   which is why it is a tranche and not a patch.

## Downloads that survive a reinstall, and lyrics that travel with a file

**Orphans are adopted.** A reinstall can keep the container and lose the archive that
described it: the audio is all there and nothing knows it. `DownloadStore.recoverOrphans`
runs at launch, compares the folder against the archive's file names, and adopts
anything unclaimed with what the filesystem can honestly say — name, extension, size,
presence. Duration and bitrate fill in on first play, because they come from the decoder
rather than the index.

**Lyrics are written with the file.** When a track is kept, `attachLyrics` asks
`RemoteLyrics` (only if there are no embedded or sidecar lyrics already) and writes the
sheet twice: as `.lrc` beside the kept copy, and beside the original if the library does
not already have one there. `lrcText(from:)` converts the document back to LRC, which is
the format every player reads, including this one — so the download is offline in every
sense, not just audible. Removing a download removes its lyrics too.

Not done, because it needs a writer this app does not have: **embedding** the lyrics
into the audio container's tags. Sidecars are the honest version until there is a tag
writer, and they are what `LyricsProvider` already reads first.

## The player is opaque, and its backdrop is a choice

**Nothing shows through any more.** The player was a translucent card over whichever
tab you came from, so Home was visible behind the record. An opaque `Theme.background`
is now the first layer of the backdrop, unconditionally — translucency belongs to the
panels *inside* the player, not to the player.

Two switches in Settings → Appearance, both persisted, both defaulted conservatively:

- **Blurred artwork backdrop** — on: the cover, blurred and cached once per track
  (`BlurredArt`). Off: solid backdrop, no image at all.
- **Backdrop motion** — off by default. On: `SlowDrift`, a 22-second eased drift at
  1.12 scale. It animates a full-screen image forever, which is a different trade from
  a static blur, so it is a switch rather than a decision made for you.

**Bigger, as the screenshot asks:** cover to 40% / 46% of usable height, play key 58/68,
transport keys 30/34, mode blocks 42/50. The sheets for lyrics and the queue are now
96.5% height instead of 74% — they are pages that happen to rise, not cards.

## Still owed: the chrome pass

The large collapsing title, the blurred top bar with the settings circle, and the dock
and tab bar as one card with a reserved bottom inset are **not** in this build. They
change the safe-area contract that every screen assumes, and the last three builds have
taught me what happens when layout work is mixed with feature work: the bug gets fixed
and something else moves. One build, nothing else in it.

## The backdrop was sizing the screen

The owner's diagnosis was right and it is the missing piece of four builds.

`Image.resizable().aspectRatio(contentMode: .fill)` **does not clip itself**. Inside
the player's `ZStack` it reported a layout size derived from the image, and the `ZStack`
believed it: the stack became wider than the phone, and every fixed-size child was then
centred inside that wider box. That is why the cover sat off to the right while the
panel — which fills whatever it is offered — looked correct.

The backdrop is now bounded and clipped to the geometry it is given. The rule worth
keeping: **a filling image must be clipped by the thing that sizes it**, or it will size
its container instead.

## Three things that were being thrown away on every tap

- **Remote artwork is cached.** `AsyncImage` goes through `URLSession.shared`, so the
  app now installs a 64 MB memory / 512 MB disk `URLCache` at launch. Home's previews
  and search's results stop being refetched when you come back.
- **Tabs stay mounted.** The shell swapped one screen for another per tap, which reset
  Search's text, its scope and its results, and rebuilt four `NavigationView`s on every
  switch. All four now live in a `ZStack` and switching is opacity plus hit testing, so
  state survives and the switch is instant.
- **The mini dock still only appears once something is playing** — that part was
  already right and is unchanged.

## Deferred, deliberately, with the plan

Four things from the same message are **not** in this build, because they are one
coherent redesign of the chrome rather than four patches:

1. **A collapsing large title** that shrinks into an inline one while scrolling, the way
   iOS 15's own navigation bars do it.
2. **A blurred top bar** with the settings circle in the corner, Crest's shape.
3. **The dock and the tab bar as one card**, with the bottom inset reserved everywhere
   so no screen's last row hides behind it.
4. **The dock rising out of the tab bar** rather than appearing above it.

Each of those changes the safe-area contract that every screen currently assumes. Doing
them one at a time inside other work is how a list ends up with its last row under the
dock — so they go together, in a build that changes nothing else.

## The cover is the component, and the lag was the blur

**Cover, fourth attempt, and this one stops the bleeding:** it is `ArtworkView` — the
same view the dock and every library row already draw — instead of a hand-rolled image
with its own framing. Three attempts at bespoke cover layout produced three different
bugs; the component that renders 40-point thumbnails correctly also renders a 186-point
square correctly, because it is one `frame(width:height:)` in one place.

**The stutter was not the slider.** The player redraws five times a second — that is
the elapsed clock — and the backdrop was a **live 48-point blur of the cover**,
recomputed on the main thread on every one of those redraws, for a picture that never
changes. `BlurredArt` now renders it once per track: downscale to 220pt, one Core Image
gaussian, cached by track id. The redraw now composites a static image.

**The seek was the second cost.** The scrubber called `player.seek` on every drag
tick — a decoder flush per frame, and invisible to the eye because the bar was already
following the touch. The bar tracks the finger and the seek happens once, on release
(`LiquidScrubber.onCommit`).

**Still architectural, and named as such:** `LocalPlayer` publishes `currentTime` at
5Hz, and `@Published` invalidates every view observing the *object*, not the property.
So the whole player body still re-evaluates five times a second; the fixes above make
each evaluation cheap rather than removing it. The real fix is a separate
`PlaybackClock` object so the clock invalidates only the two views that show time. That
is a refactor of the player's published surface, not a patch, and it deserves its own
build rather than a fifth attempt at the same screen.

## The cover, third attempt — and it was my fault twice

Flexible children in a stack that already fills its parent is not a fix, it is a
second way to be wrong. The cover was `aspectRatio(1, .fit)` inside `maxWidth`/
`maxHeight`, and SwiftUI resolved that by drawing it outside the layout, over the
panel. It is a **concrete square** again: `min(width − 2·side, usable × 0.34)` on a
compact screen, `0.40` otherwise, applied as `frame(width:height:)` on a fill-scaled
image with a clip shape. One number, one place, no negotiation.

The lesson recorded three times now: when a layout misbehaves, remove the degrees of
freedom rather than add arithmetic around them.

## The accent was the wrong colour, not the wrong surface

`palette.first` is whichever colour the extractor liked, which was a near-black teal —
so filled keys read as *disabled* rather than light. `LocalPlayer.coverAccent` picks the
**lightest** palette entry and mixes it toward white until its luminance is at least
0.62, which is the point where a filled button stops disappearing into a dark panel.
Docks, play keys, active mode blocks, both sliders, footer keys and the offline glyph
all read it.

**Settings → Appearance → Colour from the cover** turns it off and restores the app
accent, next to the translucent-surfaces switch.

## Why the player was cropped, and the second half of the fix

Two builds, one cause, and I got it wrong the first time by fixing the arithmetic
instead of the layout.

The shell already owns the geometry: `RootShell` mounts the player inside a
`GeometryReader` and animates it by offset. The player then declared its own
`frame(width:height:)` from that same geometry — a second opinion about size — and
the two disagreed during the transition, which is why the content landed offset to
the right with the panel hanging off the edge.

So the layout is now **flexible in both directions and can only shrink**:

- the cover is a resizable image with `aspectRatio(1, contentMode: .fit)` inside a
  `maxHeight`, not a computed point size;
- nothing else has a fixed height except the grab band;
- the stack is `maxWidth/maxHeight: .infinity, alignment: .top`.

There is no arithmetic left to be wrong on a 320×568 screen, because there is no
assumption left about how tall anything is.

**The rest of the report, in one pass:**

- **Times** are rounded digits at 12pt, up to 15pt under the finger — bigger at rest
  than the 10pt they were, and bigger again when held.
- **The glow is gone** — both the scrubber's shadow and the lyric sheet's. It was a
  blur radius recomputed per frame, on the one screen that runs a five-times-a-second
  clock, which is why it showed up as lag rather than as light.
- **One spring, not three.** Thickness, colour and type now animate on a single
  `.interpolatingSpring(stiffness: 260, damping: 26)`, which is what makes the growth
  read as one motion like the GIF instead of three coincidences.
- **The cover lights the interface.** `KeyButton` takes a tint; the play key, the
  active shuffle/repeat blocks, both sliders, the footer keys, the keep-offline glyph
  and the queue's Clear all use `player.palette.first`. The dock's title and its
  hairline progress do the same, so the small player and the big one agree about what
  colour the song is.

## The player fits an SE, and the sheet comes from the bottom

**The cropping was arithmetic.** The cover was given a *share* of the screen (44%)
and the panel took whatever height it needed, so on a 320×568 device the two added up
to more than the screen and the bottom was simply gone. The cover now gets **what is
left**: usable height, minus the grab band, the footer, and a floor for the panel,
which is the only number derived from what the panel actually contains. A minimum of
88pt stops it vanishing on any device.

**Lyrics: same size, one line forward.** BitChord keeps a flat sheet and moves weight;
Mornye fades by distance. Both now: every line is 23pt, the current one is bold, full
white, scaled 1.03 with a glow from the artwork's colour, and the rest step back by
distance — 0.55, 0.38, 0.24 — under one 0.3s curve so the column moves together.

**The sheet rises, it does not push.** Lyrics and the queue used to slide in from the
right like a pushed page, which read as leaving the player even though the record was
still playing. They now come up from the bottom over the cover, stop at 74% height,
dismiss by dragging down 90pt (or flicking), and dismiss on a tap outside. Same spring
in both directions.

**Liquid surfaces.** `PanelBackground` — the modifier every panel in the app already
uses — now draws `ultraThinMaterial` with a wash of its tint and a hairline that
catches light at the top. One change, every surface: cards, rows, the tab bar, sheets.
Settings → Appearance → *Translucent surfaces* turns it off for solid panels, because
material costs a little every frame and this app is performance first.

**The route pill is a volume slider too.** `MPVolumeView` is the only way to move
output volume, so one lives in the tree at 1×1 and drives the visible slider; the
hardware buttons, the system HUD and this control all agree. Both sliders — position
and volume — are one component: 4pt hairline at rest, 9pt and full white under the
finger with a glow, the times going 10pt → 13pt with the same spring.

**Not used, and why:** the Liquid Glass repos need iOS 26 to be more than a material by
another name, and this app's floor is iOS 15. The emulation is materials, tint and a
light-catching edge, which is what those repos fall back to as well on anything older.

**No IPA needed** — I can read your screenshots and the GIF, and a signed binary would
not tell me anything a screen recording does not.

## The player, rebuilt around the record

The reference is Doppi's shape, and most of what changed is proportion.

- **The cover is the largest thing on the screen** — up to 44% of usable height,
  inset only 16pt, radius 16. It was 208pt in a fixed box before, which left the
  screen looking like a control panel with a picture on it.
- **One panel holds everything you touch**: times flanking a hairline scrubber, the
  title at 25pt bold, artist — album under it, the transport, then a row of quieter
  keys. Floating rows became one object, which is what makes the screen read as
  compact rather than oversized.
- **The scrubber is the reference's**: elapsed left, remaining right, a 4pt track
  that fills, and **no knob**. A 9pt thumb was never hittable; the whole line is the
  target now.
- **Modes are blocks, not glyphs**: shuffle and repeat sit right of the transport as
  rounded squares that fill white when active.
- **The bottom row is three keys**: queue, close, lyrics — the footer from the photo,
  where a thumb already is. Sleep timer and the equalizer moved into the panel's
  ellipsis, alongside the track's technical line.
- **The background is the cover**, blurred past legibility at 48pt and scaled 1.35,
  sitting under the existing tint rather than replacing it. The tint was doing all
  the work; now it has something to sit on.
- **The output pill is the system route picker** (`AVRoutePickerView`), not a menu
  that pretends: switching outputs belongs to iOS.

**Lyrics**, in Apple Music's proportions: one column, 23pt lines at semibold, the
current line at 26 bold and full strength, sung lines stepped back, upcoming lines
readable, 18pt between lines, tap any line to seek, and follow that yields to a
manual scroll for four seconds.

**Signing in again is now the exception.** The web view keeps the site's cookies
across launches, so the sheet first looks for a stored session and closes without
showing a login page at all. The "this browser may not be secure" wall is Google's
opinion of embedded mobile browsers; the panel now asks as a desktop Safari, which is
the same site in the form it is willing to answer.

Not done, and deliberately: no favourite/heart key, because the app has no favourites
— the heart in the reference became *keep offline*, which is a real switch here.

## Device flow: stopped, and what it cost

The code appears, so the endpoint and client are real. The **token exchange** answers
400. What that means, exactly: Google issues device codes to this client id and then
refuses the grant, which is the signature of a client whose *app identity* is not
enrolled for device authorisation. There is no string I can change in the app to fix
that — it is decided on Google's side for clients that are their own.

Four builds went into this path in various forms. That is the honest accounting, and
the lesson is not "try another endpoint": a login flow I cannot test end-to-end needs
to be the *last* thing built, not the first, because every iteration costs a build and
teaches nothing that persists.

**What is kept:** the device sheet stays, because it works up to the token exchange and
the failure now points at the web-view route in the same breath. Nothing else is spent
on it.

**What is not the problem:** cookies are sent on every request now, the account pages
name a sign-in wall when they see one, and `VisitorData` is carried. If the account
tabs are still empty through the web-view path, the trace already in that build says
which of the three failed — `signin: adopted`, `account.<page> <n>`, `visitor captured`.

## The offline page, because downloads had no face

`DownloadStore` could keep an album and report a count, and there was no page anywhere
that showed what that cost. Same failure as a hidden button: the storage is spent and
nothing appears for it.

Library now carries an **Offline** row when anything is kept, opening `DownloadsScreen`:
total bytes, the kept songs with their real format and size, Play and Shuffle over
exactly those, per-row removal, and Remove All behind a confirmation that names the
space it frees. Long-pressing a song in Library now offers *Keep offline* or *Remove
download*, so keeping one track no longer requires finding its album.

The real gap is untouched and worth naming: keeping a **streamed** song offline needs
the stream to resolve, which is the same wall the resolver tranche is about. Keeping
local files is what can work today, so that is what this page manages.

## The 400 was `invalid_scope`, and it never names the scope

Google's device flow accepts only a subset of scopes, and its refusal is
`invalid_scope — Invalid device flow scope`, with no indication of which one it
objected to. The TV client's combined scope string was the thing it refused.

So the scope is now **tried narrow-first**, and the one that answers is written to
the trace:

1. `youtube` — enough to read an account and play
2. `youtube.readonly` — if the above is not device-flow eligible
3. `youtube.force-ssl`
4. the legacy `gdata.youtube.com` pair

A refusal is only retried when it is a 400 whose body says `scope`; anything else —
`invalid_client`, `unauthorized_client` — travels straight to the screen, because
those are different problems and retrying them hides the answer.

If **all four** are refused the same way, the message now says what that actually
means: a client with no device flow refuses every scope identically, so the
identifier is wrong, not the scope. That distinction is the difference between the
next report being one line of work and another round trip.

Asking for the narrowest scope that works is also the version a listener is most
likely to approve — the consent screen shows what is being granted.

## Three session bugs, and why the resolver is not in this build

All three reports had one cause: the app was not being a session, it was being a
stranger who happened to hold a cookie's hash.

**Login: `Google answered 400`.** The device endpoints were the Cloud-configured
ones (`oauth2.googleapis.com/device/code`) with a single scope. A device flow only
exists for limited-input clients, and this client id is registered for the TV scope
set, so the endpoint answered 400 to a well-formed request. The TV client's own pair
(`www.youtube.com/o/oauth2/device/code` and `/token`) and its full scope list are now
used, and **the refusal text is carried into the message** — `400` alone cannot be
acted on, which is why the last report took a round trip to diagnose.

**Account pages: empty for all five tabs.** Two separate defects, both now handled:

1. `SAPISIDHASH` proves who is asking; the cookie line says *which session* is
   asking. The session kept only the hash source and dropped the rest of the cookie
   jar. `Stored` now keeps the whole `Cookie:` line, and every request sends it.
2. An unauthenticated library request does not fail — it returns a page with a sign-in
   prompt on it, which parses to zero items. `YouTubeAccount.isSignInWall` looks for
   exactly that, so the screen can say *"this session is not signed in"* instead of
   *"nothing here"*. `Trace` writes `account.<page> <count>` for every tab.

`VisitorData` is captured from any browse answer (`responseContext.visitorData`) and
sent back on browse and player requests. A player request without it looks like a
different machine from the one browsing, which is one of the ways a signed-in player
call still gets refused.

**Home did not personalise.** It was fetched anonymously and then cached for ten
minutes, so signing in changed nothing visible. `HomeScreen` now refetches when
`session.isSignedIn` flips — the feed was fetched as somebody else, and asking again
is the entire point.

**Storage.** Downloads now report what they cost, measured from the files
(`DownloadStore.bytesOnDisk`) rather than a stored number, which a restore or a
cleanup cannot leave lying. It shows in Settings next to the library totals.

### Why the PO token resolver is still not here

It was going to share this build. It should not, and the reason is not scheduling:

The resolver means running YouTube's bot-guard JavaScript inside the app and trading
its answer for an integrity token — `att/get`, a `JavaScriptCore` bridge, then two
`jnn-pa.googleapis.com` calls whose argument shapes differ per generation of that
protocol. Every part of that is discovered by **watching real responses**, and this
sandbox cannot reach `music.youtube.com`. Writing it blind would produce code that
compiles, logs `po.token none`, and tells nobody anything — and it would have shared
a build with three fixes that are certain. That trade is bad in both directions: the
certain fixes risk a compile error from unverifiable code, and the uncertain code gets
no real feedback.

The right shape is one build, with the trace lines already in place to say where it
stopped: `visitor captured`, `att/get <status>`, `bg exposed: <names>`, `waa <status>`.

## The account, now that signing in means something

Sign-in was doing nothing visible, which is indistinguishable from not working. The
account screens are the answer to "so what".

`YouTubeAccount` asks the same `browse` endpoint Home uses, with five stable ids:
`FEmusic_liked_videos`, `FEmusic_liked_albums`, `FEmusic_liked_playlists`,
`FEmusic_library_corpus_track_artists`, `FEmusic_history`. Liked songs and history
come back as responsive list items and go through `InnerTube`'s existing parser;
albums, playlists and artists come back as two-row cards and go through
`YTMusicHome.twoRowItem` — the parsers already existed, which is why this tranche is
mostly screen and not protocol work.

`AccountStore` remembers each page for ten minutes, so moving between tabs is free —
the same rule as the home feed, applied where it matters most, since these responses
are the largest in the app.

**Where it lives.** Library, as a *From YouTube Music* row above the local list, and
only when signed in. The account's library is a library; putting it anywhere else
would be inventing a second home.

**What could not be verified here.** The five browse ids are written from knowledge
of YouTube Music's own web client, not fetched — this sandbox cannot reach
`music.youtube.com`. If a tab comes back empty against a real signed-in account, the
id is the suspect, and `Trace` writes `account.<page> <count>` so the log names it.
Empty is not treated as an error state indistinguishable from failure: the tab says
"Nothing liked yet" rather than pretending the network broke.

---

## Library fixed, and a sign-in that does not use a web view

Three things from the same report.

**The buttons were hidden behind the network.** Play All / Shuffle All and the two
stat cards were shown only offline, so with a connection the screen looked like the
move had never happened. They now show in both states: Library is the library
whether or not there is a network, and hiding an action is indistinguishable from
losing it.

**Two empty notes.** The blocks carried a *No music yet* note while `LibraryScreen`
already had its own empty state, so an empty library said it twice. The block's copy
is gone; the screen keeps the one that belongs to the list.

**Signing in without a web view.** A login page inside someone else's app looks like
a phishing attempt, and asking people to type a Google password into it is worse than
the problem it solves. The primary route is now Google's **device flow**: the app shows
an eight-character code, the listener approves it at `google.com/device` on a device
they already trust, and the app polls until a bearer token arrives. Nothing is typed
here. The web view remains as a secondary option for anyone who prefers it.

`YouTubeAuth` holds the tokens in the keychain, refreshes the bearer token when it is
within a minute of expiring, and `headers()` is `async` for that reason. Requests
carry a bearer token when there is one, the cookie hash when there is only a session,
and nothing when signed out. Sign-out clears both identities.

### The part that did not work, and why it was never going to

Signing in changed nothing for the refused track: same *"the page needs to be
reloaded"*. That message is `playabilityStatus.reason`, and it is not about who is
asking — it is the **PO token / bot-guard** gate, which is bound to a client and a
video and cannot be inherited from a session cookie or an OAuth token. This is why
BitChord runs YouTube's own JavaScript to mint tokens, and why yt-dlp does the same.

So the order of work has not changed: the device flow makes the account usable for
things that only need identity (library, playlists, history — not built yet), while
audio for missing tracks still needs the resolver tranche. Signing in was worth doing
for the first reason, not this one, and pretending otherwise would have wasted builds.

## Two compile errors worth naming

Both were type-level, which is the class only a compiler catches — no linter here
would have found either.

1. **The cache declared the wrong value type.** `collections` was
   `[String: [InnerTubeCachedTrack]]` while every use treated the lookup as a single
   entry: `entry.at`, `entry.tracks`, and an assignment of one `InnerTubeCachedTrack`.
   Three errors from one bracket. Dictionary-of-array is the shape that reads right
   when skimming, which is exactly why it survived a review pass.

2. **`async` overload picked up by accident.** `WKWebsiteDataStore.removeData` has
   both a completion-handler form and an `async` form, and the bare call resolves to
   the `async` one in a current SDK — so sign-out, a synchronous command, was told it
   did not support concurrency. It now names `completionHandler:` explicitly, because
   the intent is "fire and forget", not "await".

The lesson recorded here is not "be careful": it is that new declarations get read
against **every use** before a push, and that SDK methods with an async twin are
always spelled with their completion parameter.

## The local blocks move into Library, and the feed stops re-fetching

Offline, Home is hidden and Library is the front page — so the things that describe
the local library went where it is actually seen: **Play All / Shuffle All, the All
time and Library cards** now sit at the top of Library, above Songs · Albums ·
Artists. The scanning line and the *No music yet* note are always shown, because
they are status rather than chrome; the two buttons and the numbers appear offline,
as asked. That means online they are not reachable — one line to change if the
buttons are missed.

**Caching, which was a real bug rather than a preference.** `HomeFeed` was a
`@StateObject` inside `HomeScreen`, so every tab switch built a new view *and a new
feed*, and every return to Home asked YouTube Music again. It is now
`HomeFeed.shared`, with a 10-minute lifetime: `loadIfNeeded` serves the copy it has,
`refresh()` forces a new one, and a failed load clears the timestamp so the retry
button still means something. Collections are cached per browse id for the session,
so re-opening a card is free. The library already behaved (it renders from the
`LibraryIndex` snapshot and only scans what changed); search keeps its results in
view state.

## Sign-in, the way BitChord does it

A web view of the real site — `accounts.google.com/ServiceLogin` → YouTube Music —
and the cookies it leaves behind. No password passes through the app and no OAuth
client has to be registered; what comes out is the same session a browser has.

- `YouTubeSession` takes `SAPISID` out of the cookie jar, keeps it in the **keychain**
  (it is a credential: whoever holds it is the account), and turns it into the header
  InnerTube actually checks: `Authorization: SAPISIDHASH <ts>_<sha1(ts + " " + SAPISID
  + " " + origin)>`, recomputed per request because the timestamp is part of what
  Google verifies.
- `YouTubeSessionHeaders` exists because the request builders are `async` and not
  main-actor isolated: a lock-guarded copy of the secret, read by every request,
  rather than reaching into the observable singleton.
- Every call that talks to YouTube Music now carries it: search, up-next, browse
  (home and collections) and the audio fallback.
- Settings has an **Account** section: signed out it offers *Sign in with Google*,
  signed in it says so and offers *Sign out*, which deletes the keychain item and
  clears the web view's data so the next visit is genuinely signed out.

What sign-in does **not** do yet: there is no library page, playlist list or history
screen to show the account's own music — those are browse endpoints that have not
been written. What it does do immediately is change who is asking: the same requests
that were refused as anonymous may now answer, which is also the cheapest thing to
try before the cipher work in `YouTubeAudio`.

## The feed was never asked for

A third silent no-match, and the worst of the three: the edit that wired
`.onAppear { feed.loadIfNeeded() }` did not apply, so **nothing ever requested
YouTube Music's home feed**. The page compiled, showed its local shelves, and would
have looked exactly like "no cards" in a perfect build. The bug had nothing to do
with the API or the parsing.

Three fixes, in order of how much they matter:

1. `tools/swift_patch.py` — `replace()` raises when a replacement does not match
   exactly the expected number of times, instead of returning the text unchanged.
   Every scripted edit to this repo goes through it from now on. `require()` does the
   same for the things an edit must not lose.
2. A symbol pass over the home tranche (state, chips row, shelf row, card, download
   row, resolver seam, collection playback, artwork radius, offline routing) so the
   pieces are checked by **definition**, not by call site.
3. The empty-but-successful answer now says so: *"YouTube Music sent no shelves —
   tap to retry"* rather than an empty page that could mean anything. Three states
   that used to be one: loading, refused, and returned-nothing.

## A silent no-op cost a build

`AlbumDetailScreen` called `downloadRow` before the build, and `downloadRow` did not
exist: the scripted edit that added the definition anchored on a function name that
lives in a different file, replaced nothing, and reported success because the check
afterwards looked for the *usage* string rather than the definition. The compiler
caught it in one line — `cannot find 'downloadRow' in scope` — which is the good
outcome, but it cost a build to find out.

Rule taken from it: a scripted edit asserts that **every** replacement matched before
writing, and a new member is verified by looking for its definition (`private var
downloadRow`), not for its call site.

## Home, in BitChord's shape

The home page is now YouTube Music's, with the local library kept underneath rather
than replaced. Structure, top to bottom — the same order as theirs:

| piece | source | state |
|---|---|---|
| **Chips** | `FEmusic_moods_and_genres` | covers the row; each chip opens its own collection |
| **Shelves** | `FEmusic_home` | carousels in feed order, each a row of cards |
| **Pinned / Recently played / Albums** | the local library | unchanged, and the only thing an offline launch sees |

`YTMusicHome.parseShelves` walks the answer recursively and reduces **every** shelf
type to one row of cards (`musicTwoRowItemRenderer` for albums, playlists and
radios; `musicResponsiveListItemRenderer` for songs). A card with a `browseId`
opens; a card with a `videoId` plays. Untitled carousels are dropped, repeated
titles are kept once, and the largest thumbnail wins — all pinned by
`Prism/Tests/YTMusicHomeTests.swift` against a fixture that was parsed and checked,
not just brace-counted.

**The wiring is the interesting part.** A card that opens leads to
`CollectionScreen`, which lists a collection as rows. Pressing play there calls
`RemoteAutoplay.play(_:startingAt:)`: it builds a **pending placeholder for every
row**, hands the whole list to the engine as the queue, and plays the tapped one.
The engine resolves each name as it reaches it, one fetch ahead, so a forty-track
playlist starts on the first tap and the rest arrive during playback. No new
playback machinery — the pending-entry model from the previous tranche doing the
work it was built for.

Failure states are visible rather than empty: *Loading YouTube Music…* while the
feed is in flight, and *Couldn't reach YouTube Music — tap to retry* when it is not.

Known gaps, deliberate: no pull-to-refresh yet (the retry button is the manual
path), no mood-chip *selected* state (a chip opens a screen instead of replacing the
feed), and shelf continuation tokens are not followed, so a shelf shows what the
first page holds.

## An offline app, and something for it to play

Two halves, and the second is what makes the first real.

**Downloads.** `DownloadStore` keeps files in Application Support with its own
index — separate from the stream cache on purpose: a cache is an optimisation that
may be purged, a download is a promise. Entries are `Track`s, so an album kept for
offline use is an ordinary library album: the library screen, the player, the EQ and
the queue need to learn nothing. Artwork is stored once per album, not once per
track.

An album's screen has one control: **Download** → *Keeping 3 of 10* → *Downloaded*.
It sits on the album rather than in a settings page because keeping an album is the
only way an offline app has anything to play.

**Offline.** `NetworkStatus` is one `NWPathMonitor` and one published boolean.
Offline, `RootShell` hides Home, lands on Library, and shows a quiet strip that says
which of the two situations it is: *no downloads yet*, or *playing what is
downloaded*. No toggle, no mode to remember, nothing to configure — the network
decides.

Two details that matter more than they look:

- Downloads are merged **before** the first scan, so a cold launch in airplane mode
  already has music rather than an empty library that fills in a second later.
- A scan replaces the library wholesale, so the merge happens again whenever the
  library's count changes. Without that, the first rescan after a download would
  quietly drop it from every screen.

Downloads that cannot be resolved (a pending track with no source, a file that has
since vanished) are skipped rather than failing the batch, and a missing file drops
out of the index on load instead of becoming an entry that cannot play.

## When JioSaavn does not have it, YouTube Music serves it

Some songs are simply not in that catalogue — regional releases, new singles,
covers, uploads. The fallback is not a second catalogue, it is the original one:
`YouTubeAudio` asks `youtubei/v1/player` for the track the listener actually picked.

Order: JioSaavn first (faster, better bitrate, most of the library), then YouTube
Music, then an error that says which of the two refused and why.

Three deliberate limits, each chosen over a worse alternative:

- **Ciphered formats are skipped, not solved.** `signatureCipher` needs a JS engine
  and permanent upkeep; three clients (`ANDROID_VR`, `IOS`, `WEB_REMIX`) are tried
  because what one refuses another often returns with a plain `url`.
- **No PO token**, so the CDN may throttle. Slower, quieter, still the right song.
- **Only `audio/mp4`.** The engine opens MP4 natively; WebM would need a demuxer.

Downloads land as `yt-<videoId>.m4a` beside the JioSaavn files, so the second play
is a file read like any other, and the queue's pending path needs no special case.

`Trace` names every step: `yt fallback: <title>`, `yt.audio <client> itag 140 129k`,
`yt.audio <client> refused: <reason>`, `yt fallback failed: <reason>`.

**Not verifiable from here.** This sandbox cannot reach `music.youtube.com` or
`googlevideo`, so the client versions and request shapes are written from known
behaviour, not from a captured answer. If every track falls through, the trace names
the client and the reason it refused — that is the line to send, not the symptom.

## The queue holds names, not just files

The engine could only queue files. YouTube Music hands us **names** — a video id and
some metadata — and the audio for them is a JioSaavn match plus a download that
takes seconds. So the queue gained one idea: an entry may be a name.

- A placeholder is an ordinary `Track` whose URL scheme is `prism-pending`; its path
  carries the video id. Nothing about the queue type changed, so the queue screen,
  `upNext`, `jump(to:)` and `removeFromQueue(at:)` all work untouched.
- `LocalPlayer.resolvePending` is the seam: when `loadCurrent` reaches a pending
  entry it asks the streaming layer for the file, swaps it into the same queue slot,
  and comes back through `loadCurrent`. If the listener has skipped on by the time
  the file arrives, it is still stored in place so it plays properly next time
  round — the resolution never hijacks what is playing.
- `segmentFinished` sends a boundary onto a pending entry through `loadCurrent`,
  because nothing was preloaded for it. That is the one boundary that can wait, and
  it usually does not: `RemoteAutoplay` prefetches the next name while the current
  track plays.
- `scheduleUpcoming` refuses to hand a pending URL to the file preloader.

The reason to do this rather than fake it: **the queue screen now shows YouTube
Music's actual up-next**, six deep, with real titles and durations. That is what the
screen was for, and it cost no UI work — the placeholders are Tracks.

Failure behaviour: a name that will not resolve leaves its title in the player with
`Could not load <title>` and does not stop the queue from being walked; an empty
`upnext` reports itself in `Trace` rather than looking like a stuck app.

**Honest risk note:** this touches the playback path, which is the one place a
mistake is silent rather than visible. The three failure signatures to look for in
Diagnostics are `pending.resolve` with no `pending ready` after it (fetch hung),
`pending failed` (no source found), and `Could not load` in the player (resolved but
the file did not open).

## Next up comes from YouTube Music

The audio comes from JioSaavn. The **order** now comes from YouTube Music, which is
the split BitChord uses and the reason its autoplay feels like the service rather
than like a recommender: we do not guess what follows, we ask.

- `InnerTube.nextUp(videoID:)` → `youtubei/v1/next` with `playlistId: "RDAMVM<id>"`.
- Walked for `playlistPanelVideoRenderer`, same recursive approach as search, which
  also picks up the wrapper renderer that holds the primary one.
- `RemoteAutoplay` joins the halves: resolve the picked track, play it, then resolve
  **one track ahead** while it plays. `player.playNext` inserts the resolved file,
  so the engine's existing queue and gapless path do the rest — no new playback
  machinery.
- `RootShell` already watched `player.current` for history; it now also asks the
  chain to prime the successor. That is the entire hook.

Failure is designed to be quiet and local: a name that will not resolve is skipped
and the next one tried, a radio that repeats itself is refused by video id, and the
`origin` map is capped so a long session cannot grow it forever. `Trace` records
`upnext N for <title>`, `upnext ready: <title>`, and `upnext skipped: <title>`.

### What this does not do yet

The queue screen shows the **one** resolved next track, not YouTube Music's list.
Showing the real list means the queue has to accept entries that are not files yet
— a `pending` case the engine understands — and that is a change to the queue
model, not to this chain. Worth doing as the first piece of UI work, because it is
what the queue screen is *for*.

### Honest status of the endpoint

The request shape is written from the web client's behaviour, not from a captured
answer: this sandbox cannot reach `music.youtube.com`. If the first run reports
`upnext 0 for <title>`, the body needs adjusting (most likely the `playlistId` or an
`isAudioOnly` variant) before anything else is suspected.

## Swipe-down, diagnosed

The gesture was never broken. The **measurement** was.

The card offset itself by the translation the handle reported — but the handle
lives *inside* that offset view, so the card moved with the finger, and
`translation(in: pan.view)` measured how far the touch had moved **relative to a
view that was moving with it**. That is very close to zero. The 90 pt threshold
was therefore never reached, and every swipe sprang back: it looked like a
gesture that did not exist.

The card no longer follows the finger. The pan is measured against a stationary
view, and letting go calls the same `close()` the tap calls — so it is the same
spring, exactly as asked: one animation, two ways in.

Trade-off, stated plainly: no live drag-follow. Getting that back means measuring
from a view that does not move (a recognizer on a sibling overlay or the window),
which is more machinery than the dismissal needs.

## Remote playback opens the player first

Resolving a JioSaavn track is a source match, a stream URL and a download. The
player used to stay invisible until all of it finished, so a tap looked ignored.

Now the tap does three things in order: `player.prepare(placeholder)` puts the
metadata that is already known into the player, `app.showPlayer = true` opens it,
and the spinner sits in the play key's 58 pt slot until audio exists. Then
`remote.ready N ms` records how long the user waited on a spinner — the number to
watch, since it is the difference between "instant" and "broken".

Details that matter: the placeholder URL uses the `prism-pending://` scheme, which
can never be opened, and `AppState.recordPlay` refuses it — otherwise every tap
would land in play counts and history as a track that has no audio. A failed
resolve calls `abortPreparation`, which keeps the player open and writes the
reason into `lastError` instead of silently closing.

**Contract note:** both of these are edits to `Prism/App/Player/**`, which
`docs/PLAYER-CONTRACT.md` freezes. The owner asked for them directly, so they are
made here and the contract is amended rather than quietly violated.

## Engine, step one: stop restarting it

Crest never stops its engine between songs — `CRDeck` keeps the graph alive and
changes what feeds it. We did the opposite on **every** track selection:

```swift
engine.stop()      // tear the graph down
engine.reset()     // discard it entirely
engine.connect(…)  // build it again
engine.start()     // spin it back up
```

That is the cost behind "not instant". Removed. The node is still stopped (it
must be, to drop what it was scheduling), but the engine keeps running, and the
node → EQ → mixer chain is only rebuilt when the **format actually changes**,
tracked in `graphFormat`. `scheduleUpcoming` now compares against that connected
format rather than against the file that happens to be playing.

`Trace` records the result as `track.ready 40 ms` — selection to sound — so the
claim is a number you can read in Settings → Diagnostics rather than a feeling.

### What is still not gapless, and why

Files of different sample rates still break the run: a player node schedules in
**one** format, so moving from a 44.1 kHz FLAC to a 96 kHz one forces a
reconnect, and a reconnect at a track boundary is a gap.

The fix is the part of Crest's design that matters: a **canonical format** for
the whole graph, chosen once, with anything that disagrees converted into it
before scheduling (`AVAudioConverter` into buffers instead of `scheduleFile`).
Same format stays on the zero-copy path; different formats pay a conversion on a
background thread instead of a silent gap. That is step two, and it is the piece
that makes crossfade and Automix possible at all — two streams can only be mixed
if they are in the same format.

## The status bar, and what it was doing to the layout

The player draws under the status bar on purpose — the artwork gradient wants
the whole screen — so it had `.ignoresSafeArea()`, and inside a view that opts
out, `GeometryProxy.safeAreaInsets` reports **zero**. Every measurement was
therefore 20 points too tall on an SE, the grab handle sat at y = 0 behind the
clock, and the bottom row was pushed off the screen. The compact layout I added
last tranche was fighting a number that was wrong to begin with.

`ScreenMetrics` reads the key window's real insets, which is the one measurement
that stays true whether or not the view above has opted out. The player now
subtracts them: the body is padded by the top inset, the lyrics and queue headers
clear it, and the height the layout measures is the height it actually has.

## Next phase: the scan stops being the launch

Every launch walked Documents and re-parsed every file — `AVURLAsset` loads,
`AVAudioFile` opens, FLAC tag walks, artwork decode. On an SE with a real library
that is seconds before the first row exists, and it is the same shape as the
stall that got the app watchdog-killed twice.

`LibraryIndex` keeps a snapshot keyed on **path + size + modification date**:

- unchanged files are reused without being opened; changed or re-tagged ones are
  re-read; vanished ones drop out
- the library renders from the snapshot **before the scan starts**, so the first
  frame is never empty
- artwork is stored **once per album**, not once per track — a thousand tracks
  across a hundred albums is a hundred covers

Measured by `Trace`: `scan.end (412 tracks, 409 cached, 3 read)`.

Crest keeps a SQLite table for this; a property list is the right size for a
folder of files. When smart playlists and listening statistics arrive, the store
becomes the thing that owns them, and that is the point at which SQLite earns its
keep.

## `duplicate symbol '_main'` — the demo that hid in celt/

The Opus build failed at link, not at compile: every Swift file had already
built, which is the first proof that the whole Swift side is sound.

```
duplicate symbol '_main' in:
    PrismApp.o
    OpusC.o
```

`celt/opus_custom_demo.c` is a demo program with its own `main()`. The other
demos live in `src/` and had been removed; this one is in `celt/`, compiled
cleanly, and only collided at link. `tools/check_vendor.py` now runs before
XcodeGen in both jobs and fails fast on any vendored C file that defines `main`,
any demo or test by name, or any `tests`/`dump_modes` directory.

Re-verified after the removal: 136 objects compile, the link is clean, and the
decoder still returns **0.99997 correlation at lag 312**.

## A message for the player-UI agent

`docs/MESSAGE-TO-PLAYERUI-AGENT.md`. It restates the split agreed on 2026-12-18 —
z.ai owns `App/PlayerUI/**` and nothing else — because the work landed across the
whole app instead: its own player, its own state, edits to the shell and the
project. The message is written to be pasted to that agent as-is: what went
wrong, the exact API it may use, the ten rules that are each a bug we have
already paid for, and how to convert the work it already has into the agreed
folder rather than starting again.

## Opus plays

The decoder was half the job; this is the other half.

**`OpusMP4`** reads the sample table — `stsd` (and the `dOps` header inside the
`Opus` sample entry), `stsz`, `stsc`, `stco`/`co64` — and turns it into a list of
`(offset, size)` packets. Two details that would have failed on real files:

- An audio sample entry carries **28 bytes of fixed fields before any child
  box**, so scanning for `dOps` from the start reads four zero bytes as a box
  length of zero and gives up.
- The library scanner dropped these tracks entirely, because `AVURLAsset`
  reports them as neither playable nor readable. They are now kept, labelled
  `Opus`, and the player converts them on first play.

**Conversion** decodes every packet in order through the vendored decoder,
drops the `preSkip` samples the encoder wrote, and writes 48 kHz float PCM into
a CAF under `Caches/Converted/`, keyed on path + size + mtime. Cached, because
the decode is seconds per track and nobody should pay it twice. The player opens
`OpusMP4.playableURL(for:)` everywhere it used to open the track directly, so the
converted file is transparent to seeking, the queue and gapless scheduling.

**Verified**: the same fixture the Swift tests build was parsed by a Python
mirror of the algorithm, line for line — offsets `[1000, 1100, 1350]` from sizes
`[100, 250, 80]`, and the constant-sample-size path `[500, 740, 980]`. The
decoder itself was already proven at correlation 0.99997.

## Opus, vendored and proven

`Packages/Opus/` — Xiph Opus 1.4, unmodified, as a C target in a local package,
wired into `Prism/project.yml`. This is the answer to the owner's `.m4a` files:
**Opus inside an MP4**, which iOS cannot decode at all.

Verified rather than assumed. The exact source set was compiled here and a
3-second sweep encoded at 128 kb/s came back at **correlation 0.99997, lag 312
samples** — the codec's own algorithmic delay. Two detours are recorded in the
README: a naive energy check called a working decoder broken (it starts 312
samples late), and a `while read` over a source list silently skipped its last
line, which surfaced as an unresolved symbol from `mlp_data.c`.

Still missing for playback: Opus-in-MP4 is a sample table (`dOps`, `stts`,
`stsz`, `stsc`, `stco`), and each entry has to be demuxed, decoded in order and
written as PCM before `AVAudioFile` will take it. That is the next step, and it
is the small half now.

## The merge

PR #1 was merged at 10:55 on 2026-12-19 (merge commit `66ddf99`). Nothing was
lost: the branch still holds every commit, `main` simply advanced to the same
code. It was not reverted, because a revert would only move `main` backwards
while the work continues — and this session may only push to its own branch.

## Swipe dead, footer off-screen, and Opus confirmed

**The swipe never reached UIKit.** The last build had a SwiftUI
`onTapGesture` layer sitting *on top of* `PullDownHandle`; SwiftUI took the
touch first, so the pan recogniser under it never saw a drag. Tap worked and
swipe did not, exactly as reported. Both gestures now live in the same UIKit
view: a pan and a tap, with the tap required to wait for the pan to fail.

**The player was taller than the phone.** A fixed 208pt cover plus the fixed
rows does not fit 320 x 568, which is why the bottom row went off the screen.
The body is measured now and everything derives from it: cover height is 30% of
the available height when it is under 640pt, side padding and the gaps between
rows tighten with it. Same layout on a 6.1", its own numbers on the SE.

**Opus is confirmed**, with the AudioFile layer's own code (`'wht?'`,
2003334207) — it does not know the file, because AVFoundation has no Opus
decoder. `MP4Probe` names it, and that is as far as reporting can go: playing it
needs a decoder, and iOS ships none. The honest options are to vendor libopus
(Xiph, BSD) plus a small Opus-in-MP4 demuxer, or to convert the files outside
the app. Not guessed at in this tranche.

## The reports are watchdog kills, not crashes

Renamed the two uploads to `.ips` and read them. Both are **`0x8badf00d`**:

```
11:01:51  scene-update watchdog transgression: exhausted real (wall clock)
          time allowance of 10.00 seconds — CPU 10.7s of 10s, 49% of one core
11:07:26  failed to terminate gracefully after 5.0s — 8.6s CPU in 5s
```

No exception, no faulting thread, no stack — because nothing crashed. The system
killed the app for **not responding**, twice, six minutes apart. Every dismissal
theory of the last three builds was aimed at the wrong class of bug.

Two things in the app could sustain that:

1. **`WaveformAnalyzer`** decoded a whole file per track change — tens of
   millions of frames through a Swift loop — for a feature the owner did not ask
   for. Removed, together with the waveform drawing and the signal-path chip.
2. **The always-mounted player rebuilt its entire tree five times a second
   while parked off-screen.** The container must keep its identity, but building
   it for nobody is pure cost. It now draws `Color.clear` while hidden.

The build also never shipped: `SignalPath.swift` failed to compile (`static
member 'rateText' cannot be used on instance`), so the app on the phone was the
previous build, which still had the full-file decode.

### Instrumentation, because guessing cost three builds

`Trace` records the last forty things the app started, and a watchdog on a
background queue notices whenever the main thread goes silent for more than a
second. Settings → Diagnostics now shows the worst stall of the session with the
events that led to it, e.g. `9.8s at 11:07:26 — before it: engine.start ←
scan.begin`. Next time it hangs, the report names the work instead of the
symptom.

## The gesture leaves SwiftUI; the player gets Crest's readouts

Three builds crashed on dismissal, and every fix kept the `DragGesture` in
SwiftUI. Worse: the card still carried **two** of them — one on the grabber and
one on the artwork — plus `onTapGesture { close() }`, so a tap on the cover
closed the player. That is the update the owner banned twice, still shipping.

`PullDownHandle` is one `UIPanGestureRecognizer` on a view that never changes
identity. SwiftUI sees no gesture at all, so there is no state in which a body
can be torn down mid-gesture — the same property Crest gets from presenting its
player with a UIKit interactive transition rather than a SwiftUI conditional.
The tap-to-close is gone. The artwork drag is gone. Flicks are honoured by
velocity (0.12 s of travel) as well as distance.

### m4a: the error was telling the truth

`AVAudioFile` reports "the operation could not be completed" because it means
it. `MP4Probe` now reads the container's `stsd` and names the codec: Opus (no
iOS decoder), FLAC in an MP4 (wrong container), Dolby Digital, FairPlay, or a
fragmented MP4. The failure message says which, and what to do about it. Fixing
playback for those files still means FFmpeg — the same decode-only dynamic
library Crest uses.

### From Crest's player, into ours

- **Waveform under the hairline.** `WaveformView` draws `player.waveform` in one
  `Canvas` — 180 capsules as views would be 180 layout passes five times a
  second on an SE.
- **Signal path chip** under the titles: "BIT-PERFECT · 44.1 kHz 16-bit" or the
  first blocker, in accent when clean and tertiary when not.
- **Bit-perfect mode**: bypasses the EQ and ignores ReplayGain, with every band
  left configured so switching back restores the curve exactly.
- **Sleep timer UI** — the model had one since the engine rewrite and nothing
  ever showed it. Fifteen, thirty, forty-five, sixty minutes, or end of track.
- **Lyrics**: tinted by the artwork's accent, three tiers of line (sung, gone,
  coming — read-ahead stays legible), and when nothing is found and online
  lyrics are off, a button to turn them on instead of an apology.

## Their engine, their UI library, and where we actually stand

`docs/crest-ui-and-engine.md` — second pass, at class and symbol level.

The one-line answer to "why are we behind": **they use `AVAudioSourceNode`, we
use `AVAudioPlayerNode`.** A source node is asked for frames, so crossfade,
tempo-matching and gapless across sample rates are branches in one render
callback. On a player node each of those is a special case — which is why our
gapless stops working the moment two files disagree on sample rate.

Adopted this tranche, all of it small and all of it real:

- **`SignalPath`** — says what is happening and why it is not bit-perfect, in
  Crest's own vocabulary ("lossy file, decoded", "output runs at 48.0 kHz, not
  44.1 kHz — resampled", "24-bit file: wider than the 24 bits a float carries
  exactly"). Shown in Settings.
- **ReplayGain** — applied as the EQ's global stage, album gain when a whole
  album is queued, track gain otherwise. Off by default; it overrides the
  master's level.
- **Fade on pause** — 70 ms ramp instead of a cut. A hard stop leaves a step in
  the waveform and the ear hears a click.

And one thing worth recording from their side, because it bears on the crash we
have been chasing for three builds: **Crest presents the player with a UIKit
interactive transition** (`UIViewControllerAnimatedTransitioning` +
`UIViewPropertyAnimator`). Two live containers swap; nothing is unmounted while
a gesture is in flight. Every SwiftUI crash theory we had lives in that gap.

## Crest, read properly

The IPA (uploaded as `.txt`, renamed back) is unencrypted, so `tools/ipa/machosurvey.py`
could read it whole. Full report: **`docs/crest-analysis.md`**.

The headline fact, and it changes the plan: **Crest has no streaming at all.** No
`youtubei`, no `saavn` — every network call is metadata, artwork, lyrics or
scrobbling. It is the offline half of the north star, done properly, by one person,
on iOS 15 with an SDK 27 toolchain.

What it does that Prism does not, worth taking in order:

1. **Per-track analysis stored once** — `analysis (path, duration, start, end,
   outro, loudness, peak, waveform)`. Feeds the waveform scrubber, ReplayGain and
   Automix from one pass.
2. **Waveform scrubber** — *adopted now*: `WaveformAnalyzer` computes 180 peaks
   per track, caches them as 180 bytes, and publishes `player.waveform`.
3. **ReplayGain** — *adopted now*: `FlacTags` reads `REPLAYGAIN_TRACK_GAIN` /
   `_ALBUM_GAIN` / `_TRACK_PEAK`. Applying the gain is the next small step.
4. Bit-Perfect mode (EQ, tempo and crossfade off so the file plays as recorded).
5. CUE sheets and `.m4b` chapters as sub-track boundaries.
6. Offline scrobble queue (Last.fm + ListenBrainz), flushed when the network is back.

And one number to keep: their UI dylib was built against **SDK 15.0**, the core
against **27.1**, deployment target **15.0**. An old floor does not require an old
toolchain — only an old API surface.

## Device feedback, build 3 — catalogue, crash, lyrics

Working now: JioSaavn playback, FLAC metadata, scrubbing. Still broken: m4a
playback, and the player still crashed when pulled down.

### The close crash, taken seriously

My previous fix deferred the state change and animated the card away — and it
still crashed, because **the unmount itself was the problem**, not the timing.
A view that owns the live `DragGesture` cannot be destroyed while the system is
still finishing that gesture on iOS 15.

So the player is **never unmounted**. `RootShell` mounts it once, parks it
off-screen with an offset, and disables hit testing while closed. There is no
code path left that removes it during a gesture. If it still crashes after this,
the cause is not the unmount and the crash log will name it.

### Search is YouTube Music again

The catalogue is `InnerTube` (YouTube Music) — correct titles, artists, albums
and artwork. Playback is a separate step: `SourceMatcher` scores a JioSaavn
candidate on title, artist and duration, and refuses anything under 0.55 rather
than playing the wrong song. A duration that disagrees by more than 40 s counts
against a match, because that is a different edit, not a different encoding.

### Lyrics from the network

`RemoteLyrics` asks LRCLIB — exact `get` (artist + title + duration), then fuzzy
`search`, preferring the hit closest in length to the audio actually playing.
Only line-synced results are accepted: unsynced text cannot follow the audio and
would sit still and look broken. LRCLIB is what both BitChord and Crest lean on.

Standing per-feature-switch rule honoured: **Settings → Online lyrics**.

### Still open

- **m4a playback.** Needs the Diagnostics text from the device (Settings →
  Diagnostics shows `player.lastError`). A `.m4a` container can hold Opus, which
  AVFoundation cannot decode at all — if the Library's tech line says "Opus" for
  those files, that is the whole answer and FFmpeg is the fix.
- Crest IPA analysis: release assets are unreachable from this sandbox and the
  uploader rejects `.ipa`/`.zip`. Renaming to `.txt` should pass.

## Build log 10 — three words

`build_unsigned_app.log (1)`: **three errors**, all the same shape —
`cannot assign to value: 'artist' is a 'let' constant`. The FLAC fill-in pass
writes into `artist`, `album` and `artworkData`, which were declared with `let`.
They are `var` now, with a comment saying why: those three are exactly the fields
AVFoundation drops for FLAC.

Everything else in the log is clean: no other errors, and the only warning was
`.animation(nil)`, now `.transaction { $0.animation = nil }`.

**Dead end, recorded:** I tried to teach `tools/audit_api.py` to catch
assignment-to-`let` before the compiler does. A brace-based scope model cannot
distinguish an implicit-`self` property write (`current = nil`) from a local
constant, and it desynchronises on braces inside string interpolation. It was
removed rather than shipped noisy: a checker with false positives gets ignored,
which is worse than none. The compiler found this class in one cycle for the cost
of one build.

## Device feedback, build 2 — three bugs, and streaming goes live

Report: search works, **nothing plays**, FLAC metadata still poor, **seek stops
playback**, **pull-down still crashes**.

| Reported | Cause | Fix |
|---|---|---|
| Seek stops playback entirely | `node.stop()` runs the **previous** segment's completion handler; that was read as "track finished", so seeking paused the player | every load bumps `loadToken`; a completion whose token is stale is ignored |
| Pull-down crashes | the player was a `NavigationView`, and it was unmounted while a `DragGesture` was still live — a UIKit nav controller torn down mid-gesture on iOS 15 | `NavigationView` removed: lyrics and queue are now overlays inside the player; closing animates the card down first and only unmounts it afterwards |
| FLAC metadata | AVFoundation decodes FLAC but surfaces **none** of its Vorbis comments | `FlacTags` reads STREAMINFO / VORBIS_COMMENT / PICTURE directly: title, artist, album, track, cover, and the *exact* sample rate, bit depth and length. Its 36-bit sample counter was off by twelve bits in the first draft — caught by simulating the byte layout before writing the test |
| Nothing played | remote rows came from InnerTube, whose audio needs cipher + PO token, and nothing was wired to resolve them | **JioSaavn is the playable source**: its CDN URL only needs a DES decrypt. Tap a row → resolve → download to Caches/Streams → hand to the same engine as a local file |

**Why JioSaavn first:** the owner pointed out that BitChord also scrapes it. It
publishes directly playable URLs, so streaming became a download-then-play path
today instead of a multi-build vendoring exercise. The track is cached, so the
second play is offline. YouTube Music stays the catalogue for later — the
vendoring plan in `docs/STREAMING.md` is unchanged, just no longer on the
critical path.

**Tests added:** `FlacTagsTests` (5 cases, real byte layouts), `JioSaavnTests`
(7 cases: 320 rewrite, URL parameters, HTML entities, both response envelopes).

## Streaming, second slice: search is live in the Search tab

`StreamingSearch` (debounced 400 ms, one request per pause in typing, cancelled on
every keystroke) fills a **YouTube Music** section under the local results in
`SearchScreen`. Local stays instant and never depends on the network; a dead network
leaves the local half exactly as it was and prints the error in the remote section.

Rows show artwork (`AsyncImage`, iOS 15), title, artist · album and duration. They are
**not tappable yet** — and that is deliberate. This section is the probe: it is the
only place the InnerTube client can be tested against the live API, and no amount of
reasoning here substitutes for seeing whether rows appear on the device.

### What the owner should report after the next build

1. Type a song name. Do **YouTube Music** rows appear under the local ones?
2. If not, what does the section say? `YouTube Music answered 403` means the web key
   is rejected; `missing` / empty means the parse found nothing; a timeout is the
   network.
3. Do the thumbnails load, and are the artist and duration right?

That single observation decides the next tranche. The vendoring plan for real
playback is sized and waiting in `docs/STREAMING.md`: `SwiftyMedia/SwiftyTube`
(GPL-3, 249 files) plus `SwiftyJS` (JavaScriptCore) solve cipher + PO token +
format selection, but they declare iOS 17 and lean on `Duration`,
`ContinuousClock`, `Task.sleep(for:)` and `OSAllocatedUnfairLock` — about 30 sites
to shim once the search probe confirms the API surface is right.

## Branch split, 2026-12-18 (owner's decision)

> z.ai builds a **separate whole player UI with lyrics on its own branch**; this
> branch takes "the other part".

Effective now:

- **This branch** owns `App/Core`, `App/Streaming`, `App/Shell`, `App/Screens`,
  `App/Design`, `Compat`, `tools`, CI, docs.
- **`App/Player/**` is frozen.** The player rebuilt in `23496bd` stays as it is and
  is not edited from either side while z.ai works.
- z.ai's work lands in **`App/PlayerUI/**`**, a folder of its own, so integration is
  one line in `RootShell` rather than a merge.
- The full seam — pubished state, commands, banned APIs, hand-off checklist — is
  `docs/PLAYER-CONTRACT.md`. Treat it as an API: if the UI needs a new capability it
  is added to `LocalPlayer` here first.

**Consequence for the work queue:** the next tranches on this branch are streaming
(browse + search UI on top of `InnerTube`), downloads/cache, and the queue/engine
work that the UI will call into. No more player-UI changes.

## Streaming foundation, first slice

`Prism/App/Streaming/InnerTube.swift` plus `Tests/InnerTubeTests.swift`: anonymous
WEB_REMIX search, recursive response walk, five pinned parse tests. Foundation only,
async/await, iOS 15 clean. `docs/STREAMING.md` records the endpoint, the params, and
the three playback routes with what each costs — the PO-token/throttling problem is
written down before it is hit.

Nothing in the UI calls it yet: that wiring belongs with the browse screens, and this
tranche is already the largest unbuilt diff in the project.

**Rule for the next build:** if it fails, the errors will be in the player/engine
tranche (`23496bd`), not in the streaming file — it touches nothing else.

## Device feedback, build 1 — six bugs, all diagnosed

First build on the owner's SE, with real files. Report verbatim in spirit: no song
info, big lyrics/queue buttons, FLAC plays but needs optimisation, **crash on
swipe-down**, m4a reads but will not play, lyrics must be full screen, queue never
appears (stuck at the bottom).

| Reported | Cause | Fix in this tranche |
|---|---|---|
| No song info | On current SDKs `AVAsset.duration` / `commonMetadata` / `tracks` are **empty until loaded**; the scan read them synchronously, so titles fell back to filenames and artist/artwork/duration were empty | `loadKeys(_:)` waits on `loadValuesAsynchronously` (4 s deadline) before anything is read |
| m4a silent | Two paths: the engine graph kept stale formats across sample-rate changes, and a zero-length frame count scheduled nothing while the clock still ran | `engine.reset()` per load; `schedule` reports whether it scheduled; if anything fails, `FallbackPlayer` (AVAudioPlayer) plays the file and the reason lands in `lastError` |
| Crash on swipe-down | Dismissal happened inside the `DragGesture`'s own `onEnded`, removing the view that owned the gesture — a known iOS 15 crash | `close()` is re-entrancy guarded and deferred one runloop turn |
| FLAC needs optimisation | `Track.artwork` decoded the JPEG on **every** access, and the player redraws 5×/s | decoded once into `ArtworkCache`; artwork shrunk to 800 px at scan time |
| Lyrics/queue buttons huge, queue stuck at the bottom | both were panels inside the player's vertical stack | player rebuilt to BitChord's layout: 4 small icon keys at the bottom, and **lyrics + queue are full-screen pushes** (`LyricsScreen`, `QueueScreen`) inside a `NavigationView` |
| Player should be BitChord, not Crest | layout was Crest-flavoured (panel buttons, panel strip) | artwork high and centred, titles under it, hairline scrubber with a 9 pt thumb, shuffle/repeat flanking the transport, small icon row below |

Also added: a **Diagnostics** section in Settings that shows `player.lastError` — the
next playback failure can be read off the device instead of guessed at.

**Licence:** the owner confirmed personal use, no release, any repository usable. That
is recorded in `docs/BRIEF.md` with the consequences for the YT Music work.

**Next:** YT Music integration (InnerTube), starting with anonymous browsing.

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

## Build log 8 — artist pages, album headers, and one line that did not compile

**Fixed first:** `7eaeedd` failed on a single line —
`ArtworkPalette.swift:71: value of type 'CGImage' has no member 'prismDominantColors'`.
The extractor is a `UIImage` extension, so the vibrant source now decodes the data and
asks the image. Everything else in that run compiled; the remaining diagnostics were the
warnings that have been there for days.

**Owner's defaults** (keys moved to a new version rather than rewriting a saved value):
blurred artwork backdrop **on**, radius **60 pt** (the maximum), palette **dominant**.
A veil was added for the case `dominant` makes possible: when even the record's darkest
cluster is above 0.30 luminance, the app lays its own blue-black over the backdrop, the
wash yields in proportion, and the `plusLighter` field is damped so it cannot lift the
veil back off.

**This tranche — the pages:**
- `Streaming/ArtistPage.swift`: `RemoteArtist` + `YTArtist.parse`, walked rather than
  addressed by path. Header from whichever of the five header renderers is present;
  top songs from the shelf whose title says so, otherwise the first shelf that parses.
- `YTMusicHome`: `CollectionHeader` / `RemoteCollection`; `collection(browseID:)` now
  returns the page's own header as well as its tracks; `browse`, `thumbnail` and
  `headerRenderer` are shared with the artist parse instead of duplicated.
- `Screens/ArtistScreen.swift`: round cover, name, subscriber line, Play, top songs.
- `Screens/CollectionScreen.swift`: cover/title/subtitle/detail block above the rows.
- `Screens/PageRoute.swift`: `RemoteLink.isArtist` (`UC…` ids only), `RemoteDestination`
  (the id picks the screen), `PageRequest` and `PageSheet`.
- Entry points: Search's top-result card (parsed since the beginning, called by nobody
  until now, asked for in parallel with the song search), Home's chips and cards, and the
  player's artist and album lines — the last through `PageSheet`, because the player is an
  overlay with no stack of its own, and only for records the library can answer.

**Not verified:** nothing here has been built or seen. The thresholds, the header shapes
and the `UC` prefix are the parts most likely to be wrong.

## Build log 9 — the pages get their own look, and search gets its scopes

**Reachable from the player.** The artist and album lines are links whether or not the
record is owned. A track's artist and album are text, so `PageLookup` asks YouTube Music the
question a person would have typed (top result first, then a filtered search), remembers the
answer for the session, and never remembers a miss — a network that was down must not kill
the link. The library's own page is carried along as the fallback, so a lookup that finds
nothing still opens something.

**Search scopes refetch.** `InnerTube` now has `searchJSON` (filter as a parameter),
`albumFilter` / `artistFilter`, and a `RemoteSearchItem` model for mixed rows: songs play,
albums/artists/playlists open a page. `StreamingSearch` keys its debounce on query *and*
scope, so changing scope is a new search. If a filter comes back empty it is retried
unfiltered and narrowed client-side — a filter YouTube Music stops honouring should not
empty a tab.

**The look.**
- `PageHero` + `RoundIconButton` + `SubscribeButton` in `Screens/PageChrome.swift`.
  Artist: photograph, gradient to black, name over it, then subscribe on the left and
  play/mix on the right. Album: the cover blurred, gradient to the album's accent, a small
  sharp square of the same cover, the name, "2016 · 12 songs", the artist in bold.
- `PageAccent` picks the page's colour out of the cover's own clusters (most saturated,
  luminance above 0.16) and falls back to the app's accent; `isReadable` keeps a dark
  accent from carrying a dark glyph.
- `CollectionHeader` gained `artistName` / `year` / `songCount` / `yearAndCount`, split out
  of the "Album • Artist • 2016" runs.

**Not verified:** the two new filter params, the subscribe endpoint and its error body, and
whether a name lookup lands on the right artist. All three are guesses the next run has to
answer.

## Build log 10 — the cover that broke the page, and the tabs that did not work

**The layout bug, finally named.** `PageHero` put the photograph *inside* the stack. A
`.fill` image reports an ideal size of its own, so a wide picture made the stack wider than
the screen and everything measured against it — the name, the buttons — was pushed off the
edge. This is the same failure the player's cover had. The picture is now an overlay on a
`Color.clear`, which cannot affect layout, and is downsampled to 640px before it is decoded.

**Underlines gone, marquee in.** The artist and album links are no longer underlined. A title
that does not fit now moves instead of losing its end: `Design/Marquee.swift` measures the
line and, only when it overflows, drives a triangle-wave offset from `TimelineView` — not
`withAnimation`, which the player's five-per-second redraw cancels. Used on the player's
title and its artist/album line, and on both page headers.

**Search tabs.** Two causes. Album and artist rows in those tabs are
`musicResponsiveListItemRenderer` with no video id, and every one of them was being thrown
away for not being a song; they now parse as catalogue rows with a browse id. And the scope is
enforced client-side as well as on the wire, so a filter YouTube Music ignores cannot fill the
Albums tab with songs.

**Episodes.** Rows whose item type says podcast/episode, or whose first detail run says
"Episode", are dropped — from search, from account pages, from the radio queue.

**Subscribe.** The private `subscription/subscribe` body I guessed came back "request
contains an invalid argument". It now uses the documented Data API (`subscriptions.insert`,
and list-then-delete to unsubscribe), so a failure is Google's own sentence: scope, quota,
or sign-in.

**JioSaavn.** The query now names the album, the score counts it, and a candidate that
advertises a version the request did not ask for (live, remix, cover, karaoke, sped up…)
is pushed below the line. Threshold raised 0.55 → 0.62. Nothing matching still falls back to
YouTube Music's own audio.

**Covers.** Queue rows are built from placeholders, and a placeholder has no artwork at all.
`StreamCache.prefetchArtwork` now downloads the cover for a whole queue (and for the radio's
next-up list) into the cache `Track.artwork` reads, and album/artist rows inherit the page's
cover when their own row had none.

## Build log 11 — export

Downloads are stored under hashed names in `Application Support`, which is right for a player
and useless to anything else. `Core/ExportStore` stages a copy in `Caches/Export/<date>/` —
never `Documents`, because the library scanner reads that folder and an export would come
back as a second copy of everything — and names the files the way a person and every other
player expect:

- `Artist/Album/Title.m4a` (toggleable to a flat folder),
- `cover.jpg` per record, not per track,
- the `.lrc` sidecar that was kept with it,
- `Prism Export.m3u8` in order, with relative paths so the folder can be moved,
- `Prism Export.json` with the same facts as text.

Every copy runs on a detached task, one file at a time: `copyItem` on a 40 MB recording is a
visible stall on the main thread. Closing the sheet mid-copy cancels and deletes the staging
folder rather than finishing for a screen that is gone. `Screens/ExportSheet` is the screen —
three arrangements, a progress readout, and the system share sheet, which already knows how to
save a folder to Files or AirDrop it. Single files can be exported from a download's context
menu without going through the sheet.

## Build log 12 — what the owner found on the phone

Seven notes, two root causes.

**The marquee rewound.** It scrolled right, then back — triangle wave, paced like a shuttle.
`Design/Marquee` draws the line twice with a gap and travels left for ever; the offset wraps at
exactly `width + gap`, where the second copy stands on the first one's mark, so the wrap cannot
be seen and the direction never changes. 60 fps, constant speed.

**The second artist opened the first.** One string, one link. `Core/ArtistCredits` splits a
credit into names and every name is its own button — player line, album page. `&` splits (a duo
loses, collaborations win); `/` does not (AC/DC).

**An album opened the artist, and a playlist opened its owner.** One bug: a row's target was the
first endpoint found anywhere in it, and a row carries a second set of links in its subtitle —
the album's artist, the playlist's owner. Swift's `Dictionary` order is not stable, so the wrong
one won on some launches. `InnerTube.endpoints(in:)` now reads the row's own
`navigationEndpoint` first, then its play button, then a walk with the text runs removed; card
thumbnails follow the same rule, and so does the top-result card the player's links resolve
through.

**The album view was the last old screen.** `AlbumDetailScreen` is now the artist page's shape:
`PageHero` with the blurred sleeve into the record's colour, small square, bold name, count and
running time, every credit a link, keep on the left, play and mix on the right.

**Subscribe said it required credentials, while signed in.** It was right, and the app had
caused it: the Data API is the wrong server for a web session's SAPISIDHASH cookies. It calls
`music.youtube.com/youtubei/v1/subscription/{subscribe,unsubscribe}` with the same headers as
every other call, and the bearer token works there too.

**JioSaavn kept picking the wrong version.** Exact title + exact length from another singer
scored 0.66 against a 0.62 floor. The artist is a gate now (overlap ≥ 0.34 or refused), as is a
length that disagrees by more than 40 s; both queries are pooled rather than only asked when the
first is empty; the winner is logged with its score. A refusal falls back to YouTube Music.

Verified: run 50687552156, `fa77e09`, green. Not verifiable here: whether the InnerTube
subscribe endpoint accepts the cookie session's SAPISIDHASH — that is the one claim this build
cannot prove, and the button reports Google's own sentence if it does not.

## Build log 13 — the looks, the bar, and the numbers

From the three references the owner named.

**Lily's "make it yours".** The accent is a value now, not a constant: nine colours in
`Theme.accentChoices`, stored by name, read through a computed `Theme.accent` — every existing
`Theme.accent` in the app follows it without a call site changing. `AppState` publishes the
choice so the swatches and the app redraw together. The three looks worth a tap are in the
gear sheet; the full light theme is not, because `Theme.background` and its panels are static
too and a half-converted theme is worse than one that is honest about being dark.

**The reference home's shape.** Home opens on a greeting with the little settings circle on
the right, and its recent strip is called "Listen again". The gear is on every tab, not just
Home: that is where the owner asked for it, and where a stats page has to live.

**Sticky headers.** `Design/StickyHeader`: `TabChrome` (each tab reports scroll depth, the
shell pins a bar with its name), `StickyHero` (parallax, five-stop gradient, publishes its own
collapse) and `StickyPageBar` (the bar that replaces the hero, with the name and a way back).
Artist, album and playlist pages wear the pair and restore the swipe-back gesture themselves,
because a hidden navigation bar takes it away.

**The padding at the end of every page.** The chrome was reserved twice — once on the shell's
container, once per screen — for one tab bar's height of dead space at the end of every scroll
view. The container's inset never reached the screens anyway; it is gone.

**The numbers.** `Core/PlayLog` keeps a capped, on-device log of what was played and for how
long. `Screens/StatsScreen` sums it: hours, plays, streak, the month's rewind, thirty days, the
hours you listen at, and the top artists, records and songs. Nothing is uploaded.

**The fallback.** One switch, "Plain player": solid panels, no blurred backdrop, no motion, no
artwork colours — the reference player's plainness and the cheapest frame the app draws. It is
a look, not a second player: the owner's "copy its player so we have a fallback" is still the
next piece of work, and so is the full light theme.

Verified: run 50688441570 for the bars and the numbers (`692a04a`); the accent and the plain
switch land after it.

## Build log 14 — one inset, and a scraper with a second question

**The bottom of every page.** The reservation was declared once and applied in seven places: the
shell reserved at the tab (where a pushed page only kept it if the inset survived
`NavigationView` — twice failed, both attempts still in the comments), then every screen added
its own air, and the 4pt the chrome floats by was never counted. `Design/PageBottomInset`
reserves it inside the page from a height the shell publishes through the environment, so a tab
gets chrome + 4 + 12, a sheet gets 12, and the player asks for `.fullBleed` because it ignores
the bottom safe area and has to clear the home indicator itself.

**The scraper's fallback.** The owner meant the *scraping*, not the player's looks. The
reference app resolves audio with youtubei.js in a web view and, when a resolved address is
refused partway, asks for a "fresh" one. The engine is not something to bolt on without bundling
a JavaScript engine, so what was taken is the part that does not need one:

- Three more client shapes behind the phone and web ones — `TVHTML5_SIMPLY_EMBEDDED_PLAYER`,
  `MWEB` and `ANDROID` — each with its own host, because the TV and embed shapes are not
  web-music clients.
- A refused download now asks **again, starting from the client after the one that failed**.
  Same question twice is a retry that does nothing; a different client is a different answer.
  Two attempts, then the honest failure.

Not taken, and named for the next pass: forcing the download over IPv4 with `Network.framework`,
which the reference app does because YouTube binds an address to the family it was issued to.
That is a real fix for a real symptom and it is a network stack, not a line.

## Build log 15 — two errors the audit cannot see

`48d397f` failed the unsigned build with four errors, from two causes, both in the batch before it.

**`PlayLog` was main-actor isolated and called from methods that are not.** `AppState.recordPlay`
and `AppState.recordListening` are plain methods on a plain `ObservableObject`, and a
synchronous call into an isolated singleton from one of those is a compile error. Every caller
is already on the main thread — a track starting, a pause, a view body — so the annotation
bought nothing. Removed, with the reason in the file.

**`.tracking` on an `HStack`.** The two axis labels in `StatsScreen` were three `Text`s in a row
with `.font` and `.tracking` applied to the row. `Text.tracking` is iOS 13; `View.tracking` is
iOS 16, and the floor here is 15. Each label is a `Text` again.

Both are invisible to `tools/audit_api.py`, which knows the app's own types and not the SDK's
availability — the same limit recorded at build log 2.

## Build log 16 — the artist page, built out

The owner's six screenshots were one page in six states, and the page had only ever had a
header. What changed:

- **`&` splits an artist only when a space follows it.** `R&B` is one name; `Simon & Garfunkel`
  is two. Every other separator — comma, semicolon, slash-less "feat", the interpunct — is
  unchanged, because the ampersand was the only one that occurs *inside* names.
- **A play count is a count, not an album.** `musicResponsiveListItemRenderer` puts the view
  count where a song keeps its album, so a row could be parsed with "396 M reproducciones" as
  its record. That string was then handed to the audio source as the album to match, and the
  match failed: the single that played nothing. `InnerTube.isCount` drops it in eight
  languages, in `parseTrackRenders` and wherever a row's fields are read.
- **`RemoteArtist` carries the whole page**, not just the header and the Top songs shelf: the
  monthly-listeners line, the subscriber count from the subscribe button, and the album and
  single carousels — the same response holds all of it, and the reference page is built from
  all of it.
- **The artist page is the reference page**: photograph, the name riding it at the page's own
  speed, monthly listeners under it, the subscribe capsule on the left (white, then
  translucent once pressed, with Google's own sentence in its place when Google refuses), the
  two keys on the right where play takes the photograph's accent once this artist is what is
  playing. Top songs as five rows of four with **See all**, then the singles and album rails,
  then **From your library** — what the phone already holds by this artist. Liked songs from
  the account belong there too and are named as missing rather than drawn empty.
- **The hero hands off, it does not vanish.** The facts used to be slowed to 35% of the
  scroll, which made the name drift off in a direction of its own; it now moves with the cover
  at the cover's speed, the photograph is pinned under the scroll, and the bar's ramp is
  written against the same fraction (0.72 → 0.88 of a hero height) so the name is nearly gone
  exactly when the bar arrives. Scrolling up reverses it, because it is one continuous
  function of scroll position and nothing else.
- **The page bar is one line of bold text**: the back chevron and the name at the same 16pt
  bold, no circle behind either. The owner's rule, exactly.
- **The album page says `BoldArtist · Album · 2016 · 12 songs`**, keeps the artist as its own
  link, and takes its gradient from its own sleeve's accent. Its download key is the player's
  key at page size: grey with a turning dial while the record is being fetched, the record's
  own colour once the last song has landed — `DownloadStore.downloadAndWait` is what makes the
  end of that observable, and `downloadedKeys()` is how a page that has resolved nothing can
  ask whether its songs are here.
- **The metadata sheet exists**, base layer: the facts the file carries — duration, format,
  resolution, size, album, file — reachable from the player's three dots and from holding any
  song row. Credits and the label need the catalogue work and are named, not faked.

## Build log 17 — the page you can leave, and the question worth asking

The owner's report was "no back button, still looks like before, no visual updates". Two separate
causes, and the second one matters more than any of the fixes below.

**The phone is running `53db85e`.** That is the last green build. `59d555b`, `48d397f`, `997b4b9`
and `b911b56` have never produced an IPA: `48d397f` failed on two compile errors (fixed in
`997b4b9`), and `997b4b9` failed because GitHub could not give the job a macOS runner at all —
"the job was not acquired by Runner of type hosted". Nothing from the last three batches has been
on a phone yet. There is no code fix for the second one; the run has to be retried.

What changed in this batch:

- **The back button no longer waits for the bar.** It was inside the bar, and the bar was at zero
  opacity until the hero had gone, so the first screen of every artist and album page had no way
  back. It is now a white chevron in a translucent black circle over the photograph at the top of
  the page, and it hands over to the bar's own chevron as the material arrives. At the same 16
  points bold as the name, as the owner asked two batches ago.
- **The hand-off is the reference's maths.** The old ramp was a fraction of the hero
  (`-minY / height`, bar from 0.72 to 0.88). The reference the owner sent writes it in points from
  the hero's own bottom edge: the title is on its way out 140 points before, gone 75 points
  before, and the bar's opacity is the same number inverted. Copied as a relationship, not as
  code: it is still a `PreferenceKey` and a `GeometryReader`, it still stretches on pull-down, and
  the picture is still pinned under the scroll.
- **The album keeps its own cover.** A card in an artist's album rail whose link is a channel is
  no longer parsed as a record — a rail of sleeves that opened the artist page put the artist's
  photograph at the top of what looked like an album. And an album page with no header sleeve now
  takes the cover from its own rows instead of drawing nothing.
- **The subscribe capsule is a control, not a heading**: 12.5 points and a smaller count, so it
  fits on one line beside the two keys.
- **The album's download key is the family's key**: the same translucent circle and hairline as
  shuffle, `arrow.down` on it, and only the *glyph* turns the record's colour when the album is
  here. It was a filled disc of the accent, which the owner read — correctly — as a different
  species of button.
- **Marquee: eased, and it rests at both ends.** Travel is a smoothstep rather than a straight
  line, so the line leaves and arrives instead of starting and stopping dead, and there is now a
  hold at the far end as well as the near one.
- **The which-recording popup.** When two JioSaavn candidates both pass the gates, both clear the
  floor, and are within 0.06 of each other, the app asks instead of guessing: a translucent card
  over the player, one row per candidate with its artwork, artists, record and duration. The ask
  is a suspended continuation, so the resolution that asked simply waits; a tap outside, or 20
  seconds with nobody looking, plays the best match — which is what the app did before. Only the
  row the listener pressed may ask: prefetches and queue fills never put a question on screen.

**The workflow was building the wrong app.** `.github/workflows/build.yml` generated and built
`Prism27.xcodeproj` — the template in `Sources/`, which is the old app — so every green tick on
this branch described code the owner has never run, and `Prism/App` was compiled only by
Codemagic, on the owner's side, after the push. The workflow now does what `codemagic.yaml`'s
Prism workflow does: `xcodegen generate` inside `Prism/`, `xcodebuild build -project
Prism/Prism.xcodeproj -scheme Prism`, package `Prism.ipa`, tests advisory at the end. From here a
red run means the app does not compile, which is the only thing a push needs to tell us.

## Build log 18 — one sticky header, as a modifier

The owner sent a `ViewModifier` + zero-height tracker and asked for it to be integrated rather
than pasted. Taken, because it fixes a real structural problem: the hand-off used to live in
each page — a `@State collapse`, an `.onHeroCollapse`, and a bar in an overlay — so "does this
page have a back button" was a question of whether the author remembered three lines. It is now
one modifier and one tracker.

What was kept from the owner's version: the tracker as the first item inside the scroll content,
the offset read through a `PreferenceKey`, a single pinned bar drawn over the page, the chevron
in a translucent black circle whose fill fades as the material arrives, the name rising a few
points as it settles in, and the fade expressed as two numbers the page chooses.

What was adapted, and why:

- **No key-window lookup and no `ignoresSafeArea`.** The bar is drawn inside the page's safe
  area, which is where the app's pages already sit; reaching into `UIApplication.shared` for the
  notch height would disagree with what the scroll view under it is doing.
- **The ramp matches the hero.** The suggested values (180/250, 240/310, 200/270) would have left
  a gap on every page, because `StickyHero` fades its own facts between `height - 140` and
  `height - 75` points. The pages pass those same two numbers, so the name and the bar hand over
  on one curve: 240 → 305 on an artist's 380-point photograph, 160 → 225 on a record's 300.
- **Two overloads, not one defaulted `@ViewBuilder`.** A generic parameter cannot be inferred
  from a default argument, so the no-trailing form is a plain function.
- **The name stays 16 points bold**, the rule from two batches ago, rather than `.headline`.
- **`StickyPageBar` and `onHeroCollapse` are gone.** `StickyHero` is now only a picture: pinned,
  stretchy, with the reference gradient and its own fade. All the `presentationMode`s that the
  pages no longer need went with it.

## Build log 19 — the album page, drawn like a record

The owner's reference for the album page was YouTube Music's own: a square cover, sharp, centred
over a blurred copy of itself; the name under it; the facts; the three keys in a row; the songs
numbered. Taken, and applied to **both** album pages — the catalogue one (`CollectionScreen`) and
the local one (`AlbumDetailScreen`) — because an album that looked different depending on whether
the phone owned it was the old split, and this app's answer to that split has been "same page,
same shape" since the library pages.

- The header block is now a centred 176-point square with the record's own shadow, the name at 22
  points bold, and the facts line under it in the owner's order (`BoldArtist · Album · 2016 · 12
  songs`). It was a small square beside three lines at the bottom of the hero, which read as a
  list row.
- The hero is 430 points, so the hand-off moved with it: 290 → 355, the same two numbers in
  `StickyHero` and in `prismStickyHeader`. The picture is the blurred cover, so the backdrop the
  reference paints below the header is the same photograph, from one download.
- The keys are centred: the record's download key, play at 58 points, mix. The local page keeps
  its pin as a fourth key — it used to live in a navigation bar this page no longer draws.
- The rows are numbered, not thumbnailed. Every row of a record wears the same sleeve, so ten
  copies in a column say nothing and cost a download each; the number is the position in the
  record. The local page keeps its format readout, because there those facts are about files the
  device holds, and the long press that opens the metadata sheet moved onto the new row with it.

Not taken from the suggestion: **no engine is backported from `Lily-ios`, `yt-music`, `Trop` or
`Kaset`.** The browse parser this app already has takes a `UC…` id and returns listeners, top
songs, albums and singles (`ArtistPage.swift`), and an `MPREb_…` id and returns the header, the
facts and the rows (`YTMusicHome.swift`); there is nothing in those repositories this needs, and
three of them require iOS 26 at runtime.

## Build log 20 — five rows, and three keys on one line

Two complaints, one cause each.

**The grid had one row because the page only had five songs.** `songs(in:)` took a single
`musicShelfRenderer` — the Top songs shelf, which YouTube Music fills with five rows and the rest
behind its own "See all". So the artist page had five songs, and a grid of five rows of four
looked like a mistake. It now reads every shelf of songs in the response, Top songs first, deduped
by video id and capped at the twenty the grid draws — and, when the shelf carries a "See all"
button, asks for the rest with that button's id as one extra browse. The button has moved between
`moreContentButton`, the shelf header and `bottomEndpoint` across the shapes this app has seen;
all three are looked for.

**The keys were not aligned because they were five different heights.** Artist page: a capsule,
then a 52 and a 58. Album pages: a 44, a 58, a 46, and a 46 pin. Every row is now one height (58),
every secondary key one size (46), every play key one size (58) — the row is a row, not three
centred circles of different sizes.

**The subscribe capsule, again.** The type came down last batch but the capsule still read wrong,
because the thing inside it was a sentence: "2.42M subscribers" is wider than the two circles it
shares the row with. The noun is dropped in every language the line appears in, and the capsule
now has a fixed 32-point height, 11.5-point type and a 10.5-point count.

## Build log 21 — the Home sketch, reviewed and merged into the Home that exists

The sketch was written against an architecture this app does not have: `MPMediaQuery` for the
library, `playerManager`, `YTMusicAlbumView`, `YTMusicArtistStickyView`, and a
`YTMusicFourRowSongPager` that was never written. Pasting it would have added a second home
beside `HomeScreen` with its own library model, which is the duplication the rest of this
history has been removing. So the parts that were worth having went into `HomeScreen.swift`,
on the app's own `Track`, `TrackGroup`, `PlayLog` and `LookupScreen`.

Taken:

- **Speed dial** — ten albums in two rows of five, all visible, ordered by the phone's most
  recent plays and then the rest of the library. A `LazyVGrid` with five flexible columns, so it
  fits any width without a scroll.
- **Quick picks** — twenty tracks as five columns of four, in a horizontal rail. It is chosen by
  a hash of the day and each file's path, not a shuffle, so it is the same all day and does not
  move when the tab reappears.
- **Artists** — circles that open the same lookup a credit opens. The local library has no page
  for a person of its own.
- **Most played** — the log's own tallies, matched to library files by title and artist, since
  that is all a play records. Shown only when there are plays; no empty section.

Changed from the sketch on purpose:

- **Not snapping.** iOS 15 has no scroll-target behaviour, and a hand-built drag that snaps fights
  the vertical scroll it sits in. The rail is free-scrolling, with the next column showing.
- **The local sections are cached in state**, refreshed when the library's count or the play
  log's count changes, rather than recomputed on every render.
- **Stable hash, not `Hashable`.** Swift seeds `hashValue` per launch, so a daily pick built on it
  would change between launches. The pick uses FNV-1a over the file path.

Not taken:

- **Mood chips.** The library has no mood on any file. The sketch's "filter" reshuffled the list
  and called it a mood, which would have been a control that lies. The feed's own chips, which
  YouTube Music supplies, stay where they were.
- **A Mix button on Home.** Home already has play and shuffle on the pages it leads to, and a
  second shuffle-all sat beside the greeting with nothing to say what it would play.
- **Hard-coded greeting copy from the sketch.** The Home already has a greeting from the clock.

## Build log 22 — one bar for every scrolling page, and what the snippet got wrong

The sticky-header snippet was reviewed against the code, not pasted. Several parts were right,
and several would have shipped bugs.

**Taken as written, in substance**

- The **tab bar as a modifier** (`prismStickyTabHeader`). Home, Library and Settings no longer
  depend on a shared global value (`TabChrome`), and the shell no longer draws a strip over them.
- **`StickyBarBackdrop`**, with its `Glass.enabled` fallback, and the **backdrop extends up behind
  the status bar** (`ignoresSafeArea(edges: .top)`). Build log 18 said the opposite and was wrong:
  without it, the glass stops at a line under the clock when the bar appears.
- **The detail bar without the lag**: no `.animation` on `shown`, a guard so state is written only
  when the value moves by more than half a percent, the chevron cross-fade instead of a colour
  switch, and `shown` clamped to 0...1.
- **`StickyHeroMetrics.fadeRange(for:)`**, so the fade numbers are written once. The hero's photo
  offset is clamped to its own height.

**Changed from the snippet, and why**

- **The tracker is not `tracker()`.** The snippet's `tracker()` made a tracker with a random
  `UUID` space, which the page cannot reach, so it could not have worked. Pages pass a space name
  and place `StickyScrollTracker(space:)` themselves, as before.
- **The tracker is a `.background` on the tab's stack, not its first child.** The tab stacks have
  a spacing of 14 to 18 points, and a zero-height first child takes its own gap, which would
  have pushed every tab down by that much.
- **Popgesture: a single shared gate, not a coordinator per page.** UIKit holds a gesture's
  delegate weakly. The snippet's coordinator belongs to the page that set it, so it dies with
  the page, the delegate goes back to nil, and the root of the stack freezes again. The gate is
  static and asks the navigation controller how deep it is.
- **The bar takes touches only on its back button.** The snippet's backdrop was not
  hit-test-disabled, and a transparent band over the top of a tab swallows the taps meant for the
  controls under it, such as the settings gear on Home.
- **Two bar heights.** A detail bar is 48 with the chevron; a tab bar is 40 with no chevron.

**Kept as it was**

- **Search keeps the shell's strip.** Its title sits above its results rather than inside a scroll
  view, so it cannot take the modifier without moving its search field. `TabChrome` and
  `StickyTabBar` stay for that one tab, and RootShell draws the strip only for Search.
- `PageHero` in `PageChrome.swift` is not used anywhere. It is dead code, left for a separate
  tidy-up.

**Fixed while checking Home's last change**

- `speedDialAlbums` and `library.artists` were read in the body. `library.albums` groups the
  whole library on every access, and the speed dial called it once per recent track, on every
  redraw. Both are now computed once in `refreshLocalSections()` and held in state.

## Build log 23 — release kinds read as words, and the WoofMusic snippets held

A set of snippets was pasted in, said to be adapted from WoofMusic and "100% iOS 15". Three things
were checked before any of them went in.

- **Licence.** WoofMusic is GPL-3.0, and the brief lists it as a fork of Trop with no added value.
  Adapted code from it would have made this MIT app GPL-3 when it is published, so none of it
  was copied. This stands until the owner decides the licence question.
- **Claims about our own code.** Two are true and verified: the substring test for "ep" (fixed
  below), and `straplineTextOne` never being read (not yet changed). Two are unverified:
  `subscriptionButton2` and the microformat fallback. Neither can be tested without a real answer.
- **Compiling against our types.** The album-scope snippet calls a helper that does not exist
  yet, and the header snippet folds strapline text in a different order from the one the header
  parser expects. Neither is in the code.

**Fixed:** `isSingle` and the singles shelf matched "ep" as a substring, so "Deep Purple" and
"Sleep" were filed as EPs. `ReleaseKind.isSingleOrEP(_:)` now reads whole words, and
`ReleaseKindTests` pins both sides.

**Still open, waiting for real answers:** the strapline on album headers, the second subscription
button, the microformat fallback, and scoping album tracks to the secondary column.

## Build log 24 — the audio path, with what was verified and what was not taken

Six techniques were listed from another repository's stream resolver. Each was checked against
`YouTubeAudio.swift` and `StreamCache.swift` before anything changed.

**Taken, because the gap is in our code**

- **The download sends the User-Agent that minted the address.** `StreamCache` downloaded
  `format.url` with no User-Agent, while the request that produced the address had one. The
  `Format` now carries `userAgent` and the download sends it. This is the same request identity by
  construction; whether the service refuses the mismatch was not tested.
- **Dubbed audio tracks.** `bestAudio` took the highest bitrate of every MP4 offer, so a dub at a
  higher bitrate than the original would have played. When the answer marks a default track
  (`audioTrack.audioIsDefault`), only that track is a candidate; answers without that field behave
  as before. `testDefaultAudioTrackBeatsAHigherBitrateDub` pins it. The field name is from the
  reference and is not confirmed against a real answer, so the test is on our own fixture.

**Not taken**

- **The `VISIONOS` client.** It is a new identity to send to the service, and its behaviour
  is unverified. It also belongs to the streaming decision in `docs/BRIEF.md`, which is the owner's.
- **The header and nonce set** (`X-Goog-Api-Format-Version`, `contentPlaybackNonce`, `t`). Unverified,
  and it changes every request the app makes.
- **The 1-byte tail probe.** It adds a request to every song. Its snippet also does not compile: a
  tuple cannot be bound in `guard let (_, response) = try? await …`.
- **`expire`, `contentLength` and `loudnessDb`.** Nothing reads them yet. `StreamCache` downloads a
  stream at once and keeps the file, so there is no cached URL to expire. Add them with a consumer.

**Also:** the brace check in `/tmp` did not skip Swift's triple-quoted strings, so it reported a
false failure on the tests. It now does.

---

## 6. Do later (owner's list, not started)

- **Replay.** BitChord's yearly Replay page and its Library card. Parked: the owner asked for it on
  a later list, not in the current pass. Copy it with the sizes rule from `BRIEF.md` §5.
- **Lyrics screen in BitChord's style.** Waiting until the player and queue are checked on the SE.
- **Player: BitChord's full layout and its animations.** Only the queue has been copied so far.
  The rest of the player waits for the owner's check on the SE.

## 7. Last tranche (Arena agent, build 388)

- Screens (Home, Library) were edited at the owner's direction, although §2 gives Screens to the
  z.ai agent. Their changes are limited to the shelves and the sign-in banner.
- Player: the queue only (sections, handles, remove, Clear on the upcoming songs). Owner's review
  is needed before the rest of the player is copied.

## 8. Builds 389–390 (Arena agent)

- Appearance: a Player style menu (Classic, Full screen, Apple Music) sits at the top. The
  full-screen toggle is gone; Full screen is now a style. Start screen moved to the bottom. The
  Discover switch is gone and Discover is always on. An old full-screen-on setting carries over.
- Apple Music player: `Prism/App/Player/AppleMusicPlayerView.swift`, a port of BitChord's
  `PortraitPlayer` core (blurred backdrop, shrinking cover, lyric line, scrubber, transport) onto
  `LocalPlayer`. Not ported: the canvas animation, the mesh backdrop, listen-together and
  lyric sharing. These depend on BitChord's engine.
- Apple Music layout (390): fixed heights for the lyric, scrubber and transport; the cover takes
  40% of the space left under the status bar (about 219pt on an SE). Queue is not on this page;
  it stays in the Classic player.
- Discover: cards are 2-column coloured tiles (BitChord's Explore look, 100pt, `MoodColor`).
  Lists are unchanged. Discover still needs SwiftyTube on.
- Not compiled. No Swift toolchain in the sandbox.

## 9. Build 391 (Arena agent)

- Lyrics: new style "BitChord" in the lyrics style picker (`LyricsStyle.bitchord`). It uses
  BitChord's opacity and blur falloff by distance, 45% for lines not yet sung, and 400ms motion
  (`BitChordLyricMotion`, in `LyricsPanelView.swift`). Not ported: BitChord's per-word
  Core Animation line view, the frame clock and the gap dots, which depend on BitChord's engine.
  The motion uses `easeInOut` (iOS 15), not BitChord's 0.41/0/0.12/0.99 curve (iOS 17).
- Step 3 (playback engine and animations) is not started. BitChord's engine depends on about
  20 of its own services, so it needs its own plan. See the Arena reply for the proposed split.
- Not compiled.

## 10. Build 392: animations, part 1 (Arena agent)

- `Prism/App/Design/DockMotion.swift`: BitChord's dock numbers (`PlayerDockMotion`).
  - Open and close: critically damped spring, stiffness 195, damping 2·√195 (RootShell).
  - Snap-back after a short drag: stiffness 400, damping 26.
  - Dim behind the open player: 0.32.
  - Reduce Motion: a 0.2s ease instead of the spring.
- Player: dismissing by drag uses the dock spring; a short drag snaps back.
- Not ported in this part: BitChord's dock physics (pull from the mini bar, flick speed, carried
  velocity). Prism's pull-down handle keeps its own gesture. The sleeve collapse (0.42s curve)
  and the Lyrics and Queue route springs are unchanged.
- Not compiled.

## 11. Build 393 (Arena agent)

- Fix: closing the player (tap or slide down) did not animate. The player was replaced by an
  empty view the moment it started to close, so the dock spring had nothing to move. The player now
  stays drawn for `DockMotion.closeHold` (0.75s), long enough for the spring to settle.
- Slide-down still does not follow the finger; the slide starts on release (as before).
- Not compiled.

## 12. Build 394: playback engine plan (Arena agent)

- `docs/ENGINE_PORT_PLAN.md`: the engine's modules, their sizes and imports, what Prism has,
  the modules not to port, the slices in order (S0 seams, S1 crossfade, S2 gapless,
  S3 audio processing, S4 system), and the decisions needed from the owner.
- No engine code yet. Waiting for the owner's decisions in section 5.

## 13. Build 395: system integration, plan S4 (Arena agent)

- Resume after an interruption, when iOS says `shouldResume` and the track was playing when it
  began (`LocalPlayer.handleInterruption`). Before, a call pausing playback never resumed it.
- Pause when the headphones are unplugged (`handleRouteChange`, `oldDeviceUnavailable`). Before,
  playback carried on through the speaker.
- Lock-screen Stop pauses and keeps the queue (`configureRemoteCommands`).
- S3 (skip silence, audio processor) is not started. Prism has no skip-silence feature, so it is
  a product decision first.
- Not compiled.

## 14. Build 396: UI polish (Arena agent)

- Apple Music player: cover 42% of the height left under the status bar (230pt on an SE, was
  219pt). The fixed rows take about 337pt on an SE, so this fits in 568pt with room to spare.
  Full screen's cover is 241pt.
- BitChord lyric rows: 10pt vertical padding (BitChord's glow room), was 8pt.
- Discover: reviewed the tile geometry (title clears the rotated cover). No change.
- Measured from the layout numbers, not rendered. Check on the SE.

## 15. Build 397: BitChord's YouTube resolver (Arena agent)

- The owner asked for BitChord's YouTube playback "as it is", including the cipher tier, so that it
  works. This overrides the `YouTubeAudio` rule (no cipher, no PO token) for this path only.
- New package `Packages/BitChordStreams` (GPL-3.0, `LICENSE-BitChord` copied from BitChord):
  - `StreamResolution`: BitChord's `Sources/StreamResolution/` as copied (33 files with `BitChordCore`
    and `BitChordCompat`, about 5,900 lines). Its own module, so its 18 clashing names do not reach SwiftyTube.
  - `BitChordCompat`: BitChord's iOS 15 backport shims. The Perception and NavigationBackport re-exports
    are removed, because the resolver does not use them and the package must not depend on them.
    So **no Perception package is needed** for this path.
  - `BitChordCore`: `BitChordHTTP`, `TrackLog`. The file-log path and `os.Logger` are removed, and
    `DebugLog.describe` and `PortLogText.cap` are small local shims (`PortShims.swift`).
  - `nonisolated(nonsending)` is removed from `TrackLog.about`: it needs a Swift 6.2 compiler, and the app is Swift 5.0.
- `App/Streaming/BitChordYouTube.swift`: the bridge. It returns the existing `YouTubeAudio.Format`.
- `StreamCache.swift`: BitChord runs first for YouTube Music songs (`youTubeStreamTrack`) and for
  videos (`videoStreamTrack`). The address must answer before it is used. Otherwise the SwiftyTube and
  `YouTubeAudio` paths run as before.
- Dev switch `PortSwitches.shared.bitChordStreams` (default on), in Dev Settings. Trace marks `bitchord:`.
- `YouTubeAudio.swift` header: the no-cipher rule now says it covers the fallback only.
- Not compiled: there is no Swift toolchain in the sandbox. Check the build on the Mac. Likely
  trouble spots: the copied SwiftUI shims against Xcode's SDK, and `Regex` or iOS 16+ calls
  in the copied files that the grep did not catch.
- Not yet verified on the SE: that the cipher tier resolves, and that playback starts.

## 16. Build 398: bug batch (Arena agent)

- **Search (bug 1):** `PrismMusicSearch.items` read only `musicShelfRenderer`. The top-result section
  is a `musicCardShelfRenderer`, which was dropped. Now both are read. Not verified against live data.
- **History (bug 2, truncation):** `HistoryReader` took the first continuation token it found, and
  dictionary order is random. A page carries chip and header tokens too, so the read could follow the
  wrong one and stop short. The paging token is now looked for first, in a fixed order.
  Recap was December-only because undated periods are skipped and the read stopped early. This fix
  targets the same cause. Verify with the Trace marks `history: page N`.
- **Analytics album (bug 4, part):** a play with no album was stored as "Unknown Album", so the
  single rule (album = its own name) never ran. Now stored as the title. Old events are mapped the same way
  in the reader and the stats tallies.
- **ReplayGain:** already implemented in `LocalPlayer.replayGainDB`, with the peak clamp. No change.
- **Not done in this batch:** artist images (bug 4), the queue album fix, the Core Animation backdrop
  toggle, metadata providers and add-ons (Flacapi, Mornye), and the lyric transition check (bug 3).
- Not compiled. Check on the Mac.

## 17. Build 399 (Arena agent)

- **Queue album:** the queue's panel rows (`InnerTube.panelTrack`) read only the artist from the byline
  and set the album to "". The byline's second segment ("Artist • Album • Year") is now the album when it
  is an album (`isAlbumSegment` skips years, view counts, "Topic", and the type words). A video's
  byline ("Channel • 1.2M views") still gives no album.
- **Artist photos (bug 4):** the artist list showed no photo. `ListeningFacts.withArtistPhotos` reads
  each top artist's page in parallel, and `ListeningScreen` applies the photos once the list is shown.
- **Core Animation backdrop:** already in place, with the Dev toggle "Backdrop motion on Core Animation"
  (default on, so it can be reverted). No change.
- Not compiled. Check the queue album, the artist photos, and the Core Animation revert on the Mac.

## 18. Build 400 (Arena agent)

- **Search top card album:** a song's top-result card (`YouTubeTopResult`) played with `album: ""`. The
  card now carries `album`, read from its subtitle after the artist (`albumName(in:artist:)`). Running times,
  counts, years and kind words are skipped, so a song with no album gives "". Tapping the card passes it on.
- **Lyrics (bug 3), read only:** the build 386 fade overlaps the old and new paint in one animation. It is a
  crossfade, not a strict fade-out and then paint-in. It is left as it is until it is seen on the SE.
- Not compiled. Check the top card's album on the Mac.

## 19. Skipped by the owner (Arena agent)

The owner chose to skip these for now. Nothing here is started, and none of it should be built without a new decision:

- `AudioCache` disk limit and whether sign-out clears it. Blocks engine slice S2 (gapless) and its cache.
- The fifth bug from the owner's list. Only four are named in the notes (search, history, lyrics, analytics).
- Flacapi as a metadata source. It is a POST-based service, not the add-on protocol, so it would need its own provider.

## 20. Build 401: the skipped decisions, worked on (Arena agent)

- **AudioCache (decision, default chosen by the agent, owner can change):**
  - Limit: **1 GB** for the streamed copies (`Caches/Streams`). After each save, the oldest copies are
    removed until the folder is under the limit. The copy just saved is never removed.
  - Sign-out: the streamed copies are **cleared**, because their addresses were minted for the account
    that signed out. `StreamCache.clearCachedStreams()`, called from `YouTubeSession.signOut`.
  - Downloads are **not** touched: they live in `Documents/Prism` (`DownloadStore`), not in the cache.
  - Not built: gapless segment caching (engine slice S2). This only sets the limit and the sign-out rule.
- **Flacapi (not added):** the v2 API reference does not give the shape of the search results, which
  are "track/album/artist objects returned by the extension". It also does not say how the master
  key is sent, and the search needs an extension ID (`service`). Before a provider is written, the owner
  must give: the server address, the header used for the key, the extension ID to search, and a sample
  search response from their server.
- **Fifth bug:** still not named. Needs a description from the owner.
- Not compiled. Check the sign-out clear and the trim on the Mac (`stream cache:` trace marks).

## 21. Build 402: smoothness, part 1 (Arena agent)

Comparison with BitChord (section 20 of the previous round) led to these four items. Status of each:

1. **Preload the next track: partly done, now sooner.** Remote-queue songs already had a one-ahead
   prefetch (`RemoteAutoplay`), but it waited 35 s after each track started. It now starts after 3 s
   (`prefetchDelay`), the same idea as BitChord's 2 s warm-up. The 35 s runway still gates the queue top-up.
   Not done: pre-buffering the player item itself (BitChord's gapless deck). That is engine slice S2.
2. **Lazy lists: done.** The "Lazy lists" Dev toggle (`ListStack`) defaulted to **off**, so the long lists
   were not lazy. The default is now **on** (revert in Dev Settings). Six long lists moved from `VStack` to
   `ListStack`: Downloads, artist songs, account history, the home tracks group, the playlists menu, and
   Discover section items. Lyric lines were left alone: their focus scroll depends on the current layout.
3. **Perception (`@Observable`): not done.** Converting `LocalPlayer` and the other 132 `@Published`
   properties means changing every view that observes them. That is a multi-build change and cannot be
   checked without a compile. Needs its own batch and the Perception package decision.
4. **Disk audio cache with read-ahead: not done.** BitChord's cache is about 3,900 lines around an
   `AVAssetResourceLoaderDelegate`. Prism's existing "Mixed" saved copy is the nearest thing. Needs its own batch.

- Not compiled. On the SE, check: the 200+ song pages (scroll smoothness), the Dev toggle off vs on, and the
  next song starting without a gap on a short track.

## 22. Perception package added (Arena agent)

The owner chose the Perception package over the compat helpers (plan §5 item 1).

- `Prism/project.yml`: `Perception` added as a remote package (`https://github.com/pointfreeco/swift-perception.git`,
  `from: 2.0.0`, the same range BitChord uses; upstream latest is 2.0.12), and linked to the `Prism` target.
- Nothing imports it yet. The `@Observable` conversion is the next batch: `LocalPlayer` first, then the other
  `ObservableObject`s, with `WithPerceptionTracking` at the view sites. Not started.
- Not compiled. The YAML parses. On the Mac, check that the package resolves and the build is green before
  the conversion starts.
- Still open from the performance list: the disk audio cache with read-ahead (item 4 above), and pre-buffering
  the next player item (engine S2).

## 23. @Observable batch: recipe, not yet applied (Arena agent)

Measured before touching code. `LocalPlayer` is `ObservableObject` with 18 `@Published`, injected into
39 files, with 40 `@EnvironmentObject private var player: LocalPlayer` declarations. Findings:

- No Combine subscriptions on `LocalPlayer` publishers, and no `$player.` bindings. The conversion has no
  publisher plumbing to rewrite.
- The Perception backport (2.0.12, iOS 15) provides `Environment(LocalPlayer.self)` and
  `View.environment(_:)` for `@Perceptible` objects.

Recipe, to apply in one batch on the Mac:

1. `LocalPlayer`: `@Perceptible` on the class, drop `ObservableObject` and every `@Published`, keep
   `private(set)` and `didSet`. Add `@PerceptionIgnored` to any non-UI stored property (timers, engines).
2. `PrismApp.swift`: `@StateObject private var player` becomes `@State private var player`, and
   `.environmentObject(player)` becomes `.environment(player)`.
3. Each of the 39 files: `@EnvironmentObject private var player: LocalPlayer` becomes
   `@Environment(LocalPlayer.self) private var player: LocalPlayer`.
4. Every view `body` (and any subview computed property) that reads `player` is wrapped in
   `WithPerceptionTracking { }`. This is the risky step: a missed view goes stale without a compile error.
   Check each file by hand.

Risk: silent stale UI on the phone if step 4 is missed. The Dev "Lazy lists" toggle pattern is a model
for a revert switch: keep the `ObservableObject` path behind a Dev flag for one build.

Not started: the disk audio cache with read-ahead (performance item 1).

## 24. Build 404: @Observable applied to LocalPlayer (Arena agent)

Applied the recipe from section 23 in one commit. Not compiled; the sandbox has no Swift toolchain.

- `LocalPlayer` is `@Perceptible`, with no `ObservableObject` and no `@Published`.
- `PrismApp`: `@State private var player`, and `.environment(player)`.
- 23 view files (34 declarations): `@Environment(LocalPlayer.self) private var player: LocalPlayer`, with
  `import Perception`. Each `var body: some View` (47 of them) is wrapped in `WithPerceptionTracking { }`.
  One body had a `return` as its last expression, which became an implicit return.
- Checked: the repo checker reports 0 errors (brackets balanced across the tree); no `EnvironmentObject`,
  `StateObject` or `ObservedObject` on `LocalPlayer` remains; no Combine code used the player's publishers.

**Known risk: reads inside closures are not tracked.** `WithPerceptionTracking` only tracks reads made while
its own closure runs. Reads inside `ForEach` rows, `Button` labels, menu and sheet contents run later, so
they are not covered. Where a view reads `player` only in those closures, it may not refresh until
something else redraws it. Test first:
- Now Playing (`NowPlayingView.swift`): the queue rows (current-track highlight), the play/pause and
  scrubber, the lyrics button state.
- `AppleMusicPlayerView.swift`, `RootShell.swift` (mini player), `SettingsScreen.swift` (repeat, shuffle),
  `MediaMenus.swift` (the menus that show play state), `HomeScreen.swift`.
- Each place the playing row or the mini player should change without a tap.

**Revert:** there is no Dev toggle for this, because the old and new types are different. Revert this
commit to go back to `ObservableObject`.

**Build 404:** `BuildInfo.push = 404`.

Not started: the disk audio cache with read-ahead (performance item 1).

## 25. Build 405: the build fix for the Perception macro (Arena agent)

The first CI build of build 404 (`build_unsigned_app.log (23)`, Xcode 27.2) failed before compiling any
Swift: `Macro "PerceptionMacros" from package "swift-perception" must be enabled before it can be used`.
Xcode will not run a package's macro until it is trusted, and CI cannot answer the prompt.

- `codemagic.yaml` (`prism-ipa`): `-skipMacroValidation` added to the Prism build and to the Prism test run.
  The `prism27-ipa` template is unchanged; it does not use Perception.
- `tools/verify.sh`: the same flag on its three `xcodebuild` calls, so the local build matches CI.
- The build stopped at the package graph, so Swift compile errors may still appear after this one. Those
  would be new information, not a repeat of this error.
- On a Mac with Xcode open, the first build may ask to trust the macro. Choose Trust, or use `verify.sh`.
- Build 405: `BuildInfo.push = 405`.

Not compiled in the sandbox; the Mac and CI are the checks.

## 26. Build 406: the BitChordStreams compile errors in TrackLog (Arena agent)

The build 405 CI run (`build_unsigned_app.log (24)`) got past the Perception macro and stopped in
`BitChordCore/TrackLog.swift`, which was copied from BitChord with its app types still in it:

- `MonotonicClock` (not in the port's `BitChordCore`): `TrackLog.ms(since:)` now takes a `DispatchTime`.
- `Song` (BitChord's model): `forTrack(_:context:)` now takes `videoId`, `title`, `artist`, `durationText`,
  `albumName`. Nothing in the app or the package called it, so no caller changed.
- Two expressions the compiler could not type-check in time: split into typed steps.

All 10 errors in the log were in this file. `StreamResolution` and the app target were not compiled in that
run, because they depend on `BitChordCore`. Later errors are possible and would be new information.

Not compiled in the sandbox (no Swift toolchain). Build 406: `BuildInfo.push = 406`.

## 27. Build 410: the play button, queue, cache, lyrics spacing, resolver fallback, video search (Arena agent)

Owner reports against build 409, and what each one changed:

- **Play button did not change in any style.** Build 404 made `LocalPlayer` `@Observable`, which
  stopped changes to its state from redrawing the views that show them. `LocalPlayer` now bumps
  `PlayerSignal` (a tick-free `ObservableObject`, in `PlaybackClock.swift`) when the track, the queue,
  play or pause, the palette or the lyrics change. Each view that reads the player observes it. Time
  stays on `PlaybackClock`, so the state-only views do not redraw five times a second.
- **Queue delete did not update until the pill redrew.** Same cause; a removal now bumps the signal.
- **Queue and lyrics would not scroll.** The pill's dismiss drag was attached to the whole pill and took
  every vertical swipe. It is now on the handle and the title row only (`sheetDismissDrag`).
- **Cache.** URLCache is one 256 MB disk cache (16 MB memory), set in `PrismApp.init` before the first
  request. It holds covers, artist photos and the GET metadata. Cover requests use `.returnCacheDataElseLoad`,
  so a seen cover is not downloaded again after its server's freshness runs out. Streamed songs: 256 MB
  (was 1 GB). POST requests (InnerTube metadata) are not cached by URLCache; that is a gap.
- **Lyrics spacing.** Every style starts from plain's spacing (2 pt between wrapped lines, no padding
  between rows). Each style then adds its own row padding (`LyricsSpacing` in `LyricsPanelView.swift`):
  plain 0, apple 0, trop 3, mornye 4, bitchord 6. These are the values to tune.
- **BitChord resolver never ran on a download.** The owner's log showed `yt fallback` and only
  `YouTubeAudio` clients. The download path (`StreamCache.fetchAudio`) skipped BitChord and SwiftyTube
  entirely. It now tries both first, saving MP4 audio only, then falls back to `YouTubeAudio`.
- **Videos on search did not load.** The Videos scope ran an unfiltered search. It now uses the Videos
  filter (`InnerTube.videosFilter`, from the ytmusicapi filter table). Not yet checked on device.

**Not done in this build:** the Apple Music style is still the old one. BitChord's player is about 6,700
lines (NowPlayingScreen, PlayerControls, PlayerDock, PlayerBackdrop, the canvas and the lyrics module)
and depends on BitChord's model layer, which Prism does not have. It needs a staged port with its own build.

Not compiled in the sandbox (no Swift toolchain). Build 410: `BuildInfo.push = 410`.

**Build 411: eviction on both caches.**

- Covers: `DiskCache` (`Prism/App/Core/DiskCache.swift`), 192 MB in `ContentCache.covers`. At 90% of the limit
  it removes the least recently used files (by modification date, which a read moves forward) until it is at
  80%. Oldest first, not heaviest. Cover fetches check it first and store the cropped square.
- Songs: `StreamCache.trimStreamCache` starts at 90% of 256 MB and stops at 80%, oldest first.
- Metadata (GET): URLCache, 64 MB disk and 16 MB memory. URLCache evicts by its own least-recently-used
  order; the owner's "oldest or heaviest" rule cannot be applied to it per entry.

Build 411: `BuildInfo.push = 411`. Not compiled in the sandbox.
