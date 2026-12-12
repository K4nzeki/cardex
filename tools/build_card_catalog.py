#!/usr/bin/env python3
"""Build the bundled offline Pokémon TCG card catalog.

Usage: python3 tools/build_card_catalog.py --output assets/database/card_catalog.db
Requires: python3 -m pip install numpy Pillow
The source is TCGdex's public API; only low-resolution artwork is downloaded for hashing.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import sqlite3
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageOps

API = "https://api.tcgdex.net/v2/en"
USER_AGENT = "Cardex-offline-catalog/1.0 (catalog builder)"


def fetch_json(url: str) -> Any:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def fetch_bytes(url: str) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read()


def image_url(base_url: str, size: str) -> str:
    base = base_url.removesuffix("/")
    for suffix in ("/low.webp", "/high.webp", "/low.jpg", "/high.jpg"):
        if base.endswith(suffix):
            base = base[: -len(suffix)]
            break
    return f"{base}/{size}.webp"


def card_fingerprint(image_data: bytes) -> tuple[bytes, bytes, bytes]:
    """Return 64-bit DCT pHash, 64-bit dHash, and 24-bin RGB histogram."""
    from io import BytesIO

    with Image.open(BytesIO(image_data)) as source:
        image = ImageOps.exif_transpose(source).convert("RGB")
        gray = np.asarray(image.resize((32, 32), Image.Resampling.LANCZOS).convert("L"), dtype=np.float64)
        coordinates = np.arange(32, dtype=np.float64)
        cosine = np.cos((2 * coordinates[None, :] + 1) * coordinates[:, None] * np.pi / 64)
        cosine[0, :] *= 1 / np.sqrt(2)
        cosine *= np.sqrt(2 / 32)
        dct = cosine @ gray @ cosine.T
        low = dct[:8, :8].flatten()[1:]
        median = float(np.median(low))
        phash = bytearray(8)
        for index, value in enumerate(low):
            if value > median:
                phash[index // 8] |= 1 << (7 - index % 8)

        gray_pixels = np.asarray(image.convert("L"), dtype=np.uint8)
        sample_x = np.minimum(((np.arange(9) + 0.5) * image.width / 9).astype(int), image.width - 1)
        sample_y = np.minimum(((np.arange(8) + 0.5) * image.height / 8).astype(int), image.height - 1)
        small = gray_pixels[np.ix_(sample_y, sample_x)]
        diff = small[:, 1:] > small[:, :-1]
        dhash = 0
        for value in diff.flatten():
            dhash = (dhash << 1) | int(value)

        pixels = np.asarray(image, dtype=np.uint8)
        sample_x = np.minimum(((np.arange(64) + 0.5) * image.width / 64).astype(int), image.width - 1)
        sample_y = np.minimum(((np.arange(64) + 0.5) * image.height / 64).astype(int), image.height - 1)
        pixels = pixels[np.ix_(sample_y, sample_x)]
        histogram = bytearray()
        for channel in range(3):
            bins = np.bincount((pixels[:, :, channel].flatten() >> 5), minlength=8)
            histogram.extend(np.floor(bins * (255 / bins.sum()) + 0.5).astype(np.uint8).tobytes())

    return bytes(phash), dhash.to_bytes(8, "big"), bytes(histogram)


def fetch_card(summary: dict[str, Any]) -> tuple[dict[str, Any], bytes | None, bytes | None, bytes | None]:
    card_id = str(summary["id"])
    detail_url = f"{API}/cards/{urllib.parse.quote(card_id, safe='-')}"
    last_error: Exception | None = None
    for attempt in range(4):
        try:
            detail = fetch_json(detail_url)
            artwork = detail.get("image") or summary.get("image")
            local_id = str(detail.get("localId", summary.get("localId", "")))
            category_raw = str(detail.get("category") or "Pokemon")
            if "trainer" in category_raw.lower():
                category = "Trainer"
            elif "energy" in category_raw.lower():
                category = "Energy"
            else:
                category = "Pokemon"

            sub_types = detail.get("subtypes") or detail.get("subTypes")
            sub_types_json = json.dumps(sub_types) if isinstance(sub_types, list) else None

            raw_hp = detail.get("hp")
            hp = int(raw_hp) if raw_hp is not None and str(raw_hp).isdigit() else None

            set_obj = detail.get("set") or {}
            expansion_id = str(set_obj.get("id") or "")
            illustrator = detail.get("illustrator") or None

            row = {
                "id": card_id,
                "name": detail["name"],
                "name_key": normalize(detail["name"]),
                "set_name": set_obj.get("name", ""),
                "local_id": local_id,
                "local_id_key": normalize_number(local_id),
                "rarity": detail.get("rarity") or "",
                "variants": json.dumps(
                    {name: enabled for name, enabled in (detail.get("variants") or {}).items() if enabled},
                    separators=(",", ":"),
                ),
                "image_url": image_url(artwork, "high") if artwork else "",
                "category": category,
                "sub_types": sub_types_json,
                "hp": hp,
                "expansion_id": expansion_id,
                "illustrator": illustrator,
            }
            if not artwork:
                # TCGdex subset CDN fallback (e.g. swsh4.5sv-SV107 artwork is at swsh4.5/SV107)
                match = re.match(r"^([a-z]+[0-9]+(?:\.[0-9]+)?)[a-z]+-([A-Z]+[0-9]+)$", card_id)
                if match:
                    parent_set = match.group(1)
                    fallback_base = f"https://assets.tcgdex.net/en/{parent_set.split('.')[0]}/{parent_set}/{match.group(2)}"
                    try:
                        artwork_bytes = fetch_bytes(f"{fallback_base}/low.webp")
                    except Exception:
                        try:
                            artwork_bytes = fetch_bytes(f"{fallback_base}/high.webp")
                        except Exception:
                            return row, None, None, None
                    row["image_url"] = f"{fallback_base}/high.webp"
                    phash, dhash, histogram = card_fingerprint(artwork_bytes)
                    return row, phash, dhash, histogram
                return row, None, None, None
            try:
                artwork_bytes = fetch_bytes(image_url(artwork, "low"))
            except urllib.error.HTTPError as error:
                if error.code != 404:
                    raise
                try:
                    artwork_bytes = fetch_bytes(image_url(artwork, "high"))
                except urllib.error.HTTPError as high_error:
                    if high_error.code == 404:
                        return row, None, None, None
                    raise
            phash, dhash, histogram = card_fingerprint(artwork_bytes)
            return row, phash, dhash, histogram
        except (urllib.error.URLError, TimeoutError, OSError, ValueError, KeyError) as error:
            last_error = error
            if attempt < 3:
                time.sleep(0.25 * (2**attempt))
    raise RuntimeError(f"Unable to process {card_id}: {last_error}")


def normalize(value: str) -> str:
    key = "".join(
        character.lower()
        for character in value
        if (character.isascii() and character.isalnum()) or "\u00c0" <= character <= "\u00ff"
    )
    return key.replace("0", "o").replace("1", "i")


def normalize_number(value: str) -> str:
    left = "".join(character for character in value.upper().split("/")[0] if character.isalnum())
    match = re.match(r"^([A-Z]*)0*([0-9]+[A-Z]?)$", left)
    return (match.group(1) + match.group(2) if match else left).lower()


def create_schema(connection: sqlite3.Connection) -> None:
    connection.executescript(
        """
        PRAGMA page_size=4096;
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        PRAGMA temp_store=MEMORY;
        CREATE TABLE expansions (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            series TEXT,
            release_date TEXT,
            card_count_official INTEGER,
            symbol_url TEXT,
            logo_url TEXT
        );
        CREATE TABLE cards (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          name_key TEXT NOT NULL,
          set_name TEXT NOT NULL,
          local_id TEXT NOT NULL,
          local_id_key TEXT NOT NULL,
          rarity TEXT NOT NULL,
          variants TEXT NOT NULL,
          image_url TEXT NOT NULL,
          category TEXT NOT NULL DEFAULT 'Pokemon',
          sub_types TEXT,
          hp INTEGER,
          expansion_id TEXT NOT NULL REFERENCES expansions(id),
          illustrator TEXT,
          phash BLOB CHECK(phash IS NULL OR length(phash) = 8),
          dhash BLOB CHECK(dhash IS NULL OR length(dhash) = 8),
          histogram BLOB CHECK(histogram IS NULL OR length(histogram) = 24)
        );
        CREATE INDEX cards_name_key ON cards(name_key);
        CREATE INDEX cards_local_id_key ON cards(local_id_key);
        CREATE INDEX idx_cards_category ON cards(category);
        CREATE INDEX idx_cards_rarity ON cards(rarity);
        CREATE INDEX idx_cards_expansion ON cards(expansion_id);
        CREATE INDEX idx_cards_illustrator ON cards(illustrator);
        CREATE INDEX idx_cards_hp ON cards(hp);
        CREATE TABLE card_ngrams (
          card_id TEXT NOT NULL REFERENCES cards(id),
          gram TEXT NOT NULL,
          PRIMARY KEY(card_id, gram)
        ) WITHOUT ROWID;
        CREATE INDEX card_ngrams_gram ON card_ngrams(gram);
        """
    )


def add_ngrams(connection: sqlite3.Connection, card_id: str, name_key: str) -> None:
    grams = {name_key[i : i + 3] for i in range(len(name_key) - 2)}
    if not grams and name_key:
        grams.add(name_key)
    connection.executemany(
        "INSERT INTO card_ngrams(card_id, gram) VALUES (?, ?)",
        ((card_id, gram) for gram in grams),
    )


def build(output: Path, workers: int, expected_count: int | None) -> int:
    sets_data = fetch_json(f"{API}/sets")
    summaries = fetch_json(f"{API}/cards")
    if not isinstance(summaries, list) or not summaries:
        raise RuntimeError("TCGdex returned an empty or invalid card list")
    if expected_count is not None and len(summaries) != expected_count:
        raise RuntimeError(f"Expected {expected_count} cards, TCGdex currently lists {len(summaries)}")

    output.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary_name = tempfile.mkstemp(prefix="card-catalog-", suffix=".db", dir=output.parent)
    os.close(fd)
    temporary = Path(temporary_name)
    completed = 0
    indexed = 0
    missing_artwork = 0
    failures: list[str] = []
    connection: sqlite3.Connection | None = None
    try:
        connection = sqlite3.connect(temporary)
        create_schema(connection)

        # Insert expansions
        insert_set = """INSERT INTO expansions
          (id, name, series, release_date, card_count_official, symbol_url, logo_url)
          VALUES (?, ?, ?, ?, ?, ?, ?)"""
        for s in sets_data:
            connection.execute(
                insert_set,
                (s["id"], s["name"], s.get("series"), s.get("releaseDate"), s.get("cardCount", {}).get("official"), s.get("symbol"), s.get("logo"))
            )
        connection.commit()

        insert = """INSERT INTO cards
          (id, name, name_key, set_name, local_id, local_id_key, rarity, variants, image_url, category, sub_types, hp, expansion_id, illustrator, phash, dhash, histogram)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"""
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
            futures = [pool.submit(fetch_card, summary) for summary in summaries]
            for future in concurrent.futures.as_completed(futures):
                completed += 1
                try:
                    row, phash, dhash, histogram = future.result()
                except Exception as error:
                    failures.append(str(error))
                else:
                    if phash is None:
                        missing_artwork += 1
                    connection.execute(
                        insert,
                        (row["id"], row["name"], row["name_key"], row["set_name"], row["local_id"],
                         row["local_id_key"], row["rarity"], row["variants"], row["image_url"],
                         row["category"], row["sub_types"], row["hp"], row["expansion_id"], row["illustrator"],
                         phash, dhash, histogram),
                    )
                    add_ngrams(connection, row["id"], row["name_key"])
                    indexed += 1
                if completed % 250 == 0 or completed == len(summaries):
                    connection.commit()
                    print(f"Processed {completed}/{len(summaries)} cards ({indexed} indexed)", file=sys.stderr, flush=True)
        if failures:
            examples = "; ".join(failures[:5])
            raise RuntimeError(f"Failed to index {len(failures)} cards; first errors: {examples}")
        connection.execute("PRAGMA optimize")
        connection.commit()
        connection.close()
        connection = None
        os.replace(temporary, output)
        version_file = output.with_suffix(".version")
        temporary_version = version_file.with_suffix(".version.tmp")
        temporary_version.write_text(str(time.time_ns()), encoding="ascii")
        os.replace(temporary_version, version_file)
    except BaseException:
        if connection is not None:
            connection.close()
        temporary.unlink(missing_ok=True)
        raise

    size_mb = output.stat().st_size / (1024 * 1024)
    print(f"Built {indexed} cards: {output} ({size_mb:.1f} MiB)")
    if missing_artwork:
        print(f"Warning: {missing_artwork} cards have no source artwork; their visual hashes are NULL", file=sys.stderr)
    return indexed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("assets/database/card_catalog.db"))
    parser.add_argument("--workers", type=int, default=8, help="Concurrent TCGdex requests (default: 8)")
    parser.add_argument("--expected-count", type=int, help="Fail if the source catalog count differs")
    arguments = parser.parse_args()
    if arguments.workers < 1 or arguments.workers > 32:
        parser.error("--workers must be between 1 and 32")
    build(arguments.output, arguments.workers, arguments.expected_count)


if __name__ == "__main__":
    main()
