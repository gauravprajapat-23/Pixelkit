# Media3 video capability spike (not enabled in PixelKit)

Candidate: [AndroidX Media3 **1.11.1** stable](https://developer.android.com/jetpack/androidx/releases/media3), an Apache-2.0 AndroidX library. The compiler proof uses exact Android Maven AARs and the Android API 36 SDK. The Transformer AAR manifest declares API 23; the application baseline remains API 26. This spike does not add Media3 to the app Gradle graph or expose video tools in the catalog.

`LocalVideoTransformer.kt` is a device-only worker candidate. It accepts an app-private staged MP4, requests AVC/AAC in MP4, uses source timeline clipping or a height/bitrate target, keeps audio if present, and disables automatic encoder fallback. It bounds the request/output, has cancellation/cleanup and checks output track MIME, samples, duration and orientation-aware dimensions with MediaExtractor. A successful metadata probe is **not** proof an output renders or has frame-accurate boundaries. Follow the [Transformer format compatibility](https://developer.android.com/media/media3/transformer/supported-formats) and [transformations guide](https://developer.android.com/media/media3/transformer/transformations).

## Compile against the pinned upstream artifacts (host-only)

```bash
ANDROID_HOME=/path/to/android/sdk KOTLIN_LIB=/path/to/kotlin/compiler/libs \
  bash tool/media3_spike/compile.sh
```

Requires the platform 36 SDK, Kotlin 2.3.20 compiler distribution (with dependency jars), Java, curl, unzip and sha256sum. Build-time download only; no runtime cloud service. The script verifies all touched AAR hashes and compiles to a disposable jar. It does not run Gradle, build an APK or run MediaCodec.

## Remaining acceptance

- Keep the app integration disabled until exact production dependencies and their notices are recorded and on-device AVC-AAC export, silent video, rotation, encoder refusal, low storage, output caps, cancellation and MediaExtractor edge cases are checked. Keep inputs/outputs private until a verified save.
- On real API 26 and current Android, compare trim start/end preservation, duration, A/V sync and seekability using synthetic keyframe fixtures. Use measured tolerances rather than claiming frame accuracy.
- Reopen actual output with an independent player or decoder and confirm a nonempty audio track remains when required. Confirm portrait/landscape and HEVC decoder capabilities separately; distinguish unsupported devices instead of silently muting/downscaling differently than requested.
- Results from `tool/reference/reference_media.py` are an independent desktop fixture oracle (FFmpeg/Poppler), not tests of Android’s Media3 worker.
