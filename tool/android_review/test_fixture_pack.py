#!/usr/bin/env python3
"""Offline check of repeatability and positive/negative synthetic oracles."""
from __future__ import annotations

import ctypes as c
from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageOps

sys.dont_write_bytecode = True
import fixture_pack as f


def expect_refused(action, label: str) -> None:
    try:
        action()
    except (RuntimeError, ValueError):
        print(f"PASS refuses {label}")
    else:
        raise RuntimeError(f"Oracle incorrectly accepted {label}")


def host_qr(path: Path, text: str) -> None:
    """Independent host fixture, never calls the app's QR encoder."""
    lib = c.CDLL("libqrencode.so.4")

    class Code(c.Structure):
        _fields_ = [("version", c.c_int), ("width", c.c_int), ("data", c.POINTER(c.c_ubyte))]

    def bind(name, returns, *args):
        fn = getattr(lib, name)
        fn.restype, fn.argtypes = returns, args
        return fn

    make = bind("QRinput_new2", c.c_void_p, c.c_int, c.c_int)
    eci = bind("QRinput_appendECIheader", c.c_int, c.c_void_p, c.c_uint)
    append = bind("QRinput_append", c.c_int, c.c_void_p, c.c_int, c.c_int, c.c_char_p)
    encode = bind("QRcode_encodeInput", c.POINTER(Code), c.c_void_p)
    free_input = bind("QRinput_free", None, c.c_void_p)
    free_code = bind("QRcode_free", None, c.POINTER(Code))
    data = text.encode("utf-8")
    payload = make(0, 1)
    f.require(bool(payload), "Could not initialize the host QR fixture")
    try:
        f.require(eci(payload, 26) == 0 and append(payload, 2, len(data), data) == 0,
                  "Could not encode UTF-8 ECI host fixture")
        code = encode(payload)
        f.require(bool(code), "Could not encode host fixture")
        try:
            width, quiet, scale = code.contents.width, 4, 8
            size = (width + 2 * quiet) * scale
            image = Image.new("L", (size, size), 255)
            draw = ImageDraw.Draw(image)
            for y in range(width):
                for x in range(width):
                    if code.contents.data[y * width + x] & 1:
                        left, top = (x + quiet) * scale, (y + quiet) * scale
                        draw.rectangle((left, top, left + scale - 1, top + scale - 1), fill=0)
            image.save(path)
        finally:
            free_code(code)
    finally:
        free_input(payload)


def desktop_reference(pack: Path, outputs: Path, work: Path) -> None:
    with Image.open(pack / f.ALPHA) as alpha:
        alpha.resize((96, 64), Image.Resampling.NEAREST).save(outputs / "resized-alpha.png")
    with Image.open(pack / f.ORIENTED) as photo:
        ImageOps.exif_transpose(photo).resize((64, 96)).save(outputs / "resized-upright.jpg", quality=94)
    f.execute("pdfunite", pack / f.PAGE_B, pack / f.PAGE_A, outputs / "merged.pdf")
    for page, label in ((2, "two"), (1, "one")):
        f.execute("pdfseparate", "-f", str(page), "-l", str(page), pack / f.PAGE_A, work / "separate-%d.pdf")
        (work / f"separate-{page}.pdf").rename(outputs / f"split-alpha-{label}.pdf")
    f.ffmpeg("-ss", "1.25", "-i", pack / f.AV, "-t", "1.5",
             "-c:v", "libx264", "-preset", "ultrafast", "-threads:v", "1",
             "-c:a", "aac", outputs / "trimmed.mp4")
    for src, output in ((f.AV, "compressed.mp4"), (f.SILENT, "compressed-silent.mp4")):
        f.ffmpeg("-i", pack / src, "-vf", "scale=640:360",
                 "-c:v", "libx264", "-preset", "ultrafast", "-threads:v", "1",
                 "-c:a", "aac", outputs / output)
    with Image.open(pack / f.OCR) as source:
        upright = work / "ocr-upright.png"
        ImageOps.exif_transpose(source).save(upright)
    (outputs / "ocr-result.txt").write_bytes(f.execute(
        "tesseract", upright, "stdout", "-l", "eng", "--psm", "6",
    ))
    for label, text in f.QR.items():
        host_qr(outputs / (label + ".png"), text)


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: test_fixture_pack.py NEW_TEMP_FOLDER_OUTSIDE_REPOSITORY")
    workspace = f.external_folder(sys.argv[1], new=True)
    one, two, outputs = (workspace / name for name in ("inputs", "repeat", "host-exports"))
    for path in (one, two, outputs):
        path.mkdir()
    f.make(one)
    f.make(two)
    f.verify_sources(one, True)
    f.verify_sources(two, False)
    for name in (*f.SOURCES, f.MANIFEST):
        f.require((one / name).read_bytes() == (two / name).read_bytes(), f"Same-host build differs: {name}")
    print("PASS repeat pack and provenance manifest identical byte-for-byte")
    desktop_reference(one, outputs, workspace)
    f.verify_exports(outputs, True, True)
    f.verify_sources(one, False)

    wrong = one / "qr-ascii.txt"
    original = wrong.read_bytes()
    wrong.write_bytes(original + b"\n")
    expect_refused(lambda: f.verify_sources(one, False), "source payload tampering")
    wrong.write_bytes(original)
    temporary = outputs / "resized-alpha.png"
    old = temporary.read_bytes()
    Image.new("RGBA", (95, 64)).save(temporary)
    expect_refused(lambda: f.verify_exports(outputs, False, False), "incorrect exported photo dimensions")
    temporary.write_bytes(old)
    wrong_pdf = outputs / "merged.pdf"
    old = wrong_pdf.read_bytes()
    f.execute("pdfunite", one / f.PAGE_A, one / f.PAGE_B, workspace / "wrong-order.pdf")
    wrong_pdf.write_bytes((workspace / "wrong-order.pdf").read_bytes())
    expect_refused(lambda: f.verify_exports(outputs, False, False), "wrong searchable PDF page order")
    wrong_pdf.write_bytes(old)
    bad_qr = outputs / "qr-utf8.png"
    host_qr(bad_qr, "Intentionally wrong synthetic test content")
    expect_refused(lambda: f.verify_exports(outputs, True, False), "wrong UTF-8 QR payload")
    host_qr(bad_qr, f.QR["qr-utf8"])
    print("PASS synthetic host proof only; no Android/device testing performed")


if __name__ == "__main__":
    main()
