#!/usr/bin/env python3
"""Generate Python art descriptor fixtures for the Dart golden test."""

from __future__ import annotations

import json
import random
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


def _perturb(card: np.ndarray, seed: int) -> np.ndarray:
    rng = random.Random(seed)
    h, w = card.shape[:2]
    matrix = cv2.getRotationMatrix2D(
        (w / 2, h / 2),
        rng.uniform(-4, 4),
        rng.uniform(0.92, 1.0),
    )
    out = cv2.warpAffine(
        card,
        matrix,
        (w, h),
        flags=cv2.INTER_CUBIC,
        borderMode=cv2.BORDER_REFLECT_101,
    )
    out = np.clip(
        out.astype(np.float32) * rng.uniform(0.78, 1.22),
        0,
        255,
    ).astype(np.uint8)
    out = cv2.GaussianBlur(out, (0, 0), rng.uniform(0, 1.2))
    cx, cy = rng.randint(w // 4, 3 * w // 4), rng.randint(h // 4, 3 * h // 4)
    radius = int(np.sqrt(0.035 * w * h / np.pi))
    mask = np.zeros((h, w), dtype=np.uint8)
    cv2.circle(mask, (cx, cy), radius, 255, -1)
    alpha = (cv2.GaussianBlur(mask, (0, 0), radius / 3).astype(np.float32) / 255) * 0.7
    out = np.clip(
        out.astype(np.float32) * (1 - alpha[..., None])
        + 255 * alpha[..., None],
        0,
        255,
    ).astype(np.uint8)
    ok, encoded = cv2.imencode(
        ".jpg",
        out,
        [cv2.IMWRITE_JPEG_QUALITY, rng.randint(65, 91)],
    )
    if not ok:
        raise RuntimeError("JPEG encode failed")
    return cv2.imdecode(encoded, cv2.IMREAD_COLOR)


def main() -> None:
    images_dir = Path("tools/out/card_images")
    fixture_dir = Path("test/fixtures/art_goldens")
    fixture_dir.mkdir(parents=True, exist_ok=True)
    cards = [
        ("2011bw-1", 0),
        ("base1-1", 1),
        ("30th-129", 2),
    ]
    fixtures = []
    for index, (card_id, layout) in enumerate(cards):
        path = images_dir / f"{safe_image_stem(card_id)}.webp"
        with Image.open(path) as image:
            rgb = np.asarray(image.convert("RGB"))
        canvas = cv2.resize(
            cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR),
            (ART_CONFIG["artCanvasWidth"], ART_CONFIG["artCanvasHeight"]),
            interpolation=cv2.INTER_AREA,
        )
        reference_crop = crop_art(canvas, layout)
        photo = _perturb(canvas, 5000 + index)
        photo_crop = crop_art(photo, layout)
        cv2.imwrite(str(fixture_dir / f"{card_id}-ref.png"), reference_crop)
        cv2.imwrite(str(fixture_dir / f"{card_id}-photo.png"), photo_crop)
        rows = []
        for kind, crop in (("reference", reference_crop), ("photo", photo_crop)):
            phash, dhash, color = descriptor_bytes(crop)
            rows.append(
                {
                    "kind": kind,
                    "width": int(crop.shape[1]),
                    "height": int(crop.shape[0]),
                    "phash": phash.hex(),
                    "dhash": dhash.hex(),
                    "color": color.hex(),
                }
            )
        fixtures.append(
            {
                "cardId": card_id,
                "layout": layout,
                "samples": rows,
            }
        )
    output = {
        "config": ART_CONFIG,
        "fixtures": fixtures,
    }
    Path("test/fixtures/art_goldens.json").write_text(
        json.dumps(output, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    print(f"wrote {len(fixtures)} art golden fixtures")


if __name__ == "__main__":
    main()
