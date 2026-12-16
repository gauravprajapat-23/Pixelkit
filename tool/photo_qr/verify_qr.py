"""Decode Dart-generated QR images independently with Linux zbar + Pillow."""
import ctypes as c
import json
from pathlib import Path
import sys
from PIL import Image

z = c.CDLL("libzbar.so.0")
P, I, U, L = c.c_void_p, c.c_int, c.c_uint, c.c_ulong

def bind(name, result, *args):
    function = getattr(z, "zbar_" + name)
    function.restype, function.argtypes = result, args
    return function

new_scan = bind("image_scanner_create", P)
close_scan = bind("image_scanner_destroy", None, P)
new_image = bind("image_create", P)
close_image = bind("image_destroy", None, P)
set_format = bind("image_set_format", None, P, L)
set_size = bind("image_set_size", None, P, U, U)
set_data = bind("image_set_data", None, P, P, L, P)
scan = bind("scan_image", I, P, P)
first = bind("image_first_symbol", P, P)
kind = bind("symbol_get_type", I, P)
data = bind("symbol_get_data", P, P)
length = bind("symbol_get_data_length", U, P)

folder = Path(sys.argv[1])
scanner = new_scan()
try:
    for label, expected in json.loads((folder / "qr-expected.json").read_text()).items():
        with Image.open(folder / (label + ".png")) as png:
            gray = png.convert("L")
            raw = gray.tobytes()
        buf = c.create_string_buffer(raw)
        img = new_image()
        try:
            set_format(img, int.from_bytes(b"Y800", "little"))
            set_size(img, *gray.size)
            set_data(img, c.cast(buf, P), len(raw), None)
            if scan(scanner, img) != 1:
                raise ValueError(f"Expected one QR in {label}")
            symbol = first(img)
            if not symbol or kind(symbol) != 64:
                raise ValueError(f"Expected QR in {label}")
            actual = c.string_at(data(symbol), length(symbol)).decode("utf-8")
            if actual != expected:
                raise ValueError(f"Mismatched QR bytes in {label}")
            print("PASS independent QR roundtrip:", label)
        finally:
            close_image(img)
finally:
    close_scan(scanner)
