# Opus, vendored

Xiph Opus **1.4**, unmodified source, BSD-licensed (`COPYING`), compiled as a C
target inside a local Swift package. iOS ships **no Opus decoder** — not in
AVFoundation, not in AudioToolbox — so a `.m4a` that contains Opus is a file the
system refuses outright. This package is the decoder.

## What is here

```
Sources/OpusC/        the official tree: include/, src/, celt/, silk/, silk/float/
Sources/Opus/         OpusDecoder.swift — one packet in, interleaved float PCM out
```

Removed from the official tree, because they are demos and tests rather than
library code: `src/opus_demo.c`, `src/opus_compare.c`, `src/repacketizer_demo.c`,
**`celt/opus_custom_demo.c`**, `celt/dump_modes/`, `celt/tests/`, `silk/tests/`,
and the x86/ARM assembly paths (the generic C paths are used instead, which is
what every portable build does).

That bold one cost a build. It is a demo program with its own `main()`, it lives
in `celt/` rather than `src/` where the other demos are, and it compiled without
complaint — then collided with the app's own `main` at link time:
`duplicate symbol '_main'`. `tools/check_vendor.py` now runs before the build and
refuses any vendored C file that defines `main`, lists a demo/test by name, or
contains a `tests` directory.

## The build flags, and why each one is required

| Flag | Why |
|---|---|
| `VAR_ARRAYS` | Chooses the temporary-allocation mode. Without one of `VAR_ARRAYS` / `USE_ALLOCA` / `NONTHREADSAFE_PSEUDOSTACK`, `celt/stack_alloc.h` refuses to compile. `VAR_ARRAYS` is the portable choice. |
| `OPUS_BUILD` | Builds against the tree's own headers rather than an installed libopus. |
| header paths `celt`, `silk`, `silk/float`, `src` | `silk/float` is **not optional**: `silk/enc_API.c` calls `silk_encode_frame_FLP`, so a tree without it fails to link. |

The float back-end is the default and is used deliberately; a fixed-point build
would be smaller and slower on this hardware for no benefit.

## How it was verified

Not by "it compiled". On the build machine, the exact source set in this package
was compiled with the flags above, then:

1. A 3-second 48 kHz stereo sweep was encoded at 128 kb/s —
   `active bitrate 139.3 kb/s`, which is a sane rate for that request.
2. The bitstream was decoded back and cross-correlated against the source.
3. Best correlation **0.99997 at lag 312 samples** (6.5 ms) — the lag is Opus's
   algorithmic delay, exactly as documented.

Getting to that number took two wrong turns worth recording, because both will
bite anyone who repeats this:

- A naive "does the energy match" check said the codec was broken. It was not:
  the decoder starts ~312 samples late, so every naive comparison is comparing
  the wrong samples.
- A `while read` loop over the source list silently skipped the **last** file
  (no trailing newline in the list), producing an unresolved `layer0` symbol
  from `mlp_data.c`. The lesson is the same in Swift: an off-by-one at the end
  of a list looks like a missing library.

## What is still missing for playback

The decoder is half the job. Opus in an MP4 is a *sample table* — `stsd` (with
the `dOps` configuration), `stts`, `stsz`, `stsc`, `stco`/`co64` — and each
entry has to be pulled, decoded in order, and written out as PCM before
`AVAudioFile` will play it. That demux step is next; this package is the part
that cannot be written twice.
