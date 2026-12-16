# PixelKit · Android launch design

**Status:** Review prototype, not shipped Android screens. Open the companion HTML locally; no internet is required. Start at Home → Image Compressor → Choose sample file. APK/AAB work is deferred until UI and functionality are complete.

## Launch screen map

| Area | Main action | UX contract |
|---|---|---|
| Welcome | Get started / Skip | Brief privacy explanation. No account, permission prompt, ad, or forced carousel. Remember completion. |
| Home | Quick tools / Search | One entry to tool search. Quick tools give way to recently used and favorites. The four category tiles show only shipped categories. |
| Tools | Search / category / favorites | 15 MVP tools. Search by title, alias or category; OCR should match “OCR” and “text from image”. Distinct empty, no favorites and no matches states. AI/Audio categories are hidden until usable. |
| Input | Choose files | Native Android picker with supported MIME/multiple selection. Returning from a cancelled picker restores the previous UI. QR starts with text entry. |
| Editor | Preview and Process | File summary, preview first, grouped controls, Reset, explicit output tradeoffs and one sticky primary action. Preserve state on rotation and safe navigation. |
| Processing | Wait / Cancel | Show progress only where meaningful. No ads. Cancellation never edits originals. Recover partial outputs on interruption. |
| Result | Save / Share | Original vs verified output, size/type/dimensions/pages/duration. Save via OS destination and Share via OS share sheet. OCR additionally supports selectable text and Copy. |
| History | Open / Clear | Bounded local metadata only, optional output URI. Clear does not delete exported files. If a file moved or was deleted, offer a way back. Do not retain OCR text by default. |
| Settings | Preferences and privacy | Appearance, language, cache, consent/privacy, license/help, model availability. Only functional controls are shown in the production app. |

Home, Tools, History and Settings are persistent; tablet layouts use a navigation rail. Individual tool screens use Back, not bottom tabs. The app must keep the editor stable when a picker, keyboard, system sheet or device rotation interrupts it.

## Visual tokens

- Light: violet #6042AD; canvas #FAF8FF; card #FFFFFF; selected #EEE5FF; text #21192E. Dark: highlight #D0B9FF; canvas #1B1723; card #252032; selected #3D2B5B; text #F5EFFF.
- Android system type with 32sp entry titles, 20sp section titles, 16sp body, 12–14sp supporting labels. 4dp grid; 8/12/16/20/24 spacing; 16–24dp corner families; minimum 48dp touch targets.
- Use restrained outline icons, high-contrast primary actions, and one prominent accent per screen. Keep status distinctions visible in text as well as color.
- Validate large text, narrow phones and landscape; panels scroll, keyboard does not hide actions, focus returns from system sheets, and all icon buttons have TalkBack names.

## Individual tool screens

| ID | Tool | Editor | Success / policy |
|---|---|---|---|
| T01 | Image Compressor | One image, quality, optional target KB | Actual bytes before/after; if target is unattainable, disclose the shortfall. |
| T02 | Image Resizer | Width/height in px, aspect lock | Validate bounds; exact resulting dimensions. |
| T03 | Image Converter | JPEG/PNG/WebP; format-appropriate quality and matte | Extension/MIME match; explicit JPEG transparency warning. |
| T04 | Crop Photo | Free/preset aspect, draggable and accessible crop controls, reset | Match preview and export after orientation normalization. |
| T05 | Rotate & Flip | 90° rotation, horizontal and vertical flip, reset | Correct final orientation and resulting dimensions. |
| T06 | Watermark | Text or picked image overlay; opacity and position | Keep original untouched; preserve alpha as format supports. |
| T07 | Photo Filters | Original, Warm, Mono, Cool; intensity | Show before/after consistently. |
| T08 | Passport Photo | User dimensions in mm, sheet size, copies | Exact user-requested layout; no guarantee of official acceptance. |
| T09 | Images to PDF | Multi-select, reorder/remove, page size, margins | Verified PDF pages and count. |
| T10 | Merge PDFs | File list and accessible reorder | Show count/order and reject invalid/unsupported encrypted input before processing. |
| T11 | Split PDF | 1-based ranges, page previews, combined or per-range output | Validate ranges and count before export. |
| T12 | Trim Video | Timeline and preview, numeric start/end | Playable selected interval, with any actual precision limits. |
| T13 | Compress Video | Resolution/bitrate and supported audio behavior | Output size and playable streams; never silently mute. |
| T14 | Text from Image | Photo and bundled recognition script | Selectable text, copy/UTF-8 export, no default OCR text history. |
| T15 | QR Generator | Text/URL and output size | Independently decodable PNG, quiet zone, blank/overflow handling and no automatic link opening. |

The sample preview image, estimate, metrics and QR layout are illustrative. Settings and sample routing are interactive, but no real tools process files in the design prototype.

## Recovery, offline and monetization

- Picker denied/cancelled: restore the user’s prior state; request no broad storage permissions. If the selected file cannot be read because the provider is offline or access expired, show “This file is unavailable” with “Choose a local file”; retain valid files and edits.
- Corrupt/unsupported/oversize input: explain what is wrong and which formats or bounds are supported; do not silently change quality.
- Low disk/cancel/interruption: keep originals and clean temporary writes. If processing fails, return to the editor. If saving fails after processing, keep the verified preview and show “Try again” or “Choose another location” without rerunning the tool. A cancelled save or a share attempt never produces a Saved confirmation.
- Missing OCR model: state availability plainly; optional later downloads show size/license and require an explicit choice. The chosen bundled model must work offline on fresh install.
- No ads on welcome, permission prompts, editing, processing, immediately on Back or on the primary Save/Share path. Offline/no-fill never blocks a tool. Future SDK network behavior is separately disclosed.
- With prototype approval, implement shared screens, then one real end-to-end flow (Image Compressor) before producing other editor variants. Build/install and test the real Android APK at the final stage. Verify all release tools, current policies, offline behavior, accessibility and packaging before publishing.

## Android storage handoff (PK-P02; not implemented)

- Stage and verify output in private cache first. For supported gallery exports on Android 10+ (API 29+), keep the MediaStore row pending until the copy closes and verifies. For API 26–28 and document destinations, use the Storage Access Framework (SAF). A selected provider can expose a newly created file before copying finishes, so do not promise atomic SAF visibility. [MediaStore](https://developer.android.com/training/data-storage/shared/media#toggle-pending-status) · [SAF](https://developer.android.com/training/data-storage/shared/documents-files#create-file).
- On a failed or cancelled write, attempt to remove only the new output for this attempt, never the source or an existing file. Tell the user if cleanup could not be confirmed. On verified success, use the returned URI and provider-reported display name (which can differ from the requested filename). Write one saved history entry for that export. If future access is lost, explain that the file may still exist and allow browsing again.
- Picker rows can include cloud files; grants are not automatically durable. Test unavailable or expired access separately from corrupt media and explicit cancellation. [Android Photo Picker](https://developer.android.com/training/data-storage/shared/photo-picker#persist-media-file-access).
- Verify local and unavailable providers, API 26/28 SAF, API 29+ MediaStore, duplicate names, loss of grant and interruption after creation. These are acceptance cases, not passing device results. No added APK requirement or change to launch order.
