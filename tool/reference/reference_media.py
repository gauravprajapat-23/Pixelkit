#!/usr/bin/env python3
"""PK-P00 desktop reference fixtures and output oracles. No Android claims."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def require(ok: bool, detail: str) -> None:
    if not ok:
        raise RuntimeError(detail)


def execute(*argv: str | Path, expect_fail: bool = False) -> bytes:
    cmd = [str(arg) for arg in argv]
    result = subprocess.run(cmd, capture_output=True, timeout=60, check=False)
    if (result.returncode != 0) != expect_fail:
        raise RuntimeError(
            f"unexpected exit {result.returncode} from {cmd!r}: "
            f"{result.stderr.decode(errors='replace').strip()}"
        )
    return result.stdout


def ffmpeg(*argv: str | Path) -> bytes:
    return execute("ffmpeg", "-v", "error", "-xerror", "-nostdin", *argv)


def ffprobe(path: Path, *argv: str) -> dict:
    return json.loads(execute("ffprobe", "-v", "error", *argv, "-of", "json", path))


def write_pdf(path: Path, pages: list[tuple[str, int, int, int]]) -> None:
    # Deliberately independent of the app's PDF library. The built-in Helvetica
    # font is used for small ASCII fixtures and is not bundled as font data.
    kids = " ".join(f"{4 + 2*i} 0 R" for i in range(len(pages)))
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Count {len(pages)} /Kids [{kids}] >>".encode("ascii"),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    for i, (label, width, height, rotate) in enumerate(pages):
        # Each page has searchable text, a vector graphic, and independent geometry.
        stream = (
            f"BT /F1 16 Tf 30 80 Td ({label}) Tj ET\n"
            "0 0.4 0.8 rg 30 30 50 30 re f\n"
        ).encode("ascii")
        objects.extend((
            (
                f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width} {height}] "
                f"/Rotate {rotate} /Resources << /Font << /F1 3 0 R >> >> "
                f"/Contents {5 + 2*i} 0 R >>"
            ).encode("ascii"),
            f"<< /Length {len(stream)} >>\nstream\n".encode("ascii")
            + stream + b"endstream",
        ))
    data = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for i, payload in enumerate(objects, 1):
        offsets.append(len(data))
        data.extend(f"{i} 0 obj\n".encode("ascii") + payload + b"\nendobj\n")
    xref = len(data)
    data.extend(f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode("ascii"))
    for offset in offsets[1:]:
        data.extend(f"{offset:010} 00000 n \n".encode("ascii"))
    data.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\n"
        f"startxref\n{xref}\n%%EOF\n".encode("ascii")
    )
    path.write_bytes(data)


MERGED = [
    ("PIXELKIT B PAGE ONE", 420, 290, 0),
    ("PIXELKIT A PAGE ONE", 300, 420, 0),
    ("PIXELKIT A PAGE TWO ROTATED", 500, 300, 90),
]


def verify_pdf(path: Path, expected: list[tuple[str, int, int, int]]) -> None:
    meta = execute("pdfinfo", path).decode(errors="replace")
    count = re.search(r"^Pages:\s*(\d+)\s*$", meta, re.M)
    require(count is not None and int(count.group(1)) == len(expected), f"{path}: bad count")
    for i, (label, width, height, rotate) in enumerate(expected, 1):
        page_text = execute("pdftotext", "-f", str(i), "-l", str(i), path, "-")
        require(page_text.decode("utf-8").strip() == label, f"{path}: page {i} order/text")
        geometry = execute("pdfinfo", "-box", "-f", str(i), "-l", str(i), path).decode()
        match = re.search(r"^Page\s+\d+\s+MediaBox:\s*(.*)$", geometry, re.M)
        rotation = re.search(r"^Page\s+\d+\s+rot:\s*(\d+)\s*$", geometry, re.M)
        require(
            match is not None and list(map(float, match.group(1).split()))
            == [0, 0, width, height]
            and rotation is not None and int(rotation.group(1)) == rotate,
            f"{path}: page {i} geometry\n{geometry}",
        )


def generate(directory: Path) -> dict[str, Path]:
    paths = {name: directory / fn for name, fn in (
        ("a", "pdf-a.pdf"), ("b", "pdf-b.pdf"), ("bad", "not-really-a-pdf.pdf"),
        ("av", "sdr-avc-aac-colors.mp4"), ("silent", "sdr-avc-silent.mp4"),
    )}
    write_pdf(paths["a"], MERGED[1:])
    write_pdf(paths["b"], MERGED[:1])
    paths["bad"].write_bytes(b"%PDF-1.4\nsynthetic missing xref and page tree\n%%EOF\n")
    sources: list[str] = []
    for color in ("red", "green", "blue", "yellow"):
        sources += ["-f", "lavfi", "-i", f"color=c={color}:s=320x240:r=10:d=1"]
    ffmpeg(
        *sources, "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=4",
        "-filter_complex", "[0:v][1:v][2:v][3:v]concat=n=4:v=1:a=0[v]",
        "-map", "[v]", "-map", "4:a", "-c:v", "libx264", "-preset", "fast",
        "-pix_fmt", "yuv420p", "-g", "100", "-sc_threshold", "0", "-bf", "0",
        "-c:a", "aac", "-threads", "1", paths["av"],
    )
    ffmpeg("-i", paths["av"], "-an", "-c:v", "copy", paths["silent"])
    # At 1.2s the selected frame is genuinely inside the source GOP.
    frames = ffprobe(
        paths["av"], "-select_streams", "v:0", "-show_frames",
        "-show_entries", "frame=key_frame,best_effort_timestamp_time",
    )["frames"]
    require(len(frames) == 40 and sum(f["key_frame"] for f in frames) == 1,
            f"Expected one GOP across forty frames, got {len(frames)} frames")
    return paths


def verify_video(
    path: Path, duration: float, size: tuple[int, int], audio: bool,
    samples: tuple[tuple[float, int], ...],
) -> dict:
    probe = ffprobe(path, "-show_streams", "-show_format")
    streams = probe["streams"]
    expected = [("video", "h264")] + ([("audio", "aac")] if audio else [])
    tracks = sorted((s["codec_type"], s["codec_name"]) for s in streams)
    require(tracks == sorted(expected), f"{path}: unexpected tracks {tracks}")
    video = next(s for s in streams if s["codec_type"] == "video")
    require((video["width"], video["height"]) == size, f"{path}: wrong dimensions")
    seconds = float(probe["format"]["duration"])
    require(abs(seconds - duration) <= 0.12, f"{path}: duration {seconds}, expected {duration}")
    require("mp4" in probe["format"]["format_name"].split(","), f"{path}: not MP4")
    ffmpeg("-i", path, "-map", "0:v:0", "-map", "0:a:0?" if audio else "0:v:0?",
           "-f", "null", "-")
    for timestamp, dominant in samples:
        rgb = ffmpeg(
            "-ss", str(timestamp), "-i", path, "-map", "0:v:0", "-frames:v", "1",
            "-vf", "scale=1:1", "-pix_fmt", "rgb24", "-threads:v", "1",
            "-f", "rawvideo", "-",
        )
        require(
            len(rgb) == 3 and rgb[dominant] - max(c for i, c in enumerate(rgb) if i != dominant) > 55,
            f"{path}: wrong visual segment at {timestamp}s: {list(rgb)}",
        )
    return {"duration_s": seconds, "pixels": list(size), "tracks": tracks}


def verify_outputs(merged: Path, split: Path, trim: Path, compressed: Path, silent: Path) -> None:
    verify_pdf(merged, MERGED)
    print("PASS PDF merge: 3 searchable pages in order B1,A1,A2; sizes and rotation retained")
    verify_pdf(split, MERGED[1:])
    print("PASS PDF split: merged pages 2–3, searchable A1,A2 with original geometry")
    print("PASS video trim:", verify_video(trim, 1.5, (320, 240), True, ((0.0, 1), (1.1, 2))))
    print("PASS video compress:", verify_video(
        compressed, 4.0, (160, 120), True, ((0.2, 0), (1.2, 1), (2.2, 2))
    ))
    print("PASS silent video:", verify_video(
        silent, 4.0, (160, 120), False, ((0.2, 0), (2.2, 2))
    ))


def self_test(directory: Path) -> None:
    f = generate(directory)
    original_hashes = {name: hashlib.sha256(path.read_bytes()).digest() for name, path in f.items()}
    merged, split, trim, compressed, silent = (
        directory / name for name in (
            "merged.pdf", "split-2-3.pdf", "trim.mp4", "compressed.mp4", "silent-compressed.mp4"
        )
    )
    execute("pdfunite", f["b"], f["a"], merged)
    execute("pdfseparate", "-f", "2", "-l", "3", merged, directory / "page-%d.pdf")
    execute("pdfunite", directory / "page-2.pdf", directory / "page-3.pdf", split)
    execute("pdfinfo", f["bad"], expect_fail=True)
    print("PASS malformed PDF reference fixture is rejected")
    ffmpeg("-ss", "1.2", "-i", f["av"], "-t", "1.5", "-c:v", "libx264",
           "-preset", "fast", "-c:a", "aac", "-threads", "1", trim)
    for src, output in ((f["av"], compressed), (f["silent"], silent)):
        ffmpeg("-i", src, "-vf", "scale=160:120", "-c:v", "libx264", "-b:v", "96k",
               "-preset", "fast", "-c:a", "aac", "-threads", "1", output)
    verify_outputs(merged, split, trim, compressed, silent)
    require(
        all(hashlib.sha256(f[name].read_bytes()).digest() == digest
            for name, digest in original_hashes.items()),
        "reference operations modified originals",
    )
    print("PASS source hashes unchanged; reference host only, Android is unverified")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--make-fixtures", action="store_true", help="create a fresh fixture subfolder")
    mode.add_argument("--verify", type=Path, nargs=5,
                      metavar=("MERGED", "SPLIT", "TRIM", "COMPRESSED", "SILENT"))
    args = parser.parse_args()
    tools = ["ffmpeg", "ffprobe"]
    if not args.make_fixtures:
        tools.extend(("pdfinfo", "pdftotext"))
    if not args.make_fixtures and args.verify is None:
        tools.extend(("pdfunite", "pdfseparate"))
    missing = [tool for tool in tools if shutil.which(tool) is None]
    require(not missing, f"Missing host tools: {', '.join(missing)}")
    root = Path(__file__).resolve().parent
    if args.verify:
        verify_outputs(*args.verify)
    elif args.make_fixtures:
        directory = Path(tempfile.mkdtemp(prefix="fixtures-", dir=root))
        generate(directory)
        print(directory)
    else:
        with tempfile.TemporaryDirectory(prefix="reference-", dir=root) as work:
            self_test(Path(work))


if __name__ == "__main__":
    main()
