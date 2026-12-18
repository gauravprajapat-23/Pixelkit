# Android native review switches (not production)

Ten existing tools remain available with PIXELKIT_TOOL_PREVIEW=true. Video Trim,
Video Compress, Text from Image, PDF Merge and PDF Split have editors wired to optional native
components. They do not appear if their modules are absent; video tools also
require registered playback and baseline AVC/AAC codec availability. A module or
codec probe is not a promise a particular job/device will work.

For the eventual authorized debug-device check, keep the Dart define above and
pass these optional Android Gradle project properties in local configuration only:

| Local property | Debug-only sources and libraries |
|---|---|
| `pixelkit.dev.video=true` | Media3 Transformer + Effect 1.11.1, private MP4 playback, trim/compress bridge |
| `pixelkit.dev.ocr=true` | bundled Google ML Kit Latin OCR 16.0.1 and AndroidX ExifInterface 1.4.2 |
| `pixelkit.dev.pdfAssetsDir=<prepared directory>` | exact pinned PDFium ABI libraries and 22 native notices; see [local bundle prep](../tool/pdf_pages_spike/ANDROID_PREVIEW.md) |

These properties are **off by default** and only bring optional modules or assets into debug builds. The app registers only fixed, known optional
classes on debuggable Android builds. Release variants stay disabled pending app
identity/signing approval. User input never supplies reflection names or arbitrary
paths; video, photo and PDF channels use short-lived private cache tokens.

## What passed and what has not

- Optional native classes and base Kotlin compile together against Android API 36,
  the Flutter embedding and the audited dependency class jars. The Gradle build,
  merged manifest, final native link and Android package are **not** verified here.
- Flutter tests use injected platform receipts. They cover the catalog gates,
  video command parameters, preview start/end, audio metadata, late results after
  cancellation and verified save/share. They do not exercise Android playback,
  actual trimming/compression or OCR inference.
- For Text from Image, photo selection is local, the result is selectable, and
  Copy or UTF-8 text export are explicit. History records the saved-file receipt,
  not the recognized text. Recognition is Latin-only. The model is statically
  bundled, but the SDK can send diagnostics/usage metadata. Complete the privacy
  and packaging review before distribution. See [SDK data disclosure](https://developers.google.com/ml-kit/android-data-disclosure)
  and [bundled model setup](https://developers.google.com/ml-kit/vision/text-recognition/v2/android).
- Video playback is local and user-started. Preview end is approximate and the
  output reports measured timing and dimensions. Do not market frame accuracy.
  Test clipping, seekability, rotation, A/V sync, silent input, low storage and
  codec failures on Android. See the [Media3 capability notes](../tool/media3_spike/README.md).
- PDF Merge and Split additionally require a successful Android load and direct
  FFI symbol probe. They use a protected process-wide lease and private cache
  UUIDs. Ordinary PDFs can be reordered and split into one combined PDF or
  one output per range. The screen shows counts and range summaries, not page
  thumbnails. Protected, malformed/repaired-xref, unsupported interactive,
  or oversized/overly complex inputs are rejected. Mocks plus actual Linux
  PDFium and Poppler cover page order and selectable text; an Android load,
  device processing, and installed native notices are still unverified.
- APK/AAB work is deferred. At the final stage verify 16 KiB packaging, merged
  permissions/notices, disabled-by-default behavior, first-launch offline
  operation and accessibility on representative phones.
