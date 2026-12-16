# PK-P07: PixelKit store listing draft

**Internal candidate · December 2026 · not for submission today.** No Android release artifact or physical-device acceptance is recorded. This copy describes the intended shipping experience, not what is installed or available now. Use only lines backed by the final signed build and its device evidence. Design reference: [approved Premium Violet handoff](design/PixelKit-MVP-Design-Spec.md). Scope: [PRD](PixelKit_PRD.md), [tracker](../DEVELOPMENT_TRACKER.md), [Android acceptance](PK-P07_ANDROID_ACCEPTANCE.md), [privacy and permissions](PK-P07_PRIVACY_AND_PERMISSIONS_AUDIT.md).

## English candidate copy

**App name** (29/30): PixelKit: Photo and PDF Tools

**Short description** (61/80): Compress photos, make PDFs and create QR codes on your device

**Full description** (638/4,000, including paragraph breaks):

Get everyday files ready to send without switching between several apps. PixelKit brings photo, PDF and QR tools together on Android.

Resize a photo for a form, adjust its compression, or convert between JPEG, PNG and WebP. Compare the original with the result before you save.

Turn selected images into a single PDF. Put the pages in order, choose a paper size and set the margins.

Make a QR code for a link or a piece of text and save it as a PNG.

Open a file, preview your result, then save a new copy or share it using Android’s share sheet. The tools listed here process files on the device and do not require a PixelKit account.

The review lock is deliberate: drop each unverified line and its corresponding short-description promise rather than assuming the review route will ship. If every Phase A tool passes, expand the description with the approved wording below, not a bare count or keyword list. Don't add blanket “no data collected,” “no ads,” universal format support, store rankings, prices, earnings, or subscription claims. File processing on device is distinct from possible Android provider/SDK network activity. Keep the final copy consistent with the approved privacy policy and Play declarations.

## What the final listing may promise only after acceptance

| PRD tools | Current status and publication gate | Safe expansion once accepted |
| --- | --- | --- |
| T01 Compressor, T02 Resizer, T03 Converter | Host-verified editors in review; real Android output and quality/performance acceptance pending. Base copy assumes all three are in and tested. | Mention actual dimensions, adjustable compression and JPEG/PNG/WebP. Don't guarantee a particular savings or that any size target is achievable. |
| T04 Crop, T05 Rotate & Flip, T06 Watermark, T07 Filters | Review UI/host output tests; device gestures, readable preview and save/share parity pending. | “Crop, rotate or flip your photos, add a text or image watermark, and adjust filter intensity.” No free-angle straightening claim. |
| T08 Passport Photo | Host-verified centered crop, selected dimensions and printable sheet; Android and print evidence pending. | “Lay out photos for printing at the size you choose.” No government approval, identity check or guaranteed passport acceptance. |
| T09 Images to PDF | Host fixtures and independent rendered/PDF inspection pass; Android pick, export/reopen pending. Base copy assumes it ships. | “Arrange images into a PDF with page size and margins you choose.” |
| T10 PDF Merge, T11 PDF Split | Strict pinned PDFium worker host-proven; Android requires an optional, verified review bundle. Packaging, license visibility, real Android output preservation and release policy are open. Not in base copy. | Only if included: “Combine supported PDFs or export selected page ranges.” Skip encrypted/damaged/interactive claims; document unsupported inputs. |
| T12 Video Trim, T13 Video Compress | Opt-in Media3 debug source/host checks; real encode, trim precision, playback/audio and release inclusion pending. Not in base copy. | “Trim supported MP4 clips and choose their output size and quality.” Mention supported formats and measured limits; no frame-accuracy or all-codecs claim. |
| T14 OCR / Text from Image | Opt-in bundled Latin ML Kit debug; first-ever airplane-mode recognition, packaging and SDK disclosure pending. Not in base copy. | “Copy text recognized from photos using the included Latin-script model.” No all languages, accuracy guarantee or global zero-network claim. |
| T15 QR generator | Independently decoded host PNGs, including Unicode; physical scanner and Android exact export pending. Base copy assumes it ships. | “Create a QR image for a link or text.” No QR scanning, automatic link opening or dynamic QR analytics. |
| Test Ads / P06 and T16–T56 | Debug consent/sample loading only, no live ad delivery; later tool phases are not part of the launch listing. | No screenshot, listing promise, monetization or advertising claim from a lab screen. |

## Store asset brief (nothing captured or generated yet)

| Asset | Play requirements and PixelKit plan |
| --- | --- |
| Play icon | 512 × 512 px, 32-bit sRGB PNG with alpha channel, at most 1,024 KB. Use the approved violet identity and high-contrast mark at small sizes. Do not bake in the corner mask or shadow Play applies. Separate from the installed launcher/adaptive icon. |
| Feature graphic | 1,024 × 500 px JPEG or 24-bit PNG with no alpha. Use `#6042AD` violet with pale violet accents and a central photo-to-PDF visual, not a fake app screen or repeated enlarged launcher icon. Keep the main artwork away from edges and avoid detailed copy, promotional badges and device frames. |
| Phone screenshots | 2–8 phone images, up to 8 MB each, JPEG or 24-bit PNG without alpha, each side 320–3,840 px. Target six portrait captures at 1,080 × 1,920 px (9:16), with native pixels or proportionally framed, never stretched. At least four 1,080-class 9:16 / 16:9 screenshots meet the official recommendation criterion for applicable large-format placements, not a publication minimum. |
| Tablet / additional devices | Only if the tested listing targets them. Capture four actual tablet/Chromebook screens per included large-screen group, target 1,920 × 1,080 or 1,080 × 1,920 within official large-screen recommendations; show real rail/wide editor behavior. Do not enlarge phone shots to pass as a tablet. Foldables use a separate spec; do not add them without verified inner/outer support. |
| Preview video | Defer for MVP. If later used, capture the verified app and use Google Play's optional single YouTube video field; not part of this asset batch. |

References: [Play listing setup and text limits](https://support.google.com/googleplay/android-developer/answer/9859152), [Play asset formats and sizes](https://support.google.com/googleplay/android-developer/answer/9866151), [Play icon specifications](https://developer.android.com/distribute/google-play/resources/icon-design-specifications), [Play metadata policy](https://support.google.com/googleplay/android-developer/answer/9898842). Confirm before upload because requirements can change. Use concise alt text of ≤140 characters for each graphic/screenshot where supported.

### Capture order after the Android evidence passes

| Asset name | Actual in-app state | Draft alt text |
| --- | --- | --- |
| `01-home.png` | Home with four quick tools only if those tools are in the candidate; no debug badges/controls. | “PixelKit home with shortcuts to photo, PDF and QR tools.” |
| `02-compressor.png` | Compressor with a permitted sample photo, file size and a real quality setting. | “Image Compressor with a selected photo and a quality slider.” |
| `03-result.png` | Same fixture after real processing, measured original/output sizes and Save/Share. | “Compression result showing original and output sizes with save and share controls.” |
| `04-resize.png` | Real image resizer showing width, height and aspect-ratio lock. | “Photo resizer with pixel dimensions and an aspect-ratio lock.” |
| `05-images-to-pdf.png` | Ordered synthetic document images, paper setup and generated result; independently reopen. | “Images to PDF editor with selected images ordered into pages.” |
| `06-qr.png` | Verified generated QR preview using benign sample text, not a live external URL. | “QR Generator with a code made from sample text.” |

- [ ] Capture only screens of the accepted build. Use a clean Android test profile, synthetic or rights-cleared inputs, large-text checks, and no private names/photos/notifications, credentials, real QR links, GPS or consent/debug data. The violet HTML mockup is a design reference, **not** a Play screenshot. Fixtures may be synthetic; the UI and operation shown must be real.
- [ ] Keep raw and final files plus the SHA, variant/package ID, device/API, locale/theme, fixture and acceptance reference for each screenshot; record alt text. Use the actual accent `#6042AD` and calm readable layout. Prioritize UI in the first three shots, and avoid decorative copy/screens unrelated to the visible tool.
- [ ] Owner approves product name, production package and launcher/icon identity, support email (required), store locale/category/tags, public policy URL, consent/disclosure choices and any distributed optional tool. Check final file dimensions, color/alpha/weight, short/full copy character limits and assets against the exact production candidate. Listing text and screenshots are shared across Play tracks, so don't put review-only claims into them.
- [ ] Release candidate, merged manifest, device tests, packaging/permissions, signing, public privacy policy, Data Safety and ads declarations remain separate release gates. Existing Android bootstrap gaps and opt-in native modules do not become release evidence by drafting this file. No store connection, publishing request or authorization inferred.
