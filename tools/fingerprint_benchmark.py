#!/usr/bin/env python3
"""Offline fingerprint benchmark for clean and perturbed references."""

from __future__ import annotations

import argparse
import collections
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
    safe_image_stem,
)
from build_card_catalog import fingerprint_bytes


def _bits(value: str) -> np.ndarray:
    return np.packbits(np.fromiter((c == "1" for c in value), dtype=np.uint8))


def _perturb(card: np.ndarray, rng: random.Random, kind: str) -> np.ndarray:
    if kind == "clean":
        return card.copy()
    h, w = card.shape[:2]
    angle = rng.uniform(-5, 5)
    scale = rng.uniform(0.9, 1.0)
    matrix = cv2.getRotationMatrix2D((w / 2, h / 2), angle, scale)
    out = cv2.warpAffine(
        card,
        matrix,
        (w, h),
        flags=cv2.INTER_CUBIC,
        borderMode=cv2.BORDER_REFLECT_101,
    )
    brightness = rng.uniform(0.7, 1.3) if kind != "lowlight" else rng.uniform(0.45, 0.7)
    out = np.clip(out.astype(np.float32) * brightness, 0, 255).astype(np.uint8)
    if kind in {"blur", "glare", "foil"}:
        out = cv2.GaussianBlur(out, (0, 0), rng.uniform(0.5, 1.5))
    if kind == "glare":
        yy, xx = np.mgrid[0:h, 0:w]
        mask = ((xx - w * 0.62) ** 2 / (w * 0.22) ** 2 + (yy - h * 0.38) ** 2 / (h * 0.16) ** 2) <= 1
        out[mask] = np.clip(out[mask].astype(np.float32) * 0.35 + 180, 0, 255).astype(np.uint8)
    if kind == "foil":
        rainbow = 22 * np.sin((np.indices((h, w))[1] + np.indices((h, w))[0]) / 31.0)
        tint = np.stack((rainbow, rainbow * 0.6, -rainbow), axis=2)
        out = np.clip(out.astype(np.float32) + tint, 0, 255).astype(np.uint8)
    if kind == "cracked":
        for _ in range(18):
            p1 = (rng.randint(0, w - 1), rng.randint(0, h - 1))
            p2 = (rng.randint(0, w - 1), rng.randint(0, h - 1))
            cv2.line(out, p1, p2, (235, 235, 235), 1, cv2.LINE_AA)
    ok, encoded = cv2.imencode(".jpg", out, [cv2.IMWRITE_JPEG_QUALITY, rng.randint(60, 91)])
    if not ok:
        raise RuntimeError("JPEG encode failed")
    return cv2.imdecode(encoded, cv2.IMREAD_COLOR)


def _variant(row: dict) -> str:
    rarity = (row["rarity"] or "").lower()
    local_id = row["local_id"] or ""
    variants = row["variants"] or ""
    if local_id.startswith("SV"):
        return "SV"
    if local_id.startswith("TG"):
        return "TG"
    if local_id.startswith("GG"):
        return "GG"
    if "shiny" in rarity:
        return "shiny"
    if "illustration" in rarity or "full art" in rarity or "alternate" in rarity:
        return "alt-art"
    if "secret" in rarity or "hyper" in rarity:
        return "secret"
    if "promo" in rarity:
        return "promo"
    if '"reverse": true' in variants:
        return "reverse"
    if '"holo": true' in variants:
        return "holo"
    return "normal"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", default="assets/database/card_catalog.db")
    parser.add_argument("--art-db", default="assets/database/card_art.db")
    parser.add_argument("--images-dir", default="tools/out/card_images")
    parser.add_argument("--sample", type=int, default=300)
    parser.add_argument("--seed", type=int, default=20261215)
    args = parser.parse_args()

    catalog = sqlite3.connect(args.catalog)
    catalog.row_factory = sqlite3.Row
    rows = catalog.execute(
        """
        SELECT c.id, c.name, c.rarity, c.local_id, c.variants,
               c.phash, c.dhash, c.histogram, e.release_date
        FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id
        WHERE c.phash IS NOT NULL ORDER BY c.id
        """
    ).fetchall()
    art = sqlite3.connect(args.art_db)
    art_rows = art.execute(
        "SELECT card_id, phash, dhash, color FROM art ORDER BY card_id"
    ).fetchall()
    art.close()

    art_ids = [r[0] for r in art_rows]
    art_index = {card_id: i for i, card_id in enumerate(art_ids)}
    art_ph = np.frombuffer(b"".join(r[1] for r in art_rows), dtype=np.uint8).reshape(-1, 8)
    art_dh = np.frombuffer(b"".join(r[2] for r in art_rows), dtype=np.uint8).reshape(-1, 8)
    art_col = np.frombuffer(b"".join(r[3] for r in art_rows), dtype=np.uint8).reshape(-1, 48)
    legacy_ids = [r["id"] for r in rows]
    legacy_index = {card_id: i for i, card_id in enumerate(legacy_ids)}
    legacy_ph = np.asarray([_bits(r["phash"]) for r in rows])
    legacy_dh = np.asarray([_bits(r["dhash"]) for r in rows])

    rng = random.Random(args.seed)
    sample = list(rows)
    rng.shuffle(sample)
    sample = sample[: args.sample]
    kinds = ["clean", "rotate180", "blur", "glare", "lowlight", "foil", "cracked"]
    stats: dict[tuple[str, str], collections.Counter] = collections.defaultdict(collections.Counter)

    def record(
        system: str,
        kind: str,
        variant: str,
        order: list[str],
        true_id: str,
        *,
        high: bool = False,
    ) -> None:
        for key in ((system, kind), (system, variant), (system, "all")):
            c = stats[key]
            c["n"] += 1
            c["top1"] += bool(order and order[0] == true_id)
            c["top5"] += true_id in order[:5]
            c["not_sure"] += not high
            c["false_high"] += high and not bool(order and order[0] == true_id)

    for row in sample:
        card_id = row["id"]
        if card_id not in art_index:
            continue
        path = Path(args.images_dir) / f"{safe_image_stem(card_id)}.webp"
        if not path.exists():
            continue
        with Image.open(path) as image:
            rgb = np.asarray(image.convert("RGB"))
        bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
        canvas = cv2.resize(
            bgr,
            (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
            interpolation=cv2.INTER_AREA,
        )
        layout = classify_layout(row["rarity"], row["release_date"])
        variant = _variant(row)
        for kind in kinds:
            photo = _perturb(canvas, random.Random(rng.randint(0, 2**31 - 1)), kind)
            if kind == "rotate180":
                photo = cv2.rotate(photo, cv2.ROTATE_180)

            # Art descriptor: try both orientations, keep the better top score.
            art_orders: list[list[str]] = []
            art_high = False
            for candidate in (photo, cv2.rotate(photo, cv2.ROTATE_180)):
                try:
                    q = descriptor_bytes(crop_art(candidate, layout))
                except ValueError:
                    art_orders.append([])
                    continue
                qph = np.frombuffer(q[0], dtype=np.uint8)
                qdh = np.frombuffer(q[1], dtype=np.uint8)
                qc = np.frombuffer(q[2], dtype=np.uint8)
                hd = np.bitwise_count(np.bitwise_xor(art_ph, qph)).sum(axis=1)
                hd += np.bitwise_count(np.bitwise_xor(art_dh, qdh)).sum(axis=1)
                cd = np.abs(art_col.astype(np.int16) - qc).mean(axis=1) / 255
                scores = 1 - 0.70 * hd / 128 - 0.30 * cd
                order_idx = np.argsort(-scores)
                art_orders.append([art_ids[i] for i in order_idx[:5]])
                if len(order_idx) > 1 and scores[order_idx[0]] >= ART_CONFIG["artMinSimilarity"] and (
                    scores[order_idx[0]] - scores[order_idx[1]] >= ART_CONFIG["artMargin"]
                ):
                    art_high = True
            art_order = art_orders[0] if art_orders else []
            record("art", kind, variant, art_order, card_id, high=art_high)

            ok, encoded = cv2.imencode(".png", photo)
            fp = fingerprint_bytes(encoded.tobytes())
            qph = _bits(fp[0]); qdh = _bits(fp[1])
            dist = np.bitwise_count(np.bitwise_xor(legacy_ph, qph)).sum(axis=1)
            dist += np.bitwise_count(np.bitwise_xor(legacy_dh, qdh)).sum(axis=1)
            order_idx = np.argsort(dist)
            legacy_order = [legacy_ids[i] for i in order_idx[:5]]
            legacy_high = bool(
                len(order_idx) > 1
                and dist[order_idx[0]] <= 16
                and dist[order_idx[1]] - dist[order_idx[0]] >= 4
            )
            record("legacy", kind, variant, legacy_order, card_id, high=legacy_high)

    # Real SV079 screenshots: report rank of the true card in both systems.
    screenshots = sorted(Path("prompt").rglob("799*.jpg"))
    for shot in screenshots:
        image = cv2.imread(str(shot))
        if image is None:
            continue
        print(f"REAL {shot.name} (manual tight warp is in the fix report; screenshot-level rank omitted)")

    print("=== FINGERPRINT BENCHMARK ===")
    print(
        "NOTE rotate180 rows rotate the upright reference canvas; the app "
        "portrait-normalizes quads before matching, so they are not a "
        "measurement of upside-down physical cards."
    )
    print("system kind/variant n top1 top5 not_sure false_high")
    for (system, key), c in sorted(stats.items()):
        n = c["n"]
        print(
            f"{system} {key} n={n} top1={c['top1']/n:.3f} "
            f"top5={c['top5']/n:.3f} not_sure={c['not_sure']/n:.3f} "
            f"false_high={c['false_high']/n:.3f} correct={c['top1']} in_top5={c['top5']}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
