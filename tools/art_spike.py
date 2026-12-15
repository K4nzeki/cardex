#!/usr/bin/env python3
"""Throwaway artwork descriptor spike and calibration."""

from __future__ import annotations

import argparse
import io
import random
import sqlite3
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from build_card_art import (
    ART_CONFIG,
    classify_layout,
    crop_art,
    descriptor_bytes,
    descriptor_from_reference,
    safe_image_stem,
)
from build_card_catalog import fingerprint_bytes


def _perturb(card: np.ndarray, rng: random.Random) -> np.ndarray:
    h, w = card.shape[:2]
    angle = rng.uniform(-5, 5)
    scale = rng.uniform(0.90, 1.0)
    center = (w / 2, h / 2)
    matrix = cv2.getRotationMatrix2D(center, angle, scale)
    out = cv2.warpAffine(
        card,
        matrix,
        (w, h),
        flags=cv2.INTER_CUBIC,
        borderMode=cv2.BORDER_REFLECT_101,
    )

    brightness = rng.uniform(0.70, 1.30)
    out = np.clip(out.astype(np.float32) * brightness, 0, 255).astype(np.uint8)
    sigma = rng.uniform(0, 1.5)
    if sigma:
        out = cv2.GaussianBlur(out, (0, 0), sigma)

    # Holo/rainbow overlay at low contrast.
    yy, xx = np.mgrid[0:h, 0:w]
    rainbow = (
        18 * np.sin((xx + yy) / 37)
        + 14 * np.sin((xx - yy) / 29)
        + 10 * np.sin(xx / 19)
    )
    tint = np.stack((rainbow, rainbow * 0.7, -rainbow), axis=2)
    out = np.clip(out.astype(np.float32) + tint, 0, 255).astype(np.uint8)

    # Glare blob covering 2-5% of the card.
    frac = rng.uniform(0.02, 0.05)
    radius = int(np.sqrt(frac * w * h / np.pi))
    cx = rng.randint(radius, max(radius + 1, w - radius))
    cy = rng.randint(radius, max(radius + 1, h - radius))
    mask = np.zeros((h, w), dtype=np.uint8)
    cv2.circle(mask, (cx, cy), radius, 255, -1)
    mask = cv2.GaussianBlur(mask, (0, 0), max(1, radius / 3))
    alpha = (mask.astype(np.float32) / 255) * 0.75
    out = np.clip(
        out.astype(np.float32) * (1 - alpha[..., None])
        + np.full_like(out, 255, dtype=np.float32) * alpha[..., None],
        0,
        255,
    ).astype(np.uint8)

    # 1.5%-wide background bleed along the card edge.
    bleed = max(2, round(min(w, h) * 0.015))
    edge = np.mean(out, axis=(0, 1)).astype(np.uint8)
    out[:bleed] = edge
    out[-bleed:] = edge
    out[:, :bleed] = edge
    out[:, -bleed:] = edge

    quality = rng.randint(60, 91)
    ok, encoded = cv2.imencode(".jpg", out, [cv2.IMWRITE_JPEG_QUALITY, quality])
    if not ok:
        raise RuntimeError("JPEG encode failed")
    return cv2.imdecode(encoded, cv2.IMREAD_COLOR)


def _load_index(
    db_path: str,
) -> tuple[list[str], np.ndarray, np.ndarray, np.ndarray]:
    con = sqlite3.connect(db_path)
    rows = con.execute(
        "SELECT card_id, phash, dhash, color FROM art ORDER BY card_id"
    ).fetchall()
    ids = [r[0] for r in rows]
    ph = np.frombuffer(b"".join(r[1] for r in rows), dtype=np.uint8).reshape(-1, 8)
    dh = np.frombuffer(b"".join(r[2] for r in rows), dtype=np.uint8).reshape(-1, 8)
    color = np.frombuffer(b"".join(r[3] for r in rows), dtype=np.uint8).reshape(-1, 48)
    return ids, ph, dh, color


def _similarity(
    ph: np.ndarray,
    dh: np.ndarray,
    color: np.ndarray,
    query: tuple[bytes, bytes, bytes],
) -> np.ndarray:
    qph = np.frombuffer(query[0], dtype=np.uint8)
    qdh = np.frombuffer(query[1], dtype=np.uint8)
    qcolor = np.frombuffer(query[2], dtype=np.uint8)
    hash_dist = np.bitwise_count(np.bitwise_xor(ph, qph)).sum(axis=1)
    hash_dist += np.bitwise_count(np.bitwise_xor(dh, qdh)).sum(axis=1)
    color_dist = np.abs(color.astype(np.int16) - qcolor).mean(axis=1) / 255
    return (
        1
        - ART_CONFIG["hashSimilarityWeight"] * hash_dist / 128
        - ART_CONFIG["colorSimilarityWeight"] * color_dist
    )


def _quantile(values: list[float], fraction: float) -> float:
    values = sorted(values)
    return values[min(len(values) - 1, int((len(values) - 1) * fraction))]


def _bits_bytes(value: str) -> np.ndarray:
    return np.packbits(np.fromiter((c == "1" for c in value), dtype=np.uint8))


def _old_distances(
    ph: np.ndarray,
    dh: np.ndarray,
    query: tuple[str, str, str],
) -> np.ndarray:
    qph = _bits_bytes(query[0])
    qdh = _bits_bytes(query[1])
    return (
        np.bitwise_count(np.bitwise_xor(ph, qph)).sum(axis=1)
        + np.bitwise_count(np.bitwise_xor(dh, qdh)).sum(axis=1)
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", default="assets/database/card_catalog.db")
    parser.add_argument("--images-dir", default="tools/out/card_images")
    parser.add_argument("--art-db", default="assets/database/card_art.db")
    parser.add_argument("--sample", type=int, default=200)
    args = parser.parse_args()

    ids, ph, dh, color = _load_index(args.art_db)
    catalog = sqlite3.connect(args.catalog)
    old_rows = catalog.execute(
        "SELECT id, phash, dhash FROM cards "
        "WHERE phash IS NOT NULL AND dhash IS NOT NULL"
    ).fetchall()
    catalog.close()
    old_ids = [row[0] for row in old_rows]
    old_ph = np.asarray([_bits_bytes(row[1]) for row in old_rows]).reshape(-1, 8)
    old_dh = np.asarray([_bits_bytes(row[2]) for row in old_rows]).reshape(-1, 8)
    old_index = {card_id: i for i, card_id in enumerate(old_ids)}
    id_set = set(ids)
    catalog = sqlite3.connect(args.catalog)
    rows = catalog.execute(
        """
        SELECT c.id, c.rarity, e.release_date
        FROM cards c
        LEFT JOIN expansions e ON e.id = c.expansion_id
        """
    ).fetchall()
    catalog.close()
    rows = [r for r in rows if r[0] in id_set]
    rng = random.Random(20261215)
    rng.shuffle(rows)
    sample = rows[: args.sample]

    debug_dir = Path("tools/out/art_debug")
    debug_dir.mkdir(parents=True, exist_ok=True)
    true_scores = []
    wrong_scores = []
    old_true_scores = []
    old_wrong_scores = []
    recall1 = recall5 = recall30 = 0
    old_recall1 = old_recall5 = old_recall30 = 0
    measured = 0

    for n, (card_id, rarity, release_date) in enumerate(sample):
        path = Path(args.images_dir) / f"{safe_image_stem(card_id)}.webp"
        with Image.open(path) as im:
            rgb = np.asarray(im.convert("RGB"))
        bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
        layout = classify_layout(rarity, release_date)
        canvas = cv2.resize(
            bgr,
            (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
            interpolation=cv2.INTER_AREA,
        )
        if n < 20:
            crop = crop_art(canvas, layout)
            cv2.imwrite(str(debug_dir / f"{n:02d}-{layout}-{safe_image_stem(card_id)}.png"), crop)

        for _ in range(4):
            photo = _perturb(canvas, rng)
            query = descriptor_bytes(crop_art(photo, layout))
            scores = _similarity(ph, dh, color, query)
            idx = ids.index(card_id)
            true_scores.append(float(scores[idx]))
            other = np.delete(scores, idx)
            wrong_scores.append(float(np.max(other)))

            order = np.argsort(-scores)
            rank = int(np.where(order == idx)[0][0]) + 1

            recall1 += rank <= 1
            recall5 += rank <= 5
            recall30 += rank <= 30

            ok, encoded = cv2.imencode(".png", photo)
            if not ok:
                raise RuntimeError("PNG encode failed")
            old_fp = fingerprint_bytes(encoded.tobytes())
            old_distances = _old_distances(old_ph, old_dh, old_fp)
            old_index_position = old_index[card_id]
            old_scores = 1 - old_distances / 128
            old_true_scores.append(float(old_scores[old_index_position]))
            old_other = np.delete(old_scores, old_index_position)
            old_wrong_scores.append(float(np.max(old_other)))
            old_order = np.argsort(-old_scores)
            old_rank = int(np.where(old_order == old_index_position)[0][0]) + 1
            old_recall1 += old_rank <= 1
            old_recall5 += old_rank <= 5
            old_recall30 += old_rank <= 30
            measured += 1

    print("=== ART SPIKE ===")
    print(
        "true p5/p50/p95:",
        _quantile(true_scores, 0.05),
        _quantile(true_scores, 0.50),
        _quantile(true_scores, 0.95),
    )
    print(
        "wrong p5/p50/p95:",
        _quantile(wrong_scores, 0.05),
        _quantile(wrong_scores, 0.50),
        _quantile(wrong_scores, 0.95),
    )
    print(
        f"recall@1={recall1 / measured:.3f} "
        f"recall@5={recall5 / measured:.3f} "
        f"recall@30={recall30 / measured:.3f}"
    )
    print(
        "gap true_p95 - wrong_p5:",
        _quantile(true_scores, 0.95) - _quantile(wrong_scores, 0.05),
    )
    print(
        "old true p5/p50/p95:",
        _quantile(old_true_scores, 0.05),
        _quantile(old_true_scores, 0.50),
        _quantile(old_true_scores, 0.95),
    )
    print(
        "old wrong p5/p50/p95:",
        _quantile(old_wrong_scores, 0.05),
        _quantile(old_wrong_scores, 0.50),
        _quantile(old_wrong_scores, 0.95),
    )
    print(
        f"old recall@1={old_recall1 / measured:.3f} "
        f"old recall@5={old_recall5 / measured:.3f} "
        f"old recall@30={old_recall30 / measured:.3f}"
    )
    print(f"debug_crops={debug_dir}")


if __name__ == "__main__":
    main()
