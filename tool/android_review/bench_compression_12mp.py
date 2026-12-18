#!/usr/bin/env python3
"""Local 12 MP synthetic T01 host benchmark; no Android or SDK/network calls."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import time

import numpy as np
from PIL import Image, __version__ as pillow_version

TOOL = Path(__file__).resolve().parent
REPO = TOOL.parents[1]
WIDTH, HEIGHT = 4000, 3000
LIMIT = 32 * 1024 * 1024
FIXTURE = "synthetic-12mp.jpg"
OUTPUT = "t01-representative.jpg"
REPORT = "compression-host-report.json"


def sha(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def generate(path: Path) -> dict:
    """Twelve visibly different regions; deterministic fixed integer formulas."""
    start = time.perf_counter_ns()
    pixels = np.empty((HEIGHT, WIDTH, 3), dtype=np.uint8)
    x = np.arange(WIDTH, dtype=np.uint32)[None, :]
    for first in range(0, HEIGHT, 64):
        y = np.arange(first, min(first + 64, HEIGHT), dtype=np.uint32)[:, None]
        tile = x // 1000 + 4 * (y // 1000)
        # A fixed integer mix supplies texture. Other terms add gradients,
        # line contours, and edges at several spatial frequencies.
        mixed = (x * np.uint32(0xA511E9B3)) ^ (y * np.uint32(0x63D83595))
        mixed ^= mixed >> 16
        mixed *= np.uint32(0x7FEB352D)
        mixed ^= mixed >> 15
        noise = ((mixed >> 24).astype(np.int32) - 128)
        noise = noise * (tile.astype(np.int32) % 6 + 1) // 12
        ridges = (((x // (7 + tile * 3)) ^ (y // (13 + tile * 2))) & 1).astype(np.int32)
        fine = (ridges * (5 + (tile % 3) * 7)).astype(np.int32)
        base = [
            (x // 13 + y // 31 + tile * 19) % 226 + 15,
            (x // 29 + y // 11 + tile * 29) % 208 + 22,
            (x // 19 + y // 17 + tile * 13) % 220 + 18,
        ]
        for channel, gradient in enumerate(base):
            value = gradient.astype(np.int32) + noise + ((-1) ** channel) * fine
            pixels[first:first + len(y), :, channel] = np.clip(value, 0, 255)
    image = Image.fromarray(pixels)
    image.save(path, "JPEG", quality=96, subsampling=0, optimize=False, progressive=False)
    generation_us = (time.perf_counter_ns() - start) // 1000
    return {
        "recipe": "pixelkit-synthetic-textured-grid-v1",
        "name": path.name,
        "bytes": path.stat().st_size,
        "width": WIDTH,
        "height": HEIGHT,
        "pixels": WIDTH * HEIGHT,
        "mime": "image/jpeg",
        "sha256": sha(path),
        "generated_us_excluded_from_benchmark": generation_us,
        "pillow": pillow_version,
        "numpy": np.__version__,
    }


def evidence_jpeg(path: Path) -> dict | None:
    if not path.is_file() or not 0 < path.stat().st_size <= LIMIT:
        return None
    try:
        with Image.open(path) as image:
            if image.format != "JPEG" or image.size != (WIDTH, HEIGHT):
                return None
            image.load()  # Independent libjpeg/Pillow reopen, outside all samples.
    except OSError:
        return None
    return {
        "name": path.name, "bytes": path.stat().st_size, "width": WIDTH,
        "height": HEIGHT, "mime": "image/jpeg", "sha256": sha(path),
    }


def summary(values: list[int]) -> dict:
    if not values:
        return {"count": 0}
    by_cost = sorted(values)
    return {
        "count": len(values), "min_us": by_cost[0],
        "median_us": statistics.median(by_cost),
        "p95_nearest_rank_us": by_cost[math.ceil(0.95 * len(by_cost)) - 1],
        "max_us": by_cost[-1],
    }


def verify(data: dict, fixture: dict, export: dict | None, target: int | None,
           warmups: int, runs: int) -> list[str]:
    failures = []
    if export is None:
        return ["noIndependentlyDecodableJpeg"]
    if export["bytes"] >= fixture["bytes"]:
        failures.append("notSmallerThanHighQualitySyntheticSource")
    if data.get("byte_identical_successful_outputs") is not True:
        failures.append("nondeterministicRepeatOutput")
    records = data.get("records", [])
    if len(records) != warmups + runs:
        failures.append("incompleteSamples")
    if data.get("quality") != 80 or data.get("target_bytes") != target:
        failures.append("unexpectedCodecOptions")
    for i, row in enumerate(records):
        planned_phase = "warmup" if i < warmups else "measured"
        ordinal = i + 1 if i < warmups else i + 1 - warmups
        if row["phase"] != planned_phase or row["ordinal"] != ordinal:
            failures.append("incorrectSamplePhase")
        if row["error"] is not None:
            failures.append("codec:" + row["error"])
            continue
        if not 0 < row["engine_us"] <= row["worker_wall_us"]:
            failures.append("invalidTimings")
        if [row[k] for k in ("width", "height", "mime", "output_bytes")] != [
            WIDTH, HEIGHT, "image/jpeg", export["bytes"],
        ]:
            failures.append("unexpectedOutputGeometryMimeOrSize")
        if row["input_bytes"] != fixture["bytes"]:
            failures.append("unexpectedInputSize")
        if row["quality_used"] not in ({80} if target is None else {80, 60, 40, 1}):
            failures.append("unexpectedQualityUsed")
        expected_target = None if target is None else export["bytes"] <= target
        if row["target_met"] is not expected_target:
            failures.append("misreportedTargetStatus")
    return list(dict.fromkeys(failures))


def valid_kib(value: str) -> int:
    try:
        kib = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("expected an integer KiB target") from error
    if not 1 <= kib <= 32768:
        raise argparse.ArgumentTypeError("expected 1 to 32768 KiB")
    return kib


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", help="new scratch output folder outside this checkout")
    parser.add_argument("--dart", default="dart", help="existing Dart SDK executable")
    parser.add_argument("--warmups", type=int, choices=range(1, 4), default=1)
    parser.add_argument("--runs", type=int, choices=range(1, 11), default=5)
    parser.add_argument("--target-kib", type=valid_kib, metavar="KIB")
    args = parser.parse_args()
    folder = Path(args.folder).expanduser().resolve()
    if folder.is_relative_to(REPO):
        parser.error("choose a fresh scratch directory outside the source checkout")
    config = REPO / ".dart_tool/package_config.json"
    if not config.is_file():
        parser.error("an existing offline-resolved .dart_tool/package_config.json is required")
    folder.mkdir(mode=0o700, parents=False, exist_ok=False)
    fixture_path = folder / FIXTURE
    fixture = generate(fixture_path)
    if evidence_jpeg(fixture_path) is None:
        raise RuntimeError("Could not independently verify the generated 12 MP source JPEG")
    target = None if args.target_kib is None else args.target_kib * 1024

    start = time.perf_counter_ns()
    child_result = None
    data = {}
    failures = []
    try:
        child_result = subprocess.run(
            [args.dart, f"--packages={config}", str(TOOL / "compression_12mp_benchmark.dart"),
             str(fixture_path), str(folder / OUTPUT), str(args.warmups),
             str(args.runs), "none" if target is None else str(target)],
            cwd=folder, capture_output=True, timeout=180 * (args.warmups + args.runs),
            env={**os.environ, "DART_SUPPRESS_ANALYTICS": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true"},
            check=False,
        )
    except subprocess.TimeoutExpired:
        failures.append("hostProcessWatchdog")
    except OSError:
        failures.append("dartExecutableUnavailable")
    if child_result is not None:
        try:
            decoded = json.loads(child_result.stdout)
            if not isinstance(decoded, dict):
                raise ValueError("expected a Dart metrics object")
            data = decoded
        except ValueError:
            failures.append("invalidOrMissingDartReport")
        if child_result.returncode:
            failures.append("dartWorkerExitedNonzero")
    host_process_us = (time.perf_counter_ns() - start) // 1000
    output = evidence_jpeg(folder / OUTPUT)
    failures.extend(verify(data, fixture, output, target, args.warmups, args.runs))
    unchanged = sha(fixture_path) == fixture["sha256"]
    if not unchanged:
        failures.append("sourceFileModified")
    samples = [r for r in data.get("records", []) if r["phase"] == "measured" and r["error"] is None]
    report = {
        "schema": 1,
        "scope": "desktopDartHostOnly",
        "android_evidence": False,
        "fixture": fixture,
        "fixture_file_unchanged": unchanged,
        "independently_reopened_sample": output,
        "host_process_us_excluding_fixture_generation_and_independent_validation": host_process_us,
        "engine": data,
        "measured_engine": summary([r["engine_us"] for r in samples]),
        "measured_worker_wall": summary([r["worker_wall_us"] for r in samples]),
        "invariant_failures": failures,
    }
    (folder / REPORT).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps({"report": str(folder / REPORT), "measured_engine": report["measured_engine"],
                      "measured_worker_wall": report["measured_worker_wall"], "failures": failures}))
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
