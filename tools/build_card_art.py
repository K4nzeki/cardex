#!/usr/bin/env python3
"""Build the offline artwork descriptor database."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import re
import sqlite3
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

ART_CONFIG = {
    "artCanvasWidth": 252,
    "artCanvasHeight": 352,
    "phashSize": 48,
    "phashBlock": 12,
    "dhashWidth": 9,
    "dhashHeight": 8,
    "colorWidth": 4,
    "colorHeight": 4,
    "emptyColorBinFill": "nearest_valid",
    "claheClip": 2.0,
    "claheTile": 8,
    "glareThreshold": 250,
    "labEncoding": "opencv_8bit_raw",
    "hashSimilarityWeight": 0.70,
    "colorSimilarityWeight": 0.30,
    "artMinSimilarity": 0.86,
    "artMargin": 0.060,
    "orientGap": 0.010,
    "artTieBand": 0.020,
    "rectifyShrink": 0.0,
}

ART_VERSION = "2"
_SAFE_ID = re.compile(r"[^A-Za-z0-9._-]")
_FULL_ART = (
    "illustration rare",
    "special illustration rare",
    "full art",
    "alternate art",
    "gold",
    "hyper rare",
    "secret rare",
    "shiny rare",
    "ultra rare",
    "rare v",
)
_CROP_BOXES = {
    0: (0.07, 0.11, 0.93, 0.50),
    1: (0.09, 0.10, 0.91, 0.50),
    2: (0.08, 0.08, 0.92, 0.92),
}


def safe_image_stem(card_id: str) -> str:
    return _SAFE_ID.sub("_", str(card_id or ""))


def classify_layout(rarity: str | None, release_date: str | None) -> int:
    rarity_l = (rarity or "").lower()
    if any(token in rarity_l for token in _FULL_ART):
        return 2
    try:
        if release_date and release_date < "2007-01-01":
            return 1
    except TypeError:
        pass
    return 0


def _crop_box(layout: int, width: int, height: int) -> tuple[int, int, int, int]:
    x0, y0, x1, y1 = _CROP_BOXES[layout]
    return (
        int(np.floor(x0 * width)),
        int(np.floor(y0 * height)),
        int(np.ceil(x1 * width)),
        int(np.ceil(y1 * height)),
    )


def crop_art(bgr: np.ndarray, layout: int) -> np.ndarray:
    h, w = bgr.shape[:2]
    x0, y0, x1, y1 = _crop_box(layout, w, h)
    return bgr[y0:y1, x0:x1]


def _pack_bits(bits: np.ndarray) -> bytes:
    flat = bits.astype(np.uint8).reshape(-1)
    pad = (-len(flat)) % 8
    if pad:
        flat = np.concatenate((flat, np.zeros(pad, dtype=np.uint8)))
    return np.packbits(flat).tobytes()


def _normalise(crop: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    gray = cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
    clahe = cv2.createCLAHE(
        clipLimit=ART_CONFIG["claheClip"],
        tileGridSize=(ART_CONFIG["claheTile"], ART_CONFIG["claheTile"]),
    )
    return clahe.apply(gray), cv2.cvtColor(crop, cv2.COLOR_BGR2Lab)


def descriptor_bytes(crop: np.ndarray) -> tuple[bytes, bytes, bytes]:
    gray, lab = _normalise(crop)
    size = ART_CONFIG["phashSize"]
    block = ART_CONFIG["phashBlock"]
    small = cv2.resize(gray, (size, size), interpolation=cv2.INTER_AREA)
    spectrum = cv2.dct(small.astype(np.float32))
    low = spectrum[:block, :block].reshape(-1)
    # Keep the first 64 coefficients after DC. The larger DCT block
    # preserves higher-frequency artwork detail while the packed output
    # remains byte-compatible with the 64-bit descriptor.
    coefficients = low[1:64]
    median = float(np.median(coefficients))
    bits = np.zeros(64, dtype=np.uint8)
    bits[1:] = (coefficients > median).astype(np.uint8)
    bits[0] = 0
    phash = _pack_bits(bits)

    dh = cv2.resize(
        gray,
        (ART_CONFIG["dhashWidth"], ART_CONFIG["dhashHeight"]),
        interpolation=cv2.INTER_AREA,
    )
    dhash = _pack_bits(dh[:, :-1] > dh[:, 1:])

    glare = np.all(crop >= ART_CONFIG["glareThreshold"], axis=2)
    valid = (~glare).astype(np.float32)
    lab_float = lab.astype(np.float32)
    masked = lab_float * valid[..., None]
    weighted = cv2.resize(
        masked,
        (ART_CONFIG["colorWidth"], ART_CONFIG["colorHeight"]),
        interpolation=cv2.INTER_AREA,
    )
    denominator = cv2.resize(
        valid,
        (ART_CONFIG["colorWidth"], ART_CONFIG["colorHeight"]),
        interpolation=cv2.INTER_AREA,
    )
    color = np.zeros_like(weighted)
    np.divide(
        weighted,
        denominator[..., None],
        out=color,
        where=denominator[..., None] > 1e-6,
    )
    valid_bins = np.argwhere(denominator > 1e-6)
    if not len(valid_bins):
        raise ValueError("art crop is entirely masked by glare")
    for y, x in np.argwhere(denominator <= 1e-6):
        nearest = min(
            valid_bins,
            key=lambda point: (
                abs(int(point[0]) - int(y)) + abs(int(point[1]) - int(x)),
                int(point[0]),
                int(point[1]),
            ),
        )
        color[y, x] = color[nearest[0], nearest[1]]
    channels = np.empty((4, 4, 3), dtype=np.uint8)
    channels[..., 0] = np.clip(np.rint(color[..., 0]), 0, 255)
    channels[..., 1] = np.clip(np.rint(color[..., 1]), 0, 255)
    channels[..., 2] = np.clip(np.rint(color[..., 2]), 0, 255)
    color_bytes = channels.reshape(-1).tobytes()
    return phash, dhash, color_bytes


def descriptor_from_reference(raw: bytes, layout: int) -> tuple[bytes, bytes, bytes]:
    with Image.open(io.BytesIO(raw)) as im:
        rgb = np.asarray(im.convert("RGB"))
    bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
    h, w = bgr.shape[:2]
    canvas = cv2.resize(
        bgr,
        (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
        interpolation=cv2.INTER_AREA,
    )
    return descriptor_bytes(crop_art(canvas, layout))


def _work(args: tuple[str, str, int, str]) -> tuple[str, int, bytes, bytes, bytes, str | None]:
    card_id, image_path, layout, stem = args
    try:
        raw = Path(image_path).read_bytes()
        phash, dhash, color = descriptor_from_reference(raw, layout)
        return card_id, layout, phash, dhash, color, None
    except Exception as exc:  # noqa: BLE001 - report bad image and continue
        return card_id, layout, b"", b"", b"", f"{stem}: {exc}"


def _create_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE art (
          card_id TEXT PRIMARY KEY,
          layout INTEGER NOT NULL,
          phash BLOB NOT NULL,
          dhash BLOB NOT NULL,
          color BLOB NOT NULL,
          kp BLOB NOT NULL,
          desc BLOB NOT NULL
        );
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """
    )


def build(args: argparse.Namespace) -> None:
    catalog = sqlite3.connect(args.catalog)
    rows = catalog.execute(
        """
        SELECT c.id, c.rarity, e.release_date, c.image_url
        FROM cards c
        LEFT JOIN expansions e ON e.id = c.expansion_id
        WHERE c.image_url IS NOT NULL AND c.image_url != ''
        ORDER BY c.id
        """
    ).fetchall()
    if args.limit:
        rows = rows[: args.limit]

    jobs = []
    for card_id, rarity, release_date, _ in rows:
        layout = classify_layout(rarity, release_date)
        stem = safe_image_stem(card_id)
        jobs.append((card_id, str(Path(args.images_dir) / f"{stem}.webp"), layout, stem))

    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary_output = output.with_name(f"{output.stem}.tmp{output.suffix}")
    if temporary_output.exists():
        temporary_output.unlink()
    conn = sqlite3.connect(temporary_output)
    _create_schema(conn)
    conn.execute("BEGIN")
    missing = []
    bad = []
    complete = 0
    results: dict[str, tuple[int, bytes, bytes, bytes]] = {}
    with ProcessPoolExecutor(max_workers=args.workers) as pool:
        futures = [pool.submit(_work, job) for job in jobs]
        for future in as_completed(futures):
            card_id, layout, phash, dhash, color, error = future.result()
            if error:
                bad.append(error)
                continue
            results[card_id] = (layout, phash, dhash, color)
    for card_id in sorted(results):
        layout, phash, dhash, color = results[card_id]
        conn.execute(
            "INSERT INTO art VALUES (?, ?, ?, ?, ?, ?, ?)",
            (card_id, layout, phash, dhash, color, b"", b""),
        )
        complete += 1
    config_json = json.dumps(ART_CONFIG, sort_keys=True, separators=(",", ":"))
    conn.executemany(
        "INSERT INTO meta(key, value) VALUES (?, ?)",
        (("version", ART_VERSION), ("art_config", config_json)),
    )
    conn.commit()
    conn.execute("VACUUM")
    conn.close()
    check = sqlite3.connect(temporary_output)
    try:
        integrity = check.execute("PRAGMA integrity_check").fetchone()[0]
        if integrity != "ok":
            raise RuntimeError(f"art database integrity check failed: {integrity}")
    finally:
        check.close()
    os.replace(temporary_output, output)

    report_path = (
        Path(args.report)
        if args.report
        else output.with_name(f"{output.stem}_report.txt")
    )
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(
        "\n".join(
            [
                f"rows={complete}",
                f"cards={len(rows)}",
                f"missing_or_bad={len(rows) - complete}",
                *bad,
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    version_path = output.with_suffix(".version")
    temporary_version = version_path.with_name(f"{version_path.name}.tmp")
    temporary_version.write_text(ART_VERSION + "\n", encoding="utf-8")
    os.replace(temporary_version, version_path)
    size = output.stat().st_size
    print(f"rows={complete} cards_without_art={len(rows) - complete}")
    print(f"file_size_mb={size / 1_000_000:.3f}")
    print(f"mb_per_1000={size / max(1, complete) * 1000 / 1_000_000:.3f}")
    print(f"report={report_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", default="assets/database/card_catalog.db")
    parser.add_argument("--images-dir", default="tools/out/card_images")
    parser.add_argument("--output", default="assets/database/card_art.db")
    parser.add_argument("--report", default=None)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--limit", type=int, default=0)
    args = parser.parse_args()
    build(args)


if __name__ == "__main__":
    main()
