# swift-audio-tags

Read and write FLAC and ID3v2 metadata in Swift. No dependencies, Foundation only.

![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20iOS%20%7C%20tvOS%20%7C%20watchOS%20%7C%20Linux-lightgrey)
![License MIT](https://img.shields.io/badge/license-MIT-blue)

## Why

`AVFoundation` decodes FLAC, but exposes neither its Vorbis comments nor its
embedded artwork — a FLAC library reads as untitled. It can read ID3 tags from
MP3, but cannot write them: changing a title means re-exporting the file.

This package fills both gaps with hand-written parsers, and presents FLAC and
ID3 behind one format-independent model.

```swift
import AudioTags

// Read
let (tags, info) = try TagFile.read(contentsOf: url)
print(tags.title ?? "untitled", tags.artist ?? "", info?.duration ?? 0)

// Edit in place — audio is never re-encoded
try TagFile.update(contentsOf: url) { tags in
    tags.genre = "Ambient"
    tags.trackNumber = 3
}

// Copy tags between containers
let source = try TagFile.read(contentsOf: flacURL).tags
try TagFile.write(source, to: mp3URL)
```

## Install

```swift
.package(url: "https://github.com/tsunade1000/swift-audio-tags", from: "1.0.0")
```

```swift
.target(name: "YourTarget", dependencies: [
    .product(name: "AudioTags", package: "swift-audio-tags")
])
```

## What is supported

| | Read | Write |
|---|---|---|
| FLAC — Vorbis comments | ✅ | ✅ |
| FLAC — `PICTURE` blocks | ✅ | ✅ |
| FLAC — `STREAMINFO` (rate, channels, depth, duration) | ✅ | preserved |
| ID3v2.4 | ✅ | ✅ |
| ID3v2.3 | ✅ | upgraded to 2.4 |
| ID3 unsynchronisation | ✅ | decoded, rewritten clean |
| `APIC` artwork | ✅ | ✅ |
| `COMM` / `USLT` | ✅ | ✅ |
| ReplayGain (both containers) | ✅ | ✅ |
| MP4 / M4A atoms | — | — |

Text arrives as `String` whatever the file used: Latin-1, UTF-8, UTF-16 with or
without a byte order mark, and UTF-16BE are all decoded.

## Design

**Nothing is silently dropped.** A tag written by another application survives
an edit. Unknown ID3 frames — play counters, chapters, private frames — are read
and written back byte for byte. FLAC blocks this package does not interpret
(`SEEKTABLE`, `CUESHEET`, `APPLICATION`) are carried over, and `STREAMINFO`,
which holds the MD5 of the decoded audio, is preserved exactly. Vorbis comments
with no cross-format equivalent land in `tags.additional` and are written back.

**Audio is never touched.** Both writers rebuild only the metadata region and
copy the payload verbatim. A test decodes a real FLAC file before and after a
write and compares every sample.

**Writes are atomic.** Output goes to a temporary file and then replaces the
original, so an interrupted write cannot leave a half-written music file behind.

**Malformed input fails, it does not crash.** Every read is bounds-checked and
returns `nil` past the end of the buffer rather than trapping. Length fields
come from the file, so a truncated or hostile one must be survivable: the suite
covers truncated blocks, absurd comment counts, frames longer than their tag,
and garbage frame identifiers.

**Repeated edits are stable.** Writing the same tags twice produces identical
bytes, and ten successive edits neither grow the file nor duplicate a frame.

## Tests

```bash
swift test
```

92 tests. Inputs are built byte by byte from the specifications, so each test
isolates one structural detail — the bit packing of `STREAMINFO`, the synchsafe
sizes of ID3v2.4 against the plain big-endian sizes of 2.3, UTF-16 terminators
falling on code-unit boundaries.

Six further tests round-trip a FLAC file produced by Apple's own encoder and
check that the decoded samples are unchanged afterwards — cross-validating the
parsers against an implementation that shares no code with them. They are
skipped where `AVFoundation` is unavailable.

## Limitations

- **MP4/M4A is out of scope.** `AVFoundation` already reads and writes those
  atoms through `AVAssetExportSession`.
- **ID3v2.2** (three-character frame identifiers) is not parsed.
- Writing always emits **ID3v2.4**; a 2.3 tag is upgraded in place.
- FLAC audio frames are never re-encoded, so **`STREAMINFO` is copied, not
  recomputed** — this package changes metadata, not audio.

## Origin

Extracted from [Harmonia](https://github.com/tsunade1000/Harmonia), a macOS
music player, where both parsers were written to work around the same
`AVFoundation` gaps.

## License

[MIT](LICENSE).
