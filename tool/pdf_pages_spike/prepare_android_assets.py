"""Prepare or verify a development-only PDFium Android asset source set."""

from __future__ import annotations

import argparse
import hashlib
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tarfile

sys.dont_write_bytecode = True
from audit_assets import PINNED

_ABIS = {
    "arm64-v8a": "android-arm64",
    "armeabi-v7a": "android-arm",
    "x86_64": "android-x64",
}
_NOTICES = "assets/pixelkit/pdfium-notices/chromium-8125/"
_MANIFEST = Path(__file__).with_name("android_pdfium_8125.sha256")
_REPO = Path(__file__).resolve().parents[2]
_PIN = re.compile(r"([0-9a-f]{64})  ([A-Za-z0-9_./-]+)")
_JNI = {f"jniLibs/{abi}/libpdfium.so" for abi in _ABIS}


def _assert(ok: bool, message: str) -> None:
    if not ok:
        raise ValueError(message)


def _digest(path: Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def expected_files() -> dict[str, str]:
    pins: dict[str, str] = {}
    for row in _MANIFEST.read_text(encoding="utf-8").splitlines():
        if not row or row.startswith("#"):
            continue
        m = _PIN.fullmatch(row)
        _assert(m is not None, "Malformed PDFium asset pin")
        digest, path = m.groups()
        _assert(not any(part in {"", ".", ".."} for part in path.split("/")),
                "Invalid PDFium asset path")
        _assert(path not in pins, "Duplicate PDFium asset pin")
        pins[path] = digest
    _assert(_JNI <= pins.keys(), "An Android ABI pin is missing")
    _assert(len(pins) == len(_JNI) + 22, "Expected 3 ELF files and 22 original notices")
    _assert(all(name in _JNI or name.startswith(_NOTICES) for name in pins),
            "Unexpected asset in the reviewed PDFium manifest")
    return pins


def verify(bundle: Path) -> None:
    _assert(bundle.is_dir() and not bundle.is_symlink(), "Invalid PDFium bundle directory")
    pins = expected_files()
    dirs = {
        str(parent)
        for name in pins
        for parent in PurePosixPath(name).parents
        if str(parent) != "."
    }
    checked: set[str] = set()
    for entry in bundle.rglob("*"):
        name = entry.relative_to(bundle).as_posix()
        _assert(not entry.is_symlink(), f"Symlink is not a PDFium asset: {name}")
        if entry.is_dir():
            _assert(name in dirs, f"Unexpected PDFium asset directory: {name}")
        else:
            _assert(entry.is_file() and name in pins, f"Unexpected PDFium asset: {name}")
            _assert(_digest(entry) == pins[name], f"PDFium asset checksum mismatch: {name}")
            checked.add(name)
    _assert(checked == pins.keys(),
            f"Missing PDFium assets: {', '.join(sorted(pins.keys() - checked))}")


def _checked_member(archive: tarfile.TarFile, name: str, sha256: str, limit: int) -> bytes:
    # Never call extractall or trust a tar member as a destination path.
    member = archive.getmember(name)
    _assert(member.isfile() and 0 < member.size <= limit, f"Invalid archive member: {name}")
    with archive.extractfile(member) as stream:
        data = stream.read(limit + 1)
    _assert(len(data) == member.size and hashlib.sha256(data).hexdigest() == sha256,
            f"PDFium archive member checksum mismatch: {name}")
    return data


def _write(bundle: Path, name: str, data: bytes) -> None:
    path = bundle / name
    path.parent.mkdir(exist_ok=True, parents=True)
    with path.open("xb") as stream:
        stream.write(data)


def prepare(archives: Path, bundle: Path) -> None:
    _assert(not bundle.exists() and not bundle.is_symlink(), "Choose a new output directory")
    resolved = bundle.resolve()
    _assert(_REPO != resolved and _REPO not in resolved.parents,
            "Prepare the native asset bundle outside the repository")
    _assert(resolved.parent.is_dir(), "The output parent directory must already exist")
    pins = expected_files()
    notices = {name: digest for name, digest in pins.items() if name.startswith(_NOTICES)}
    assets = {}
    for abi, target in _ABIS.items():
        name = f"pdfium-{target}.tgz"
        source = archives / name
        _assert(source.is_file() and not source.is_symlink(), f"Missing regular archive: {name}")
        _assert(_digest(source) == PINNED[target], f"PDFium archive checksum mismatch: {name}")
        assets[abi] = source
    resolved.mkdir()
    complete = False
    try:
        for index, (abi, file) in enumerate(assets.items()):
            # Revalidate the open archive bytes we actually read, not a second
            # path lookup after an earlier checksum.
            with file.open("rb") as source:
                digest = hashlib.file_digest(source, "sha256").hexdigest()
                _assert(digest == PINNED[_ABIS[abi]],
                        f"PDFium archive checksum mismatch: {file.name}")
                source.seek(0)
                with tarfile.open(fileobj=source, mode="r:gz") as archive:
                    lib = f"jniLibs/{abi}/libpdfium.so"
                    _write(resolved, lib,
                           _checked_member(archive, "lib/libpdfium.so", pins[lib], 16 * 1024 * 1024))
                    for destination, pin in notices.items():
                        upstream = destination[len(_NOTICES):]
                        data = _checked_member(archive, upstream, pin, 1024 * 1024)
                        if index == 0:
                            _write(resolved, destination, data)
        verify(resolved)
        complete = True
    finally:
        if not complete:
            shutil.rmtree(resolved)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_subparsers(dest="mode", required=True)
    new = mode.add_parser("prepare", help="extract verified archives to a new bundle")
    new.add_argument("archives", type=Path)
    new.add_argument("bundle", type=Path)
    check = mode.add_parser("verify", help="verify an existing bundle without touching it")
    check.add_argument("bundle", type=Path)
    args = parser.parse_args()
    try:
        if args.mode == "prepare":
            prepare(args.archives, args.bundle)
        else:
            verify(args.bundle)
    except (ValueError, OSError, KeyError, tarfile.TarError) as error:
        parser.exit(1, f"PDFium assets rejected: {error}\n")
    print("Verified 3 pinned Android ELF files and 22 original notice files.")


if __name__ == "__main__":
    main()
