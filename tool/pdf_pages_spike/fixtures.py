"""Synthetic-only fixture creation/independent Poppler oracle for probe.dart."""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
from pathlib import Path
import re
import subprocess
import sys

sys.dont_write_bytecode = True
REFERENCE = Path(__file__).resolve().parent.parent / "reference" / "reference_media.py"
SPEC = importlib.util.spec_from_file_location("pixelkit_reference_pdf", REFERENCE)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError("Cannot load the existing synthetic PDF fixture helpers")
REF = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(REF)


def require(ok: bool, message: str) -> None:
    if not ok:
        raise RuntimeError(message)


def prepare(root: Path) -> None:
    from pypdf import PdfReader, PdfWriter

    root.mkdir(parents=True, exist_ok=False)
    a = root / "before-a.pdf"
    b = root / "before-b.pdf"
    REF.write_pdf(a, REF.MERGED[1:])
    REF.write_pdf(b, REF.MERGED[:1])
    original = a.read_bytes()
    (root / "invalid.pdf").write_bytes(original[:70])
    (root / "damaged-xref.pdf").write_bytes(
        re.sub(rb"startxref\n\d+", b"startxref\n42", original)
    )
    (root / "repaired-xref.pdf").write_bytes(_break_in_use_xref(original))
    from pypdf.annotations import Text
    from pypdf.generic import RectangleObject

    extended = PdfWriter()
    extended.append_pages_from_reader(PdfReader(a))
    rotated = extended.pages[1]
    rotated.mediabox = RectangleObject([-20, -15, 480, 285])
    rotated.cropbox = RectangleObject([0, -2, 458, 261])
    rotated.bleedbox = RectangleObject([0, 0, 440, 260])
    rotated.trimbox = RectangleObject([8, 8, 420, 240])
    rotated.artbox = RectangleObject([10, 10, 410, 222])
    with (root / "extended-boxes.pdf").open("wb") as handle:
        extended.write(handle)

    interactive = PdfWriter()
    interactive.append_pages_from_reader(PdfReader(a))
    interactive.add_annotation(0, Text(text="synthetic annotation", rect=(10, 10, 30, 30)))
    with (root / "interactive.pdf").open("wb") as handle:
        interactive.write(handle)

    REF.write_pdf(root / "huge-box.pdf", [("PIXELKIT HUGE", 15001, 300, 0)])
    REF.write_pdf(root / "page-limit.pdf", [("PIXELKIT LIMIT", 300, 300, 0)] * 41)
    _write_nested_and_image_fixtures(root)
    for user_password, name in (
        ("synthetic-user", "protected-password.pdf"),
        ("", "protected-empty-password.pdf"),
    ):
        doc = PdfWriter()
        doc.append_pages_from_reader(PdfReader(a))
        # This is synthetic only; the product never encrypts or opens these
        # files for export. AES fixture generation requires cryptography.
        doc.encrypt(user_password, "synthetic-owner", algorithm="AES-128")
        with (root / name).open("wb") as handle:
            doc.write(handle)
    for path in (a, b):
        (root / f"{path.name}.sha256").write_text(hashlib.sha256(path.read_bytes()).hexdigest())
    print("Synthetic input fixtures prepared.")


def _write_nested_and_image_fixtures(root: Path) -> None:
    from io import BytesIO
    from PIL import Image
    from pypdf import PdfWriter
    from pypdf.generic import (
        DecodedStreamObject, DictionaryObject, EncodedStreamObject, NameObject,
        NumberObject, RectangleObject,
    )

    def name(value):
        return NameObject(value)

    def resources(obj):
        return DictionaryObject({name("/XObject"): DictionaryObject({name("/PX"): obj})})

    def page_with_reference(writer, obj, filename):
        page = writer.add_blank_page(300, 300)
        page[name("/Resources")] = resources(obj)
        commands = DecodedStreamObject()
        commands.set_data(b"q 80 0 0 80 35 35 cm /PX Do Q")
        page[name("/Contents")] = writer._add_object(commands)
        with (root / filename).open("wb") as handle:
            writer.write(handle)

    nested = PdfWriter()
    child = None
    for _ in range(19):
        form = DecodedStreamObject()
        form[name("/Type")] = name("/XObject")
        form[name("/Subtype")] = name("/Form")
        form[name("/BBox")] = RectangleObject([0, 0, 100, 100])
        if child is None:
            form.set_data(b"0 0.4 0.9 rg 10 10 20 20 re f")
        else:
            form[name("/Resources")] = resources(child)
            form.set_data(b"/PX Do")
        child = nested._add_object(form)
    page_with_reference(nested, child, "nested-form-limit.pdf")

    image_pdf = PdfWriter()
    image = EncodedStreamObject()
    image[name("/Type")] = name("/XObject")
    image[name("/Subtype")] = name("/Image")
    image[name("/Width")] = NumberObject(17000)
    image[name("/Height")] = NumberObject(1)
    image[name("/ColorSpace")] = name("/DeviceRGB")
    image[name("/BitsPerComponent")] = NumberObject(8)
    image[name("/Filter")] = name("/DCTDecode")
    jpeg = BytesIO()
    Image.new("RGB", (17000, 1), (10, 120, 230)).save(jpeg, "JPEG")
    image._data = jpeg.getvalue()  # already encoded; preserve the synthetic DCT stream
    page_with_reference(image_pdf, image_pdf._add_object(image), "image-edge-limit.pdf")


def verify(root: Path) -> None:
    from PIL import Image

    variants = [
        ("merge-b-a", REF.MERGED),
        ("split-a-2-1", list(reversed(REF.MERGED[1:]))),
    ]
    for name, expected in variants:
        output = root / f"{name}.pdf"
        REF.verify_pdf(output, expected)
        images = REF.execute("pdfimages", "-list", output).decode()
        require(not re.search(r"^\s*\d+\s+\d+\s+image\b", images, re.M),
                f"{name} contains raster image objects")
        subprocess.run(
            ["pdftoppm", "-r", "72", "-png", str(output), str(root / name)],
            check=True,
            capture_output=True,
            timeout=60,
        )
        # Each page's blue vector rectangle is visible at native scale. Full
        # output contains no image objects and the text is separately extracted.
        for page in range(1, len(expected) + 1):
            with Image.open(root / f"{name}-{page}.png") as raster:
                rgb = raster.convert("RGB")
                pixels = rgb.get_flattened_data() if hasattr(rgb, "get_flattened_data") else rgb.getdata()
                blue = sum(1 for r, g, b in pixels if b > 125 and 35 < g < 160 and r < 12)
                require(blue > 900, f"{name} page {page} lost its vector artwork")
        print(f"PASS Poppler {name}: page order, searchable text, PDF box/rotation and vector art")
    for name in ("before-a.pdf", "before-b.pdf"):
        data = (root / name).read_bytes()
        sha = (root / f"{name}.sha256").read_text()
        require(hashlib.sha256(data).hexdigest() == sha, f"Original modified: {name}")
    print("PASS independent SHA-256 check on original synthetic input bytes")


def _break_in_use_xref(original: bytes) -> bytes:
    xref = original.index(b"xref\n")
    broken = original[:xref] + re.sub(
        rb"^\d{10} 00000 n ",
        b"0000000010 00000 n ",
        original[xref:],
        count=1,
        flags=re.M,
    )
    require(broken != original, "Expected damaged in-use xref entry")
    return broken


def verify_extended(root: Path) -> None:
    source = root / "extended-boxes.pdf"
    output = root / "geometry-strict.pdf"
    before = REF.execute("pdfinfo", "-box", "-f", "2", "-l", "2", source).decode()
    after = REF.execute("pdfinfo", "-box", "-f", "1", "-l", "1", output).decode()
    before_text = REF.execute("pdftotext", "-f", "2", "-l", "2", source, "-")
    after_text = REF.execute("pdftotext", "-f", "1", "-l", "1", output, "-")
    require(before_text == after_text and b"PIXELKIT" in after_text, "Content changed")
    for key in ("size", "rot", "MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox"):
        pattern = rf"^Page +\d+ +{key}:\s*(.*)$"
        original = re.search(pattern, before, re.M)
        copied = re.search(pattern, after, re.M)
        require(original is not None and copied is not None and original.group(1) == copied.group(1),
                f"Strict imported page changed {key}")
    print("PASS independent Poppler: shifted Media/Crop/Bleed/Trim/Art boxes, page rotation and text preserved")


def repair_check(root: Path) -> None:
    """Isolated experiment proving a release-blocking repair case."""
    import ctypes
    import os

    original = (root / "before-a.pdf").read_bytes()
    broken = _break_in_use_xref(original)
    library = ctypes.CDLL(os.environ["PDFIUM_PATH"])
    library.FPDF_LoadMemDocument64.argtypes = (ctypes.c_void_p, ctypes.c_size_t, ctypes.c_char_p)
    library.FPDF_LoadMemDocument64.restype = ctypes.c_void_p
    library.FPDF_DocumentHasValidCrossReferenceTable.argtypes = (ctypes.c_void_p,)
    library.FPDF_DocumentHasValidCrossReferenceTable.restype = ctypes.c_int
    library.FPDF_CloseDocument.argtypes = (ctypes.c_void_p,)
    buffer = ctypes.create_string_buffer(broken)
    library.FPDF_InitLibrary()
    try:
        doc = library.FPDF_LoadMemDocument64(buffer, len(broken), None)
        require(bool(doc), "Expected PDFium to repair malformed synthetic xref")
        try:
            require(library.FPDF_DocumentHasValidCrossReferenceTable(doc) == 0,
                    "Malformed xref must be detected by native validity flag")
        finally:
            library.FPDF_CloseDocument(doc)
    finally:
        library.FPDF_DestroyLibrary()
    print("Confirmed release blocker: PDFium opened bad in-use xref, but its native validity flag returned false.")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("action", choices=("prepare", "verify", "verify-extended", "repair-check"))
    args.add_argument("directory", type=Path)
    supplied = args.parse_args()
    {"prepare": prepare, "verify": verify, "verify-extended": verify_extended, "repair-check": repair_check}[supplied.action](supplied.directory)
