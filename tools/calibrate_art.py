#!/usr/bin/env python3
"""Calibrate artwork matching thresholds on perturbed real references."""

from __future__ import annotations

import argparse
import random
import sqlite3
import time
from collections import defaultdict
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from art_spike import _load_index, _perturb, _similarity
from build_card_art import (
    ART_CONFIG,
    classify_layout,
    crop_art,
    descriptor_bytes,
    safe_image_stem,
)


def _quantile(values: list[float], fraction: float) -> float:
    values = sorted(values)
    return values[min(len(values) - 1, int((len(values) - 1) * fraction))]


def _same_art_groups(catalog: sqlite3.Connection) -> dict[str, set[str]]:
    groups: dict[str, set[str]] = defaultdict(set)
    for card_id, phash, dhash in catalog.execute(
        "SELECT id, phash, dhash FROM cards "
        "WHERE phash IS NOT NULL AND dhash IS NOT NULL"
    ):
        groups[f"{phash}{dhash}"].add(card_id)
    return groups


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", default="assets/database/card_catalog.db")
    parser.add_argument("--images-dir", default="tools/out/card_images")
    parser.add_argument("--art-db", default="assets/database/card_art.db")
    parser.add_argument("--sample", type=int, default=500)
    args = parser.parse_args()

    ids, ph, dh, color = _load_index(args.art_db)
    id_to_index = {card_id: i for i, card_id in enumerate(ids)}
    catalog = sqlite3.connect(args.catalog)
    rows = catalog.execute(
        """
        SELECT c.id, c.rarity, e.release_date
        FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id
        """
    ).fetchall()
    rows = [row for row in rows if row[0] in id_to_index]
    groups = _same_art_groups(catalog)
    catalog.close()
    rng = random.Random(20261215)
    rng.shuffle(rows)
    rows = rows[: args.sample]

    recalls = {1: 0, 5: 0, 10: 0, 30: 0}
    outcomes = []
    timings = []
    for card_id, rarity, release_date in rows:
        path = Path(args.images_dir) / f"{safe_image_stem(card_id)}.webp"
        if not path.exists():
            continue
        with Image.open(path) as image:
            rgb = np.asarray(image.convert("RGB"))
        canvas = cv2.resize(
            cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR),
            (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
            interpolation=cv2.INTER_AREA,
        )
        layout = classify_layout(rarity, release_date)
        photo = _perturb(
            canvas,
            random.Random(rng.randint(0, 2**31 - 1)),
        )
        if rng.choice((True, False)):
            photo = cv2.rotate(photo, cv2.ROTATE_180)
        query = descriptor_bytes(crop_art(photo, layout))
        sw = time.perf_counter()
        scores0 = _similarity(ph, dh, color, query)
        rotated = cv2.rotate(photo, cv2.ROTATE_180)
        query180 = descriptor_bytes(crop_art(rotated, layout))
        scores180 = _similarity(ph, dh, color, query180)
        timings.append((time.perf_counter() - sw) * 1000)
        orient180 = scores180.max() - scores0.max() >= ART_CONFIG["orientGap"]
        scores = scores180 if orient180 else scores0
        order = np.argsort(-scores)
        true_index = id_to_index[card_id]
        rank = int(np.where(order == true_index)[0][0]) + 1
        for k in recalls:
            recalls[k] += rank <= k
        best = int(order[0])
        second = int(order[1])
        margin = float(scores[best] - scores[second])
        same_art: set[str] = set()
        for group in groups.values():
            if card_id in group:
                same_art = group
                break
        top_is_same_art = ids[best] in same_art
        outcomes.append(
            (
                float(scores[best]),
                margin,
                ids[best] == card_id,
                top_is_same_art,
                ids[best],
            )
        )

    measured = len(outcomes)
    print("=== ART CALIBRATION ===")
    print(f"cards={measured}")
    for k, count in recalls.items():
        print(f"recall@{k}={count / max(1, measured):.3f}")
    print(
        "art_ms p50/p95="
        f"{_quantile(timings, .50):.1f}/{_quantile(timings, .95):.1f}"
    )

    print("sweep (min_similarity, margin):")
    for min_similarity in (0.80, 0.82, 0.84, 0.86):
        for margin_min in (0.035, 0.05, 0.06, 0.08):
            wrong_high = correct_high = ambiguous = low = 0
            for similarity, margin, correct, same_art, _ in outcomes:
                if similarity < min_similarity:
                    low += 1
                elif margin < margin_min:
                    ambiguous += 1
                elif correct or same_art:
                    correct_high += 1
                else:
                    wrong_high += 1
            print(
                f"  min={min_similarity:.2f} margin={margin_min:.3f}: "
                f"wrong_high={wrong_high} correct_high={correct_high} "
                f"ambiguous={ambiguous} low={low}"
            )

    pairs = 0
    pair_ambiguous = 0
    for group in groups.values():
        if len(group) < 2:
            continue
        pair = sorted(group)[:2]
        if pair[0] not in id_to_index or pair[1] not in id_to_index:
            continue
        a = id_to_index[pair[0]]
        b = id_to_index[pair[1]]
        scores = _similarity(
            ph,
            dh,
            color,
            (bytes(ph[a]), bytes(dh[a]), bytes(color[a])),
        )
        order = np.argsort(-scores)
        top = ids[int(order[0])]
        margin = float(scores[order[0]] - scores[order[1]])
        if top in group and margin < ART_CONFIG["artMargin"]:
            pair_ambiguous += 1
        pairs += 1
        if pairs >= 50:
            break
    print(f"same_art_pairs={pairs} ambiguous={pair_ambiguous}")
    print("chosen_config:")
    print(
        "  kArtMinSimilarity="
        f"{ART_CONFIG['artMinSimilarity']}, "
        "kArtMargin="
        f"{ART_CONFIG['artMargin']}, "
        "kOrientGap="
        f"{ART_CONFIG['orientGap']}, "
        "kRectifyShrink="
        f"{ART_CONFIG['rectifyShrink']}"
    )


if __name__ == "__main__":
    main()
