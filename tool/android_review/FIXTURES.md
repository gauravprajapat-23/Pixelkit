# Offline synthetic Android review fixtures

This is **host acceptance preparation**, not an Android test result. The
scripts generate all inputs locally outside the source checkout. No real
photos, personal information, recorded audio, external footage, fonts copied
into outputs, network calls, app builds or device operations are needed. Do
not commit generated files.

## Make and verify inputs

Run from the PixelKit repository with an existing disposable workspace:

```sh
python3 tool/android_review/fixture_pack.py make /absolute/scratch/pixelkit-inputs
python3 tool/android_review/fixture_pack.py verify /absolute/scratch/pixelkit-inputs --ocr-host
```

Requires an installed Python 3.11+ with Pillow 10.1+ (FreeType-enabled bundled
default font), FFmpeg/ffprobe with libx264 + native AAC, and Poppler
`pdfinfo`, `pdftotext`, `pdfimages`, `pdftoppm`. The optional `--ocr-host`
uses locally installed Tesseract with the `eng` model. It is a reference
reader, not the app's ML Kit engine. The generator reuses the PK-P00 reference
oracle for PDFs and video and verifies known content, dimensions, duration,
tracks, tone, GOP and EXIF independently of any Android code. It refuses an
existing output folder and anything inside the source checkout.

| Input | Device use and expected source |
| --- | --- |
| `photo-alpha.png` | RGBA 192×128, distinct color quadrants with alpha 255, 128, 0, 255. Resize to 96×64. |
| `photo-exif6.jpg` | Four synthetic colors, stored 192×128, EXIF=6, displayed 128×192. Resize displayed image to 64×96; orientation should be baked, not reapplied. |
| `ocr-exif6.jpg` | Stored 320×1040, displayed 1040×320 with EXIF=6. First-ever offline OCR: `PIXELKIT REVIEW` and `OFFLINE CHECK 7319`. |
| `qr-ascii.txt`, `qr-utf8.txt` | Copy each entire UTF-8 payload into QR Generator, no extra spaces or LF. Contains no URL to follow. |
| `pdf-alpha.pdf`, `pdf-beta.pdf` | Real searchable Base14 text and vector swatch. Alpha: 300×420 pt, then 500×300 pt rotated 90°; beta: 420×290 pt. |
| `colors-and-tone.mp4`, `colors-silent.mp4` | 960×540 SDR AVC at 24 fps, one GOP, 4 seconds, red/green/blue/yellow in four 1-second segments. A/V has a generated 660 Hz mono AAC tone; silent has no audio track. |

The pack manifest records each asset's generation recipe, bytes and SHA-256,
plus FFmpeg and Pillow producer versions. The oracle checks the exact inventory
and hashes, then reopens the files and validates semantics rather than trusting
the manifest alone. The input payload cap is 1 MiB. Reproducibility is
byte-for-byte for repeat runs with the same tested encoder/font versions, not a
guarantee across vendors or versions.

## Verify actual exports later, after device authorization

Preserve original inputs and copy exported files into a **separate** scratch
directory. Rename the copies for the oracle using this table. The split range
order is deliberately different from physical page order.

| Oracle file name | Device operation |
| --- | --- |
| `resized-alpha.png` | Resize alpha fixture 96×64, preserving alpha. |
| `resized-upright.jpg` | Resize EXIF photo using displayed 64×96. |
| `merged.pdf` | Merge Beta then Alpha. Must remain searchable/vector with B1, A1, A2, original geometry and rotation. |
| `split-alpha-two.pdf`, `split-alpha-one.pdf` | Split Alpha with `2,1` and **One PDF per range** enabled. Name outputs by their original page. |
| `trimmed.mp4` | Trim A/V clip 1.250–2.750 seconds. Expect 1.50 s ±120 ms, 960×540 AVC/AAC, green then blue and audible 660 Hz tone. Both trim boundaries are inside the source GOP. |
| `compressed.mp4`, `compressed-silent.mp4` | Compress each clip to 360p using the same selected bitrate, e.g. 200 kbps. Expect 640×360, retained duration and separate correct audio presence/absence. Don't require synthetic flat colors to yield smaller files at all fixed encoder settings. |
| `qr-ascii.png`, `qr-utf8.png` (optional) | Export the two generated QRs as PNG and scan independently. |
| `ocr-result.txt` (optional) | Use **Save TXT**; compare text tokens in order, ignoring line wrapping. |

```sh
python3 tool/android_review/fixture_pack.py verify-exports /absolute/scratch/pixelkit-inputs /absolute/scratch/pixelkit-exports --qr --ocr
```

Optional QR verification uses the existing independent libzbar + Pillow
oracle. Default export verification covers 8 media files and does not imply
that optional text or QR checks ran. The oracle cannot prove Android save
survival, accurate audio/video synchronization beyond these timed samples,
OEM storage behavior, or real-device offline performance. Recopy originals
from the phone and compare their hashes if recording a device source-preserved
pass; the desktop input folder alone cannot prove the phone originals stayed
unchanged. Also run the PRD's separate 12 MP, cancellation, low-storage, large
font, TalkBack, first-run airplane mode, API 26/current ARM64 and 16 KiB tests.

### Host self-test (synthetic outputs, not an Android pass)

```sh
python3 tool/android_review/test_fixture_pack.py /absolute/scratch/pixelkit-oracle-test
```

This adds existing local `pdfunite`, `pdfseparate`, Tesseract English,
libqrencode and libzbar. It compares two generated input packs byte-for-byte,
uses desktop tools (not the app's engines) to produce the 8 media outputs plus
QRs and OCR text, and asserts rejection of tampered input, incorrect image
dimensions, incorrect PDF order, and incorrect QR text. The folder must be new
and outside the repository. All intermediates and generated fixtures stay
there.
