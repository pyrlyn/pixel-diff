# Review notes (Dec 27)

Scope: the changes since Dec 24 and a pass over the rest of the repository (PNG codec, compare core, C ABI, report and HTML output, JNI glue and the Kotlin wrapper). No bugs that needed a fix were found; these are remarks.

## The PNG decoder accepts files the spec says to refuse

`core/src/png.zig` (chunk loop around lines 131-170):

- Unknown critical chunks (an upper-case first letter) are skipped like ancillary ones. The PNG spec requires a decoder to refuse an image with a critical chunk it does not know, because the image may not be decodable without it.
- Chunk order is not checked: a `tRNS` before `PLTE` is silently ignored, and a `PLTE` after the first `IDAT` is accepted. Both are invalid files, and decoding them may give colours that other viewers would not show.

Fixed: `decode` now refuses all three cases, see [[Modules]].

Refusing these cases would keep pixel-diff from reporting a difference (or no difference) on images other tools treat as broken.
