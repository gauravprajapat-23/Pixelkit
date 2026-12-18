# PK-P00: offline capability and release gates

## Reviewed candidates (not yet release dependencies)

| Area | Candidate | Boundary and evidence required before enabling |
|---|---|---|
| Photo | [Dart image 4.13.1](https://pub.dev/packages/image/versions/4.13.1) under BSD-3-Clause; inspect bundled notices. | JPEG, PNG and WebP, including explicit alpha compositing into JPEG. Normalize all eight EXIF orientations once; validate UI/export pixels, magic, multi-frame behavior, max dimensions and decoded memory. Run resize, lossless alpha, malformed input, and 12 MP performance fixtures before promotion. |
| PDF | [Dart pdf](https://pub.dev/packages/pdf) (Apache-2.0) for image → PDF; [pdfrx / PDFium](https://github.com/espresso3389/pdfrx/blob/master/doc/PDF-Page-Manipulation.md) for ordered import/extraction; inventory PDFium notices. | P04 supports explicit page operations only after text, shape, rotation and mixed-size fixtures reopen independently. Do not claim preservation of forms, bookmarks or digital signatures; reject malformed/locked input in MVP. Android PdfRenderer alone is not a page-editing solution on API 26. |
| Video/audio | [AndroidX Media3 Transformer](https://developer.android.com/media/media3/transformer/supported-formats), Apache-2.0, for native background processing. | Probe available codecs; start with device-verified SDR MP4 H.264/AAC. Check non-keyframe trim accuracy, preserved supported audio, silence, portrait rotation, cancellation and playback by independent tooling. Do not assume HDR, arbitrary codec or MP4 edit-list compatibility. |
| OCR | [Bundled ML Kit Text Recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) for offline fresh install; retain latency, license and [SDK data disclosure](https://developers.google.com/ml-kit/android-data-disclosure) gates. | Latin as first feasibility target; validate any additional script with separate fixtures. Test clean install in airplane mode, EXIF rotation, empty/blurred input, clipboard and UTF-8 export, with no extracted text in logs or history. |
| QR | [Dart qr](https://pub.dev/packages/qr/license) (BSD-3-Clause) or [ZXing](https://github.com/zxing/zxing/blob/master/LICENSE) (Apache-2.0). | Four-module quiet zone, integer pixels, UTF-8 ECI, oversize rejection; independently decode ASCII, URL and Unicode, not just a same-library roundtrip. |
| Local models | [LiteRT](https://developers.google.com/edge/litert/android) or [ONNX Runtime](https://onnxruntime.ai/docs/get-started/with-mobile.html); no model chosen. | Runtime license does not cover model weights. Require commercial redistribution proof for exact checkpoint, version, hash, notices, size, benchmark and explicit opt-in downloads before shipping. |

## Reference matrix and release boundaries

- API 26 low-memory device: offline startup, storage picker fallback, bounds and basic tool paths. API 33+: modern Photo Picker and denied/cancelled access.
- Midrange current Android phone: cold startup and 12 MP photo benchmarks; H.264/AAC codec and export/share/reopen. Verify [16 KB compatibility](https://developer.android.com/guide/practices/page-sizes) for each native library, package and runtime on the applicable build.
- Tablet and narrow phone with large text: touch targets, focus order, contrast, landscape, keyboard, editor/back/recovery.
- Fixtures contain only synthetic content. Local desktop tools and emulator checks do not substitute for physical device playback, memory, latency, or consent validation.
- Release package ID, branding, signing, ad IDs and privacy URL are owner decisions. Use a dev identity only while decisions remain open. Never commit signing secrets or upload to Play as part of P00.

## Host evidence

Run `python tool/reference/reference_media.py` with Poppler and FFmpeg/libx264. Verified seven checks: malformed PDF rejection; page-order/text/rotation preserved on merge and split; timed video trim; compression with audio; silent compression; source SHA-256 preserved. This reference only validates synthetic fixtures and the independent host oracles. It does not validate Media3, the app's PDF engine, OCR or an Android device.

## Development baseline verification

- Flutter 3.50.3 with Dart 3.14.3 and Android 26 minimum / 36 compile and target. The Android package is only a development ID. Release variant disabled; no secrets or workflow configuration.
- `flutter pub get` resolved locked dependencies. `flutter analyze --no-pub`: no issues. `flutter test --no-pub`: 5/5, covering navigation, narrow-screen 2× text, desktop-width navigation rail, preference persistence and safe fallback.
- AAPT2 compiled Android XML drawables/themes against the installed toolchain; main manifest declares no permissions. Full Android debug package and physical-device acceptance are separate, still open.
- Photo/QR harness: `dart analyze` passed; 7 desktop image fixtures and 3 PNGs independently decoded with ZBar (text, URL and Unicode). All eight EXIF orientations, large-file guards, encode performance and Android coverage remain open.
- No release tools are enabled in the shell. Next: APK verification, then P01 catalog/settings gates and P02 file picker, transactional export and cancellable job lifecycle.

**Android build blocker.** Android SDK was discovered and Gradle 9.5.0 was bootstrapped from the official distribution with SHA-256 verification. `flutter build apk --debug --no-pub` then failed in Flutter's included Gradle build while resolving `org.gradle.kotlin.kotlin-dsl:6.5.7` via the plugin portal. The official marker POM returned HTTP 200 over HTTPS with curl; the Gradle process did not resolve it. No APK, app install, emulator or physical-device test was completed. Keep the pinned Flutter version until a clean Gradle resolution and local build can be verified.
