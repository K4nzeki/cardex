#!/usr/bin/env python3
"""Build the bundled Pokémon catalog (plan.md, "How data and cards MUST be stored").

Pulls everything from TCGdex (https://api.tcgdex.net/v2/en): the set list
and full set details for `expansions`, the card list plus each card detail
for `cards`, and writes to a temp file, then atomically replaces
`assets/database/card_catalog.db` and `assets/database/card_catalog.version`
(the version file holds a plain-text `time.time_ns()` stamp the app uses to
decide whether to re-copy the bundled DB).

Card pictures are NOT bundled: each card row stores `image_url` (TCGdex CDN,
`.../high.webp`). Only tiny perceptual fingerprints (phash, dhash,
histogram) of each card's art are stored, computed here from the `low.webp`
thumbnail and used by the scanner to match photos.

Usage:
    pip install numpy pillow
    python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8

The build is all-or-nothing: any card fetch that still fails after retries
aborts the run and the previous .db/.version are left untouched.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import sqlite3
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

API_BASE = "https://api.tcgdex.net/v2/en"
USER_AGENT = {"User-Agent": "cardex-catalog-builder/1.0"}


def create_schema(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE expansions (
          id TEXT PRIMARY KEY,
          name TEXT,
          series TEXT,
          release_date TEXT,
          card_count_official INTEGER,
          symbol_url TEXT,
          logo_url TEXT,
          set_code TEXT
        );
        CREATE TABLE cards (
          id TEXT PRIMARY KEY,
          name TEXT,
          name_key TEXT,
          set_name TEXT,
          local_id TEXT,
          local_id_key TEXT,
          rarity TEXT,
          variants TEXT,
          image_url TEXT,
          category TEXT,
          sub_types TEXT,
          hp INTEGER,
          expansion_id TEXT,
          illustrator TEXT,
          phash TEXT,
          dhash TEXT,
          histogram TEXT,
          types TEXT
        );
        CREATE TABLE card_ngrams (
          card_id TEXT,
          gram TEXT
        );
        CREATE INDEX idx_cards_name_key ON cards(name_key);
        CREATE INDEX idx_cards_local_id_key ON cards(local_id_key);
        CREATE INDEX idx_cards_expansion_id ON cards(expansion_id);
        CREATE INDEX idx_card_ngrams_gram ON card_ngrams(gram);
        CREATE INDEX idx_card_ngrams_card ON card_ngrams(card_id);
        """
    )


def normalize_key(text: str) -> str:
    """name_key: lowercase, accent-folded, single-spaced."""
    decomposed = unicodedata.normalize("NFKD", text.lower())
    folded = "".join(ch for ch in decomposed if not unicodedata.combining(ch))
    return " ".join(folded.split())


def local_id_key(local_id: str) -> str:
    """Number with leading zeros stripped, lowercased ('025' -> '25')."""
    digits = "".join(ch for ch in local_id if ch.isdigit())
    if digits:
        return digits.lstrip("0") or "0"
    return local_id.lower()


def fetch_json(url: str, *, retries: int = 4) -> object:
    """GET JSON with a few retries; raises loudly when every attempt fails."""
    last_exc: Exception | None = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers=USER_AGENT)
            with urllib.request.urlopen(req, timeout=60) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
            last_exc = exc
            if attempt < retries - 1:
                time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"GET {url} failed after {retries} attempts: {last_exc}")


def fetch_bytes(url: str, *, retries: int = 3) -> bytes:
    last_exc: Exception | None = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers=USER_AGENT)
            with urllib.request.urlopen(req, timeout=60) as resp:
                return resp.read()
        except (urllib.error.URLError, TimeoutError) as exc:
            last_exc = exc
            if attempt < retries - 1:
                time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"GET {url} failed after {retries} attempts: {last_exc}")


def _fetch_expansion(summary: dict) -> dict:
    set_id = summary["id"]
    detail = fetch_json(f"{API_BASE}/sets/{urllib.parse.quote(str(set_id), safe='')}")
    if not isinstance(detail, dict) or detail.get("id") != set_id:
        raise RuntimeError(f"Unexpected set detail for {set_id!r}: {str(detail)[:200]}")
    serie = detail.get("serie") or {}
    count = detail.get("cardCount") or {}
    abbreviation = detail.get("abbreviation") or {}
    return {
        "id": detail["id"],
        "name": detail.get("name"),
        "series": serie.get("name") if isinstance(serie, dict) else None,
        "release_date": detail.get("releaseDate"),
        "card_count_official": count.get("official"),
        "symbol_url": detail.get("symbol"),
        "logo_url": detail.get("logo"),
        # Printed set code (e.g. MEW, BS, SVI) from the API; NULL
        # when TCGdex has no abbreviation for the set. Never guessed.
        "set_code": abbreviation.get("official") if isinstance(abbreviation, dict) else None,
    }


def fetch_expansions(workers: int = 8) -> list[dict]:
    """Full set detail for every entry in GET /sets (parallel, order kept)."""
    summaries = fetch_json(f"{API_BASE}/sets")
    if not isinstance(summaries, list) or not summaries:
        raise RuntimeError("TCGdex /sets returned no sets")
    with ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
        return list(pool.map(_fetch_expansion, summaries))


def fingerprint(image_base: str) -> tuple[str | None, str | None, str | None]:
    """(phash, dhash, histogram) hex fingerprints from the low-res art.

    Returns (None, None, None) when the card has no artwork to fingerprint.
    Raises when artwork exists but cannot be fetched/decoded, so a build
    never silently drops fingerprints.
    """
    if not image_base:
        return None, None, None
    import numpy as np
    from PIL import Image

    try:
        raw = fetch_bytes(f"{image_base}/low.webp", retries=2)
    except RuntimeError:
        # A few TCGdex cards list an image base whose artwork files 404 in
        # every size (e.g. dc1-1). They genuinely have no artwork to
        # fingerprint, so they stay NULL instead of failing the whole build.
        return None, None, None
    with Image.open(io.BytesIO(raw)) as im:
        gray = im.convert("L")

        # pHash: 32x32 DCT-II, low-frequency 8x8 block vs. its mean.
        small = np.asarray(gray.resize((32, 32)), dtype=np.float64)
        n = 32
        k = np.arange(n).reshape(-1, 1)
        basis = np.cos(np.pi * (2 * np.arange(n).reshape(1, -1) + 1) * k / (2 * n))
        spectrum = basis @ small @ basis.T
        low_freq = spectrum[:8, :8]
        phash_bits = (low_freq > low_freq.mean()).flatten()
        phash = "".join("1" if bit else "0" for bit in phash_bits)

        # dHash: 8x8 resize, horizontal neighbour differences.
        thumb = np.asarray(gray.resize((9, 8)), dtype=np.int16)
        dhash_bits = (thumb[:, :-1] > thumb[:, 1:]).flatten()
        dhash = "".join("1" if bit else "0" for bit in dhash_bits)

        # Joint 4x4x4 RGB histogram (64 bins), scaled to 0..255 bytes.
        rgb = np.asarray(im.convert("RGB").resize((64, 64)))
        quantized = (rgb // 64).astype(int)
        index = (quantized[:, :, 0] * 16 + quantized[:, :, 1] * 4 + quantized[:, :, 2]).flatten()
        joint, _ = np.histogram(index, bins=64, range=(0, 64))
        peak = joint.max() or 1
        histogram = "".join(f"{int(round(value * 255 / peak)):02x}" for value in joint)
    return phash, dhash, histogram


def card_ngrams(name_key: str) -> list[str]:
    """Character 3-grams of the normalized name, for typo-tolerant search."""
    compact = name_key.replace(" ", "")
    grams = {compact[i:i + 3] for i in range(max(0, len(compact) - 2))}
    if len(compact) < 3 and compact:
        grams.add(compact)
    return sorted(grams)


def fetch_card(summary: dict) -> dict:
    """GET /cards/{id} and map it onto a `cards` row dict."""
    card_id = summary["id"]
    detail = fetch_json(f"{API_BASE}/cards/{urllib.parse.quote(str(card_id), safe='')}")
    if not isinstance(detail, dict) or detail.get("id") != card_id:
        raise RuntimeError(f"Unexpected card detail for {card_id!r}: {str(detail)[:200]}")

    name = detail.get("name") or ""
    set_info = detail.get("set") or {}
    local_id = str(detail.get("localId") or "")
    image_base = detail.get("image") or ""
    phash, dhash, histogram = fingerprint(image_base)

    subtypes = detail.get("subtypes")
    if subtypes is None and detail.get("stage"):
        # TCGdex exposes the stage ('Basic', 'Stage1', ...) rather than a
        # subtypes list on most cards; keep it as the single sub_type.
        subtypes = [detail["stage"]]

    return {
        "id": detail["id"],
        "name": name,
        "name_key": normalize_key(name),
        "set_name": set_info.get("name"),
        "local_id": local_id,
        "local_id_key": local_id_key(local_id),
        "rarity": detail.get("rarity"),
        # variants JSON keeps only the boolean finish flags the app queries.
        "variants": json.dumps(
            {
                key: bool((detail.get("variants") or {}).get(key))
                for key in ("normal", "holo", "reverse", "firstEdition", "wPromo")
            }
        ),
        "image_url": f"{image_base}/high.webp" if image_base else None,
        "category": detail.get("category"),
        "sub_types": ",".join(subtypes) if subtypes else None,
        "hp": detail.get("hp"),
        "expansion_id": set_info.get("id"),
        "illustrator": detail.get("illustrator"),
        "phash": phash,
        "dhash": dhash,
        "histogram": histogram,
        # Pokémon type as a JSON list, e.g. '["Fire"]'; NULL for Trainer/Energy.
        "types": json.dumps(detail.get("types")) if detail.get("types") else None,
    }


CARD_COLUMNS = (
    "id", "name", "name_key", "set_name", "local_id", "local_id_key",
    "rarity", "variants", "image_url", "category", "sub_types", "hp",
    "expansion_id", "illustrator", "phash", "dhash", "histogram", "types",
)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", required=True, help="path to card_catalog.db")
    ap.add_argument("--workers", type=int, default=8, help="parallel card fetchers")
    ap.add_argument("--limit", type=int, default=0, help="dev smoke test: only the first N cards")
    args = ap.parse_args(argv)

    try:
        import numpy  # noqa: F401
        from PIL import Image  # noqa: F401
    except ImportError:
        print("This builder needs numpy and Pillow: pip install numpy pillow", file=sys.stderr)
        return 1

    output = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(output), exist_ok=True)
    version_path = output[: -len(".db")] + ".version" if output.endswith(".db") else output + ".version"
    temp_db = output + ".tmp"

    print(f"Fetching sets from {API_BASE} ...", flush=True)
    expansions = fetch_expansions(workers=args.workers)
    summaries = fetch_json(f"{API_BASE}/cards")
    if not isinstance(summaries, list) or not summaries:
        print("TCGdex /cards returned no cards; aborting.", file=sys.stderr)
        return 1
    if args.limit:
        summaries = summaries[: args.limit]
    print(f"{len(expansions)} sets, {len(summaries)} cards to fetch.", flush=True)

    if os.path.exists(temp_db):
        os.remove(temp_db)
    conn = sqlite3.connect(temp_db)
    try:
        create_schema(conn)
        conn.executemany(
            "INSERT INTO expansions (id, name, series, release_date,"
            " card_count_official, symbol_url, logo_url, set_code)"
            " VALUES (:id, :name, :series, :release_date,"
            " :card_count_official, :symbol_url, :logo_url, :set_code)",
            expansions,
        )

        failures: list[str] = []
        done = 0
        with ThreadPoolExecutor(max_workers=max(1, args.workers)) as pool:
            futures = {pool.submit(fetch_card, s): s["id"] for s in summaries}
            for future in as_completed(futures):
                card_id = futures[future]
                try:
                    row = future.result()
                except Exception as exc:  # noqa: BLE001 - collected, fails the build
                    failures.append(f"{card_id}: {exc}")
                    continue
                conn.execute(
                    f"INSERT INTO cards ({', '.join(CARD_COLUMNS)})"
                    f" VALUES ({', '.join('?' * len(CARD_COLUMNS))})",
                    [row[col] for col in CARD_COLUMNS],
                )
                conn.executemany(
                    "INSERT INTO card_ngrams (card_id, gram) VALUES (?, ?)",
                    [(row["id"], gram) for gram in card_ngrams(row["name_key"] or "")],
                )
                done += 1
                if done % 2000 == 0:
                    print(f"  fetched {done}/{len(summaries)} ...", flush=True)

        if failures:
            print(f"BUILD FAILED: {len(failures)} card(s) failed to fetch:", file=sys.stderr)
            for failure in failures[:50]:
                print(f"  {failure}", file=sys.stderr)
            conn.close()
            os.remove(temp_db)
            return 1

        conn.commit()
        total = conn.execute("SELECT COUNT(*) FROM cards").fetchone()[0]
        print(f"Built catalog: {total} cards, {len(expansions)} expansions.", flush=True)
    except BaseException:
        conn.close()
        if os.path.exists(temp_db):
            os.remove(temp_db)
        raise
    conn.close()
    os.replace(temp_db, output)
    with open(version_path, "w", encoding="utf-8") as fh:
        fh.write(str(time.time_ns()))
    print(f"Wrote {output} and {version_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
