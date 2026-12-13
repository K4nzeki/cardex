#!/usr/bin/env python3
"""One-time offline seed builder (plan §9).

Downloads the Pokémon TCG catalog metadata (PokemonTCG/pokemon-tcg-data
via the public pokemontcg.io CDN), converts images to ~320px WebP, and
emits the offline pack the app loads at first launch:

    cardex.db            SQLite + FTS5 (unicode61 remove_diacritics)
    images/<set>/<n>.webp  one compressed base image per card (~25 KB)

The app's `DatabaseService` reads `cardex.db` when present in the app
documents directory; the built-in 12-card seed covers first launch.

Usage:
    pip install requests pillow
    python3 tools/build_seed_db.py --sets sv3pt5,base1 --out ./seed_pack
"""
from __future__ import annotations

import argparse
import io
import json
import os
import sqlite3
import sys
import urllib.request

API = "https://api.pokemontcg.io/v2"

SCHEMA = """
CREATE TABLE IF NOT EXISTS cards (
  id TEXT PRIMARY KEY, clean_name TEXT NOT NULL, display_name TEXT NOT NULL,
  set_code TEXT NOT NULL, set_name TEXT NOT NULL, number TEXT NOT NULL,
  normalized_number TEXT NOT NULL, set_printed_total INTEGER,
  rarity TEXT, artist TEXT, release_date TEXT, image_path TEXT NOT NULL,
  has_normal INTEGER DEFAULT 0, has_holo INTEGER DEFAULT 0,
  has_reverse INTEGER DEFAULT 0, has_first_edition INTEGER DEFAULT 0,
  has_pokeball INTEGER DEFAULT 0, has_masterball INTEGER DEFAULT 0
);
CREATE VIRTUAL TABLE IF NOT EXISTS cards_fts USING fts5(
  card_id UNINDEXED, name, set_name, set_code, number, artist, rarity,
  tokenize = 'unicode61 remove_diacritics 2');
"""


def fetch_json(url: str) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "cardex-seed/1.0"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def norm_number(raw: str) -> str:
    digits = "".join(ch for ch in raw if ch.isdigit())
    return digits.lstrip("0") or "0"


def variants(card: dict) -> dict:
    """Map TCGplayer/printing flags to the app's has_* columns."""
    flags = (card.get("tcgplayer") or {}).get("images") or {}
    holo = 1 if card.get("rarity", "").lower().find("rare holo") >= 0 or flags else 0
    return {
        "has_normal": 0 if holo else 1,
        "has_holo": holo,
        "has_reverse": 1 if card.get("rarity", "").lower().find("common") >= 0 else 0,
        "has_first_edition": 0,
        "has_pokeball": 0,
        "has_masterball": 0,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--sets", default="base1,sv3pt5",
                    help="comma-separated set ids (default: base1,sv3pt5)")
    ap.add_argument("--out", default="seed_pack", help="output directory")
    ap.add_argument("--width", type=int, default=320)
    ap.add_argument("--quality", type=int, default=78)
    args = ap.parse_args()

    try:
        from PIL import Image  # type: ignore
    except ImportError:
        print("Install Pillow: pip install pillow", file=sys.stderr)
        return 1

    os.makedirs(os.path.join(args.out, "images"), exist_ok=True)
    db_path = os.path.join(args.out, "cardex.db")
    conn = sqlite3.connect(db_path)
    conn.executescript(SCHEMA)

    for set_id in [s.strip() for s in args.sets.split(",") if s.strip()]:
        print(f"== set {set_id}")
        page, total_pages = 1, 1
        while page <= total_pages:
            data = fetch_json(f"{API}/cards?q=set.id:{set_id}&page={page}&pageSize=250")
            total_pages = data.get("totalCount", 0) // 250 + 1
            for card in data.get("data", []):
                number = card.get("number", "")
                norm = norm_number(number)
                _, _, total = number.partition("/")
                v = variants(card)
                conn.execute(
                    "INSERT OR REPLACE INTO cards VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (card["id"], card["name"].lower(), card["name"],
                     set_id.upper(), card.get("set", {}).get("name", set_id),
                     number, norm, int(total) if total.isdigit() else None,
                     card.get("rarity", ""), card.get("artist", ""),
                     card.get("set", {}).get("releaseDate", ""),
                     f"images/{set_id}/{norm}.webp",
                     v["has_normal"], v["has_holo"], v["has_reverse"],
                     v["has_first_edition"], v["has_pokeball"], v["has_masterball"]))
                conn.execute(
                    "INSERT INTO cards_fts VALUES (?,?,?,?,?,?,?)",
                    (card["id"], card["name"], card.get("set", {}).get("name", ""),
                     set_id.upper(), number, card.get("artist", ""),
                     card.get("rarity", "")))
                # one base image -> all foil variants rendered client-side
                img_url = (card.get("images") or {}).get("small")
                if img_url:
                    try:
                        req = urllib.request.Request(img_url, headers={"User-Agent": "cardex-seed/1.0"})
                        with urllib.request.urlopen(req, timeout=30) as r:
                            raw = r.read()
                        im = Image.open(io.BytesIO(raw)).convert("RGB")
                        im.thumbnail((args.width, args.width * 2))
                        dest = os.path.join(args.out, "images", set_id, f"{norm}.webp")
                        os.makedirs(os.path.dirname(dest), exist_ok=True)
                        im.save(dest, "WEBP", quality=args.quality)
                    except Exception as e:  # noqa: BLE001 - keep going
                        print(f"  image failed {card['id']}: {e}", file=sys.stderr)
            page += 1
    conn.commit()
    conn.close()
    print(f"Done -> {db_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
