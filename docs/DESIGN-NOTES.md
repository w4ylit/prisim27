# Design notes

Decisions about how the app looks, kept here so they can be picked up later.

## Parked on purpose (revisit when wanted)

- **Text sizes and contrast stay as they are.** The owner wants the text readable on iPhone SE
  screens. The small labels (8–10pt) and the 40% tertiary text are deliberately unchanged. If
  this is revisited, raise the smallest sizes to 11–12pt and lift tertiary text to about 55–60%,
  checking each change on an SE-sized screen first.
- **Artwork-driven colour.** Tint each screen's accents from the album art, the way BitChord's
  replay page does. Not needed now; the fixed palette in `ListeningPalette` is what is used.

## Done or in progress

- **Depth without weight.** Panels get a soft, low shadow and a faint top edge. The shadow sits on
  the panel's background shape, so it is not clipped. Kept light so the screen does not feel heavier.
- **Consistent spacing.** Card padding comes from `Theme.cardPadding` (14pt) rather than a bare
  number in each view. Section and item gaps are named in `Theme` as well.
- **Motion.** Cards and rows give a quick, gentle press response (`RowPressStyle`). Home shelves
  ease in as they load. Sheets and page pushes keep the system's own motion.

## Build tooling

- Builds run on Codemagic (`codemagic.yaml`), with XcodeGen generating the project.
- xtool was considered as a way to build on Linux or Windows. It needs the iOS SDK taken from
  Xcode on a Mac once, and an Apple Developer account to sign and install. It is not used yet.
