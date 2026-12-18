# PixelKit

Android-first offline media and document tools. This development branch has the app shell and independent capability checks, not a production tool catalog.

- [Development tracker](DEVELOPMENT_TRACKER.md)
- [PK-P00 capability and licensing gates](docs/PK-P00_CAPABILITIES.md)

## Local Android development

Use Flutter 3.50.3 / Dart 3.14.3, JDK 17+ (JDK 21 on the validation host), and Android SDK 36. Android minimum OS is API 26. The development application ID is `com.example.pixelkit.dev`; release builds are intentionally disabled until the owner approves the permanent package and supplies signing configuration locally.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Run host-only feasibility checks (not Android adapter or device verification):

```sh
python tool/reference/reference_media.py
cd tool/photo_qr
dart pub get
dart analyze
dart run bin/verify.dart /tmp/pixelkit-photo-output
python verify_qr.py /tmp/pixelkit-photo-output
```

The PDF/video checks require Poppler and FFmpeg with libx264. Independent QR decoding uses Pillow and Linux libzbar. These are development oracles only and are not bundled with Android. Do not enable GitHub Actions, deploy or publish from this branch without authorization.

## Tool review

Image Compressor, Image Resizer, Image Converter, Crop Photo, Rotate & Flip, Watermark, Photo Filters, Passport Photo, Images to PDF and QR Generator are available only in a debug session with the
`PIXELKIT_TOOL_PREVIEW=true` Dart define. Image tools process JPEG, PNG and WebP files locally. Save-capable tools use Android's picker, verify the written SAF destination or API 29+ gallery output
before saying Saved, and hand shares to Android's chooser. Opening the chooser
does not mean the file was delivered. No files are processed on a server.

For host verification use `flutter pub get`, then `dart pub get` inside
`tool/photo_qr`, then `flutter analyze --no-pub` and `flutter test --no-pub`
from the root. Host tests do not validate actual device providers or share targets.
Images to PDF uses [these pinned offline dependencies](docs/PK-P04_PDF_DEPENDENCIES.md). Android packaging is deferred. History records only verified saves and never
deletes files. Opening a past SAF export can depend on current provider access.
See the [tracker](DEVELOPMENT_TRACKER.md) for remaining device checks and work. PDF intake/range checks are foundations only; Merge and Split are not yet in the catalog.

The separately gated debug [native review tools](docs/NATIVE_REVIEW_TOOLS.md) require explicit local build properties; no native package or device acceptance is implied by host tests.
