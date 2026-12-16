# PixelKit T14: bundled Latin OCR capability

This is an isolated Android adapter and Flutter channel contract, not an
enabled app tool. The Kotlin source is outside the Android source set. No
Gradle, MainActivity, manifest or release configuration is changed here.

## Exact artifacts and privacy boundary

- [Google's Android text-recognition guide](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)
  lists `com.google.mlkit:text-recognition:16.0.1` for bundled **Latin** text.
  Google Maven metadata and Google's guide both identify this exact version;
  the guide requires Android API 23+, below PixelKit's API 26 minimum.
  Bundled models are packaged at build time and do not require a model
  download on first use. Do not replace this with the separately installed
  Google Play services model option.
- The [ML Kit guide](https://developers.google.com/ml-kit/guides) describes
  on-device use at no cost. It is not a paid cloud API or a mandatory PixelKit
  backend. The exact [bundled POM](https://dl.google.com/dl/android/maven2/com/google/mlkit/text-recognition/16.0.1/text-recognition-16.0.1.pom)
  is licensed under the [ML Kit Terms](https://developers.google.com/ml-kit/terms),
  not under the license of the documentation's code samples. Use the artifact
  as distributed via Maven; do not add model blobs or vendor AARs to this repo.
  The bundle itself contains Latin model assets and third-party notice data.
  Its POM includes `play-services-mlkit-text-recognition:19.0.1` transitively
  for API/component classes and `text-recognition-bundled-common:17.0.0`;
  that is not a reason to add unbundled download manifest metadata.
- Google says input images and OCR output are processed on-device and not
  transmitted to Google. The terms also disclose SDK telemetry and possible
  server contact. Before release, reconcile diagnostics, device/app
  information and any other applicable fields with Google's
  [Android data disclosure guide](https://developers.google.com/ml-kit/android-data-disclosure)
  and the actual merged manifest. Don't describe the entire SDK as
  network-free. Explain Latin only; other scripts, handwriting and poor
  images are not guaranteed.
- Orientation is applied with
  [AndroidX ExifInterface](https://developer.android.com/jetpack/androidx/releases/exifinterface)
  `androidx.exifinterface:exifinterface:1.4.2` (Apache-2.0; AAR includes a
  license notice). According to its
  [API](https://developer.android.com/reference/androidx/exifinterface/media/ExifInterface#getRotationDegrees()),
  apply any horizontal flip before clockwise rotation. Retain the relevant
  third-party notices for the final resolved dependency graph.

| Google Maven AAR | SHA-256 inspected |
|---|---|
| `text-recognition:16.0.1` | `da753265d02479a8cfe4dbf891ba7d189248e7c8430b6f72bd4d532c757a69b3` |
| `text-recognition-bundled-common:17.0.0` | `fb1d4e26d69125659b6f5a94f03cce145544b0116807d04333335a9775636e05` |
| `exifinterface:1.4.2` | `6bb2b68682a2023c55f35f941444ffea0157947b061e4fd7606ba935e2e77425` |

The bundled OCR pipeline ELF load segments in the exact AAR reported 16,384
byte alignment on arm64-v8a and x86_64. This checks only those supplied
binaries; [Android 16 KB acceptance](https://developer.android.com/guide/practices/page-sizes)
still requires final APK split ZIP/ELF checks and device verification. No ABI
is added or removed by this spike.

## Contract and acceptance to close

- The Android hook accepts an opaque app-cache UUID, never a remote URI or
  arbitrary path. Imports and original files are not changed. MIME signature,
  byte limits and decoded bounds are verified. The bitmap is sampled to at
  most 3,200 px per edge and white is used under transparent content. All
  decoding and ML work is started off the main thread. Cancel suppresses
  results, but cannot cancel computation after the ML Kit task has begun.
- The Dart service returns `null` on cancellation, an empty string for a
  completed recognizer with no detections and exact output text otherwise.
  Output is bounded and is never stored by this bridge. Clipboard and UTF-8
  export, if added, must be explicit UI actions; avoid default history of
  filenames, paths, images or recognized content. Cancelled and failure
  states must not display stale recognized text.
- Direct Kotlin compilation should use Android API 36, the Flutter embedding,
  and the exact vendor AAR classes. The local Flutter channel suite is
  `flutter test --no-pub test/core/services/text_recognition_test.dart`.
  These are compile/contract checks only.
- Before enabling the route, resolve dependencies and merge the manifest in
  an authorized build. Verify on a fresh APK install in airplane mode (no
  warming or model downloads), including API 26, current Android/16 KB,
  Latin text/accents, no detection, rotation/mirror, transparent photos,
  malformed inputs, canceled requests and app/Activity lifecycle. Validate
  SDK disclosures, measured app size, notices and release binaries. No APK,
  Android inference, input upload, or Play release happened in this spike.
