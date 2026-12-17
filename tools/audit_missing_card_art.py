#!/usr/bin/env python3
"""List catalog cards without an art descriptor and explain why."""

from __future__ import annotations

import argparse
import csv
import sqlite3
import sys
from collections import Counter
from pathlib import Path

import cv2
import numpy as np

from build_card_art import ART_CONFIG, classify_layout, crop_art, safe_image_stem


def audit(
    catalog_path: Path,
    art_db_path: Path,
    images_dir: Path,
) -> list[tuple[str, str, str, str]]:
    catalog = sqlite3.connect(f"file:{catalog_path}?mode=ro", uri=True)
    art_db = sqlite3.connect(f"file:{art_db_path}?mode=ro", uri=True)
    try:
        catalog_ids = {
            row[0] for row in catalog.execute("SELECT id FROM cards")
        }
        art_ids = {
            row[0] for row in art_db.execute("SELECT card_id FROM art")
        }
        missing_ids = catalog_ids - art_ids
        rows = []
        ordered_ids = sorted(missing_ids)
        for offset in range(0, len(ordered_ids), 500):
            batch = ordered_ids[offset : offset + 500]
            rows.extend(
                catalog.execute(
                    """
                    SELECT c.id, c.rarity, e.release_date, c.image_url
                    FROM cards c
                    LEFT JOIN expansions e ON e.id = c.expansion_id
                    WHERE c.id IN ({})
                    ORDER BY c.id
                    """.format(",".join("?" for _ in batch)),
                    tuple(batch),
                ).fetchall()
            )
    finally:
        art_db.close()
        catalog.close()

    report = []
    for card_id, rarity, release_date, image_url in rows:
        source = images_dir / f"{safe_image_stem(card_id)}.webp"
        reason = "missing_download"
        if image_url and image_url.strip() and source.is_file():
            raw = source.read_bytes()
            image = cv2.imdecode(np.frombuffer(raw, dtype=np.uint8), cv2.IMREAD_COLOR)
            if image is None or image.size == 0:
                reason = "bad_image"
            else:
                layout = classify_layout(rarity, release_date)
                canvas = cv2.resize(
                    image,
                    (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
                    interpolation=cv2.INTER_AREA,
                )
                crop = crop_art(canvas, layout)
                reason = (
                    "rejected_crop"
                    if crop.size == 0 or crop.shape[0] == 0 or crop.shape[1] == 0
                    else "buildable_not_indexed"
                )
        report.append((card_id, image_url or "", reason, str(source)))
    return report


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=Path("assets/database/card_catalog.db"))
    parser.add_argument("--art-db", type=Path, default=Path("assets/database/card_art.db"))
    parser.add_argument("--images-dir", type=Path, default=Path("tools/out/card_images"))
    parser.add_argument("--output", default="-", help="CSV path, or - for stdout")
    args = parser.parse_args()

    rows = audit(args.catalog, args.art_db, args.images_dir)
    counts = Counter(row[2] for row in rows)
    stream = sys.stdout if args.output == "-" else Path(args.output).open(
        "w", encoding="utf-8", newline=""
    )
    try:
        writer = csv.writer(stream)
        writer.writerow(("card_id", "image_url", "reason", "expected_image_path"))
        writer.writerows(rows)
    finally:
        if stream is not sys.stdout:
            stream.close()
    print(f"missing_art={len(rows)} reasons={dict(sorted(counts.items()))}", file=sys.stderr)


if __name__ == "__main__":
    main()
