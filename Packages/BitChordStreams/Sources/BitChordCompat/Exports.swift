// BitChordCompat is the iOS 15 backport layer for the copied BitChord resolver.
//
// The Perception and NavigationBackport re-exports from BitChord's original are removed: the
// resolver uses neither, and this package must not depend on them. Only the shims below remain.
