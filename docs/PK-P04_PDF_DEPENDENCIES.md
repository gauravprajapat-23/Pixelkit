# PixelKit PDF generation dependencies

The Images to PDF tool uses the exact local Dart dependency `pdf` 3.13.1,
locked in `pubspec.lock`. It writes images to PDF on-device. No fonts, URLs,
online services, or credentials are requested by the editor or its engine.
It does not provide a reader, merge or split by itself.

| Added package | Locked version | License in pinned package |
|---|---|---|
| pdf | 3.13.1 | Apache-2.0 |
| barcode | 2.2.9 | Apache-2.0 |
| bidi | 2.0.13 | MIT |
| path_parsing | 1.1.0 | MIT |
| petitparser | 7.3.0 | MIT |
| xml | 7.2.0 | MIT |
| qr | 3.0.3 | BSD-3-Clause |

The release dependency inventory and required notices must be generated from
the final package contents. The PDF page-import/parser capability and its
commercial license are separate gates for Merge and Split.
