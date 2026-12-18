"""Inspect the exact PDFium archives pinned by pdfium_dart 0.4.4 (offline)."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import struct
import subprocess
import tarfile
import tempfile
from pathlib import Path

PINNED = {
    "android-arm": "ac4ac5319ded88ba5d885747a6b2641e7f712c9797de0770465104abe4dbf7da",
    "android-arm64": "0495e57163429937caaee1bdd9b07924a7098dbd51d1b97645d124e349f097b4",
    "android-x64": "bd68707f29f2316c20f9d5c793b8731796a4a65408ac4d3c30bc606390354e41",
    "android-x86": "9d4f7edf5b46e1ab155d9da3e56520f2554900997c74e21951f524ea7928c622",
    "linux-x64": "e1c3ce6e270cb5e0c20816b379ad9f2c1309972697c505f508de92bf5e7d6659",
}
MACHINES = {
    "android-arm": ("ELF32", "ARM"),
    "android-arm64": ("ELF64", "AArch64"),
    "android-x64": ("ELF64", "Advanced Micro Devices X86-64"),
    "android-x86": ("ELF32", "Intel 80386"),
    "linux-x64": ("ELF64", "Advanced Micro Devices X86-64"),
}


def require(condition: bool, reason: str) -> None:
    if not condition:
        raise RuntimeError(reason)


def readelf(*args: str) -> str:
    return subprocess.run(
        ["readelf", *args], check=True, capture_output=True, text=True, timeout=20
    ).stdout


def _android_api(path: str) -> int:
    """First 32-bit descriptor word of the standard Android ABI note."""
    raw = readelf("-x", ".note.android.ident", path)
    words = []
    for line in raw.splitlines():
        match = re.match(r"\s*0x[0-9a-f]+\s+((?:[0-9a-f]{8}\s*){1,4})", line)
        if match:
            words.extend(match.group(1).split())
    note = bytes.fromhex("".join(words))
    require(len(note) >= 24, "Android ABI note missing or truncated")
    namesz, descsz, _ = struct.unpack_from("<III", note)
    require(note[12 : 12 + namesz].rstrip(b"\0") == b"Android" and descsz >= 4,
            "Invalid Android ABI note")
    return struct.unpack_from("<I", note, 12 + (namesz + 3 & ~3))[0]


def audit(root: Path, target: str) -> dict:
    archive = root / f"pdfium-{target}.tgz"
    with archive.open("rb") as handle:
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
    require(digest == PINNED[target], f"Pinned archive mismatch: {archive.name}")

    with tarfile.open(archive) as tar:
        library = tar.extractfile("lib/libpdfium.so")
        require(library is not None, f"No shared object: {archive.name}")
        data = library.read()
        notice = {}
        for member in tar.getmembers():
            name = member.name
            if member.isfile() and ("licen" in name.lower() or "notice" in name.lower()):
                text = tar.extractfile(member).read()
                require(bool(text.strip()), f"Empty license notice: {name}")
                notice[name] = hashlib.sha256(text).hexdigest()
        require(len(notice) >= 2, f"Native license inventory incomplete: {archive.name}")

    with tempfile.TemporaryDirectory(prefix="pixelkit-pdfium-elf-") as stage:
        library_path = Path(stage) / "libpdfium.so"
        library_path.write_bytes(data)
        path = str(library_path)
        header = readelf("-Wh", path)
        cls, machine = MACHINES[target]
        require(
            re.search(rf"^\s*Class:\s+{cls}\s*$", header, re.M) is not None
            and re.search(rf"^\s*Machine:\s+{re.escape(machine)}\s*$", header, re.M) is not None,
            f"Unmatched ELF architecture: {archive.name}",
        )
        loads = [line.split() for line in readelf("-Wl", path).splitlines()
                 if line.lstrip().startswith("LOAD ")]
        alignment = min(int(load[-1], 16) for load in loads)
        if target in {"android-arm64", "android-x64"}:
            require(alignment >= 0x4000, "64-bit Android library is not 16 KB aligned")
            require(all((int(load[1], 16) - int(load[2], 16)) % 0x4000 == 0 for load in loads),
                    "Android 64-bit ELF segment offset does not align at 16 KB")
        abi_api = _android_api(path) if target.startswith("android-") else None
        if abi_api is not None:
            require(0 < abi_api <= 26, f"ELF Android ABI floor {abi_api} exceeds PixelKit minSdk")
        symbols = readelf("--dyn-syms", "--wide", path)
        for symbol in ("FPDF_ImportPagesByIndex", "FPDF_DocumentHasValidCrossReferenceTable"):
            require(re.search(rf"\b{symbol}\b", symbols) is not None,
                    f"Missing {symbol} in {archive.name}")
        dependencies = re.findall(r"\(NEEDED\).*?\[([^]]+)\]", readelf("-Wd", path))

    return {
        "archive": archive.name,
        "archive_sha256": digest,
        "library_sha256": hashlib.sha256(data).hexdigest(),
        "library_bytes": len(data),
        "elf_class": cls,
        "machine": machine,
        "lowest_load_alignment_bytes": alignment,
        "android_sdk_note": abi_api,
        "needed": dependencies,
        "license_notice_sha256": dict(sorted(notice.items())),
    }


if __name__ == "__main__":
    arg = argparse.ArgumentParser(description=__doc__)
    arg.add_argument("directory", type=Path)
    tree = arg.parse_args().directory
    results = {target: audit(tree, target) for target in PINNED}
    android = [results[t]["license_notice_sha256"] for t in PINNED if t.startswith("android-")]
    require(all(files == android[0] for files in android), "Android per-ABI notice inventory differs")
    print(json.dumps({"release": "chromium/8125", "archives": results}, indent=2))
