#!/usr/bin/env python3
"""Create/reopen tiny synthetic device-review inputs and check later exports.

Never opens a device, invokes Android tooling, writes into the source
checkout, or goes online. Reuses PixelKit's independent PK-P00 Poppler/FFmpeg reference.
"""

from __future__ import annotations

import argparse
import array
import hashlib
import io
import json
import math
from pathlib import Path
import re
import shutil
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFont, ImageOps, __version__ as pillow_version

sys.dont_write_bytecode = True
TOOL = Path(__file__).resolve().parent
REPO = TOOL.parents[1]
sys.path.insert(0, str(TOOL.parent / "reference"))
from reference_media import execute, ffmpeg, ffprobe, require, verify_pdf, verify_video, write_pdf

ALPHA = "photo-alpha.png"
ORIENTED = "photo-exif6.jpg"
OCR = "ocr-exif6.jpg"
AV = "colors-and-tone.mp4"
SILENT = "colors-silent.mp4"
PAGE_A = "pdf-alpha.pdf"
PAGE_B = "pdf-beta.pdf"
MANIFEST = "fixture-manifest.json"
WIDTH, HEIGHT, FPS = 960, 540, 24
PHOTO = (192, 128)
OCR_SIZE = (1040, 320)
OCR_LINES = ("PIXELKIT REVIEW", "OFFLINE CHECK 7319")
QR = {"qr-ascii": "PIXELKIT:OFFLINE:7319", "qr-utf8": "PixelKit café नमस्ते ✓"}
A = [("ALPHA ONE", 300, 420, 0), ("ALPHA TWO ROTATED", 500, 300, 90)]
B = [("BETA ONE", 420, 290, 0)]
RGB = ((235, 23, 25), (24, 226, 42), (31, 40, 221), (245, 211, 23))
ALPHAS = (255, 128, 0, 255)
COLORS = ((0.2, 0), (1.2, 1), (2.2, 2))
TONE_HZ = 660
MAX_INPUT_BYTES = 1024 * 1024
MAX_EXPORT_BYTES = 16 * 1024 * 1024

SOURCES = {
    ALPHA: "Pillow synthetic RGBA quadrant pattern; no external assets",
    ORIENTED: "Pillow synthetic four colors with EXIF Orientation=6 only",
    OCR: "Pillow bundled default Aileron glyphs rasterized to synthetic text; EXIF Orientation=6 only",
    PAGE_A: "PK-P00 fixture writer; two Base14 Helvetica searchable/vector pages with distinct geometry",
    PAGE_B: "PK-P00 fixture writer; one Base14 Helvetica searchable/vector page",
    AV: "FFmpeg lavfi red/green/blue/yellow and a generated mono sine tone; no recording",
    SILENT: "Same generated color stream remuxed with its audio removed",
    **{name + ".txt": "Synthetic UTF-8 QR payload, no real URLs or identifiers" for name in QR},
}


def external_folder(argument: str, new: bool = False) -> Path:
    path = Path(argument).expanduser()
    require(not path.is_symlink(), "Fixture/export folder must not be a symlink")
    path = path.resolve()
    require(not path.is_relative_to(REPO), "Use a folder outside the repository")
    if new:
        path.mkdir(mode=0o700, parents=False, exist_ok=False)
    require(path.is_dir(), "The selected fixture/export folder must exist")
    return path


def checked_file(path: Path, limit: int = MAX_INPUT_BYTES) -> Path:
    require(not path.is_symlink() and path.is_file(), f"Missing/non-regular file: {path.name}")
    require(0 < path.stat().st_size <= limit, f"Unexpected file size: {path.name}")
    return path


def sha(path: Path, limit: int = MAX_INPUT_BYTES) -> str:
    return hashlib.sha256(checked_file(path, limit).read_bytes()).hexdigest()


def json_write(path: Path, obj: dict) -> None:
    path.write_text(json.dumps(obj, ensure_ascii=False, sort_keys=True, indent=2) + "\n", encoding="utf-8")


def exif6(image: Image.Image, path: Path) -> None:
    tags = Image.Exif()
    tags[274] = 6
    image.save(path, "JPEG", quality=96, subsampling=0, exif=tags)


def pattern(alpha: bool) -> Image.Image:
    width, height = PHOTO
    result = Image.new("RGBA" if alpha else "RGB", PHOTO)
    draw = ImageDraw.Draw(result)
    boxes = (
        (0, 0, width // 2 - 1, height // 2 - 1),
        (width // 2, 0, width - 1, height // 2 - 1),
        (0, height // 2, width // 2 - 1, height - 1),
        (width // 2, height // 2, width - 1, height - 1),
    )
    for i, (box, color) in enumerate(zip(boxes, RGB)):
        draw.rectangle(box, fill=(*color, ALPHAS[i]) if alpha else color)
    return result


def make_video(directory: Path) -> None:
    sources = []
    for color in ("red", "green", "blue", "yellow"):
        sources.extend(("-f", "lavfi", "-i", f"color=c={color}:s={WIDTH}x{HEIGHT}:r={FPS}:d=1"))
    ffmpeg(
        *sources, "-f", "lavfi", "-i", f"sine=frequency={TONE_HZ}:sample_rate=48000:duration=4",
        "-filter_complex_threads", "1",
        "-filter_complex", "[0:v][1:v][2:v][3:v]concat=n=4:v=1:a=0[v]",
        "-map", "[v]", "-map", "4:a", "-c:v", "libx264", "-threads:v", "1",
        "-preset", "ultrafast", "-profile:v", "baseline", "-pix_fmt", "yuv420p",
        "-g", "120", "-keyint_min", "120", "-sc_threshold", "0", "-bf", "0",
        "-c:a", "aac", "-threads:a", "1", "-b:a", "64k",
        "-map_metadata", "-1", "-fflags", "+bitexact", "-movflags", "+faststart", directory / AV,
    )
    ffmpeg(
        "-i", directory / AV, "-map", "0:v:0", "-an", "-c:v", "copy",
        "-map_metadata", "-1", "-fflags", "+bitexact", "-movflags", "+faststart", directory / SILENT,
    )


def verify_quadrants(image: Image.Image, expected: tuple, label: str, tolerance=14) -> None:
    sx, sy = image.size
    coords = ((sx // 4, sy // 4), (3 * sx // 4, sy // 4), (sx // 4, 3 * sy // 4), (3 * sx // 4, 3 * sy // 4))
    for xy, wanted in zip(coords, expected):
        actual = image.getpixel(xy)
        require(len(actual) == len(wanted) and max(abs(a - b) for a, b in zip(actual, wanted)) <= tolerance,
                f"{label}: quadrant at {xy} incorrect")


def open_bounded_photo(path: Path, size: tuple[int, int], image_format: str) -> Image.Image:
    """Check header bounds before allocating decoded pixels."""
    image = Image.open(path)
    if image.size != size or image.format != image_format:
        image.close()
        raise ValueError(f"{path.name}: wrong header dimensions/format")
    return image


def verify_source_photos(directory: Path, ocr_host: bool) -> None:
    with open_bounded_photo(directory / ALPHA, PHOTO, "PNG") as image:
        require(image.mode == "RGBA", "Alpha fixture must be RGBA")
        verify_quadrants(image, tuple((*c, a) for c, a in zip(RGB, ALPHAS)), ALPHA, 0)
    with open_bounded_photo(directory / ORIENTED, PHOTO, "JPEG") as image:
        require(dict(image.getexif()) == {274: 6}, "Orientation fixture has incorrect EXIF")
        oriented = ImageOps.exif_transpose(image)
        require(oriented.size == PHOTO[::-1], "Orientation was not applied")
        verify_quadrants(oriented, (RGB[2], RGB[0], RGB[3], RGB[1]), ORIENTED)
    with open_bounded_photo(directory / OCR, OCR_SIZE[::-1], "JPEG") as image:
        require(dict(image.getexif()) == {274: 6}, "OCR fixture has incorrect EXIF")
        upright = ImageOps.exif_transpose(image).convert("L")
        require(upright.size == OCR_SIZE, "OCR orientation/dimensions incorrect")
        dark = upright.point(lambda pixel: 255 if pixel < 96 else 0)
        for y0, y1 in ((35, 150), (150, 270)):
            require(dark.crop((40, y0, OCR_SIZE[0] - 40, y1)).histogram()[-1] > 900,
                    "OCR fixture has missing text line")
        if ocr_host:
            with tempfile.TemporaryDirectory(prefix="pk-ocr-host-", dir=directory.parent) as temp:
                target = Path(temp) / "upright.png"
                upright.save(target)
                text = execute("tesseract", target, "stdout", "-l", "eng", "--psm", "6").decode("utf-8")
                require(tuple(line.strip() for line in text.splitlines() if line.strip()) == OCR_LINES,
                        "Independent desktop OCR did not match fixture text")


def verify_vector_pdf(path: Path, pages: list[tuple[str, int, int, int]]) -> None:
    verify_pdf(path, pages)
    rows = execute("pdfimages", "-list", path).decode("utf-8").splitlines()
    require(not any(re.match(r"^\s*\d+\s+\d+\s", row) for row in rows), "Searchable/vector PDF was rasterized")
    for page in range(1, len(pages) + 1):
        raster = execute("pdftoppm", "-r", "36", "-f", str(page), "-l", str(page), "-singlefile", "-png", path)
        with Image.open(io.BytesIO(raster)) as painted:
            px = painted.convert("RGB").tobytes()
            require(sum(b - r > 90 and g - r > 40 for r, g, b in zip(px[0::3], px[1::3], px[2::3])) > 250,
                    f"{path.name}: vector swatch not visible on page {page}")


def verify_tone(path: Path) -> None:
    raw = ffmpeg(
        "-ss", "0.25", "-i", path, "-map", "0:a:0", "-t", "0.25",
        "-ac", "1", "-ar", "48000", "-c:a", "pcm_s16le", "-f", "s16le", "-",
    )
    samples = array.array("h", raw)
    if sys.byteorder != "little":
        samples.byteswap()
    require(len(samples) == 12000, "Could not decode full audio window")
    rms = math.sqrt(sum(sample * sample for sample in samples) / len(samples))
    crossings = sum(x <= 0 < y for x, y in zip(samples, samples[1:]))
    require(rms > 300 and abs(crossings * 4 - TONE_HZ) <= 12, "AAC track is silent or the wrong tone")


def verify_source_video(directory: Path) -> None:
    for name in (AV, SILENT):
        path = directory / name
        verify_video(path, 4.0, (WIDTH, HEIGHT), name == AV, COLORS)
        yellow = ffmpeg(
            "-ss", "3.2", "-i", path, "-map", "0:v:0", "-frames:v", "1",
            "-vf", "scale=1:1", "-pix_fmt", "rgb24", "-threads:v", "1", "-f", "rawvideo", "-",
        )
        require(len(yellow) == 3 and min(yellow[:2]) > 170 and yellow[2] < 70,
                "Yellow fourth source segment is missing")
        tracks = ffprobe(path, "-show_streams")["streams"]
        video = next(s for s in tracks if s["codec_type"] == "video")
        require(video["pix_fmt"] == "yuv420p" and video["avg_frame_rate"] == f"{FPS}/1"
                and "Baseline" in video["profile"], "Not the expected SDR baseline video")
        frames = ffprobe(
            path, "-select_streams", "v:0", "-show_frames",
            "-show_entries", "frame=key_frame,best_effort_timestamp_time",
        )["frames"]
        require(len(frames) == 4 * FPS and [i for i, frame in enumerate(frames) if frame["key_frame"]] == [0],
                "Expected exactly one GOP for the fractional trim scenario")
        if name == AV:
            audio = next(s for s in tracks if s["codec_type"] == "audio")
            require(audio["channels"] == 1 and audio["sample_rate"] == "48000", "Wrong audio channels/rate")
            verify_tone(path)


def verify_sources(directory: Path, ocr_host: bool) -> None:
    require({p.name for p in directory.iterdir()} == {*SOURCES, MANIFEST}, "Fixture inventory mismatch")
    manifest = json.loads(checked_file(directory / MANIFEST, 16384).read_text(encoding="utf-8"))
    require(manifest["schema"] == 1 and set(manifest["files"]) == set(SOURCES), "Unexpected manifest schema/inventory")
    total = 0
    for name, recipe in SOURCES.items():
        path = checked_file(directory / name)
        size = path.stat().st_size
        total += size
        require(manifest["files"][name] == {"recipe": recipe, "bytes": size, "sha256": sha(path)},
                f"Fixture provenance/hash/size mismatch: {name}")
    require(total <= MAX_INPUT_BYTES, "Pack exceeded 1 MiB")
    for label, value in QR.items():
        require((directory / (label + ".txt")).read_bytes() == value.encode("utf-8"),
                f"Wrong QR UTF-8 bytes: {label}")
    verify_source_photos(directory, ocr_host)
    verify_vector_pdf(directory / PAGE_A, A)
    verify_vector_pdf(directory / PAGE_B, B)
    verify_source_video(directory)
    print(f"PASS {len(SOURCES)} synthetic inputs, {total} bytes plus manifest; host checks only")


def make(directory: Path) -> None:
    pattern(alpha=True).save(directory / ALPHA)
    exif6(pattern(alpha=False), directory / ORIENTED)
    ocr = Image.new("RGB", OCR_SIZE, "white")
    draw = ImageDraw.Draw(ocr)
    font = ImageFont.load_default(size=64)
    for y, line in zip((45, 165), OCR_LINES):
        draw.text((68, y), line, font=font, fill="black", stroke_width=1)
    exif6(ocr.transpose(Image.Transpose.ROTATE_90), directory / OCR)
    for label, text in QR.items():
        (directory / (label + ".txt")).write_bytes(text.encode("utf-8"))
    write_pdf(directory / PAGE_A, A)
    write_pdf(directory / PAGE_B, B)
    make_video(directory)
    json_write(directory / MANIFEST, {
        "schema": 1, "generator": "tool/android_review/fixture_pack.py",
        "tools": {"pillow": pillow_version, "ffmpeg": execute("ffmpeg", "-version").decode("utf-8").splitlines()[0]},
        "files": {name: {"recipe": recipe, "bytes": (directory / name).stat().st_size,
                         "sha256": sha(directory / name)} for name, recipe in SOURCES.items()},
    })


def verify_exports(directory: Path, qr: bool, ocr: bool) -> None:
    def f(name: str) -> Path:
        return checked_file(directory / name, MAX_EXPORT_BYTES)

    with open_bounded_photo(f("resized-alpha.png"), (96, 64), "PNG") as image:
        # Compare RGBA pixels, not PNG's chosen representation (e.g. tRNS).
        alpha = image.convert("RGBA").getchannel("A")
        verify_quadrant_alpha = tuple(alpha.getpixel(xy) for xy in ((24, 16), (72, 16), (24, 48), (72, 48)))
        require(verify_quadrant_alpha == ALPHAS, "Alpha export changed representative alpha levels")
    with open_bounded_photo(f("resized-upright.jpg"), (64, 96), "JPEG") as image:
        require(image.getexif().get(274, 1) == 1, "Orientation was not baked into output")
        verify_quadrants(image.convert("RGB"), (RGB[2], RGB[0], RGB[3], RGB[1]), "upright export", 24)
    verify_vector_pdf(f("merged.pdf"), B + A)
    verify_vector_pdf(f("split-alpha-two.pdf"), [A[1]])
    verify_vector_pdf(f("split-alpha-one.pdf"), [A[0]])
    trim = f("trimmed.mp4")
    verify_video(trim, 1.5, (WIDTH, HEIGHT), True, ((0.20, 1), (0.95, 2)))
    verify_tone(trim)
    compressed = f("compressed.mp4")
    verify_video(compressed, 4.0, (640, 360), True, COLORS)
    verify_tone(compressed)
    verify_video(f("compressed-silent.mp4"), 4.0, (640, 360), False, COLORS)
    if ocr:
        actual = f("ocr-result.txt").read_text(encoding="utf-8").split()
        require(actual == " ".join(OCR_LINES).split(), "Exported OCR text mismatch")
    if qr:
        with tempfile.TemporaryDirectory(prefix="pk-qr-verify-", dir=directory.parent) as temp:
            target = Path(temp)
            for name in QR:
                path = f(name + ".png")
                with Image.open(path) as image:
                    require(image.format == "PNG" and all(0 < side <= 2048 for side in image.size),
                            "QR exported image isn't a bounded PNG")
                shutil.copyfile(path, target / path.name)
            json_write(target / "qr-expected.json", QR)
            print(execute(sys.executable, TOOL.parent / "photo_qr" / "verify_qr.py", target).decode().strip())
    print("PASS 8 media exports: exact image/PDF structure and decoded MP4 checks")
    print("Optional text/QR check:", f"OCR={'yes' if ocr else 'not run'}, QR={'yes' if qr else 'not run'}")


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    sub = cli.add_subparsers(dest="command", required=True)
    for verb in ("make", "verify"):
        mode = sub.add_parser(verb)
        mode.add_argument("folder", help="pack folder outside source checkout; must be new for make")
        mode.add_argument("--ocr-host", action="store_true", help="also verify source text with Tesseract eng")
    exports = sub.add_parser("verify-exports")
    exports.add_argument("pack", help="original fixture folder; file hashes checked again")
    exports.add_argument("folder", help="separate folder of exported copies outside source checkout")
    exports.add_argument("--qr", action="store_true", help="also verify both exported QR PNGs with host libzbar")
    exports.add_argument("--ocr", action="store_true", help="also verify exported OCR text")
    args = cli.parse_args()
    if args.command == "verify-exports":
        pack, result = external_folder(args.pack), external_folder(args.folder)
        require(pack != result and not result.is_relative_to(pack) and not pack.is_relative_to(result),
                "Keep source and export folders separate")
        verify_sources(pack, False)
        verify_exports(result, args.qr, args.ocr)
    else:
        path = external_folder(args.folder, new=args.command == "make")
        if args.command == "make":
            make(path)
        verify_sources(path, args.ocr_host)


if __name__ == "__main__":
    main()
