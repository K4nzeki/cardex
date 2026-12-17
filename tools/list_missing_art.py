#!/usr/bin/env python3
"""List catalog cards without an art descriptor and determine the reason."""

from __future__ import annotations

import sqlite3
from pathlib import Path

def main() -> None:
    catalog_conn = sqlite3.connect("assets/database/card_catalog.db")
    art_conn = sqlite3.connect("assets/database/card_art.db")
    
    catalog_cards = {r[0] for r in catalog_conn.execute("SELECT id FROM cards").fetchall()}
    art_cards = {r[0] for r in art_conn.execute("SELECT card_id FROM art").fetchall()}
    
    missing = catalog_cards - art_cards
    print(f"Total catalog cards: {len(catalog_cards)}")
    print(f"Total art rows: {len(art_cards)}")
    print(f"Missing art cards: {len(missing)}")

    images_dir = Path("tools/out/card_images")
    reasons = {"missing_download": 0, "bad_image": 0, "other": 0}
    
    for card_id in missing:
        from build_card_art import safe_image_stem
        stem = safe_image_stem(card_id)
        webp_path = images_dir / f"{stem}.webp"
        if not webp_path.exists():
            reasons["missing_download"] += 1
        else:
            try:
                size = webp_path.stat().st_size
                if size == 0:
                    reasons["bad_image"] += 1
                else:
                    reasons["other"] += 1
            except Exception:
                reasons["bad_image"] += 1

    print("Reasons breakdown:", reasons)

if __name__ == "__main__":
    main()
