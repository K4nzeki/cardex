#!/usr/bin/env python3
"""Build the bundled Pokémon catalog (plan.md, "How data and cards MUST be stored").

Pulls everything from TCGdex (https://api.tcgdex.net/v2/en): the set list
and full set details for `expansions`, the card list plus each card detail
for `cards`, and writes to a temp file, then atomically replaces
`assets/database/card_catalog.db` and `assets/database/card_catalog.version`
(the version file holds a plain-text `time.time_ns()` stamp the app uses to
decide whether to re-copy the bundled DB).

Card pictures are NOT bundled in the app. Each card's image is downloaded
once by this builder into `--images-dir` (default `tools/out/card_images/`)
for the owner to upload to their own storage; the DB stores `image_url`
pointing at that storage (`<image-base-url>/<card id>.webp`, or the shared
`placeholder.webp`) plus `image_source` (`tcgdex`/`pokemontcg`/`placeholder`).
Image fallback chain, in order: (1) TCGdex `high.webp`, (2) pokemon-tcg-data
`images.large` then `images.small` (matched on set + card number, never on
card ID), (3) a generated placeholder. Tiny perceptual fingerprints
(phash, dhash, histogram) are still stored, computed from the `low.webp`
thumbnail for TCGdex cards and from the downloaded bytes for fallback cards.

Usage:
    pip install numpy pillow
    python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8 --image-base-url https://my-bucket.example.com/cards --images-dir tools/out/card_images

The build is all-or-nothing: any card fetch that still fails after retries
aborts the run and the previous .db/.version are left untouched.
"""
from __future__ import annotations

import argparse
import difflib
import io
import json
import os
import re
import sqlite3
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

API_BASE = "https://api.tcgdex.net/v2/en"
USER_AGENT = {"User-Agent": "cardex-catalog-builder/1.0"}

# --- pokemon-tcg-data fallback (image-only) -------------------------------
# Confirmed shape in the cloned repo (JOB 0): sets/en.json is a list of sets
# with id, name, series, printedTotal, total, ptcgoCode, releaseDate
# ('YYYY/MM/DD'), images; cards/en/<setId>.json is a list of cards with id,
# name, number, images.small, images.large (plus heavy card detail we ignore).
# Hand-written set matches, applied last in match_sets(): tcgdex set id ->
# ordered pokemon-tcg-data set ids. Starts empty; JOB 3 adds obvious ones.
SET_OVERRIDES: dict[str, list[str]] = {
    # JOB 3 (one pass): TCGdex prints 'TR' but pokemon-tcg-data uses 'TRR';
    # without this, rule (a) wrongly matched ex7 (Team Rocket Returns) to
    # base5 (Team Rocket, code 'RO' on the ptcg side is base5's own id).
    # Overrides are checked LAST in match_sets(), so this also covers the
    # name+year rule that the code match pre-empted. Spot-checked: ex7-1
    # Azumarill, ex7-2 Dark Ampharos, ex7-3 Dark Crobat all match ex7 #1-3.
    "ex7": ["ex7"],    # Same one-look pattern: TCGdex 'UND'/'TRI' vs ptcg 'UD'/'TM', same
    # name+year but rule (a) found nothing so (b) should have matched...
    # it cannot because ptcg names carry an 'HS—' prefix. Spot-checked:
    # hgss4 #1 Aggron, #2 Altaria, #3 Celebi = ptcg hgss4 #1-3.
    "hgss4": ["hgss4"],
    "hgss3": ["hgss3"],}


def number_key(raw: str) -> str:
    """Card-number key for cross-source matching: lowercase, spaces removed,
    leading zeros stripped from the FIRST run of digits only.

    '025'->'25', 'SV110'->'sv110', 'TG01'->'tg1', 'A'->'a', '?'->'?'.
    Unlike local_id_key() this keeps letters, so SV110 never becomes 110.
    """
    text = (raw or "").strip().lower().replace(" ", "")
    m = re.search(r"\d+", text)
    if not m:
        return text
    digits = m.group(0).lstrip("0") or "0"
    return text[: m.start()] + digits + text[m.end():]


def load_fallback_index(repo_dir: str) -> tuple[dict[tuple[str, str], dict], list[dict], int]:
    """Load pokemon-tcg-data sets + card index {(set_id, number_key): card}.

    Returns (index, sets, ambiguous_count). Two cards in the same set with
    the same number_key are BOTH dropped and counted as ambiguous.
    """
    sets_path = os.path.join(repo_dir, "sets", "en.json")
    cards_dir = os.path.join(repo_dir, "cards", "en")
    with open(sets_path, encoding="utf-8") as fh:
        sets = json.load(fh)
    if not isinstance(sets, list):
        raise RuntimeError(f"Unexpected fallback sets payload in {sets_path}")
    index: dict[tuple[str, str], dict] = {}
    ambiguous_keys: set[tuple[str, str]] = set()
    for s in sets:
        set_id = str(s.get("id") or "")
        if not set_id:
            continue
        path = os.path.join(cards_dir, f"{set_id}.json")
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as fh:
            cards = json.load(fh)
        if not isinstance(cards, list):
            continue
        seen: dict[str, dict] = {}
        for card in cards:
            key = number_key(str(card.get("number") or ""))
            if key in seen:
                ambiguous_keys.add((set_id, key))
                continue
            seen[key] = card
        for key, card in seen.items():
            if (set_id, key) not in ambiguous_keys:
                index[(set_id, key)] = card
    # A key flagged ambiguous late (second occurrence after insertion) must go.
    for k in ambiguous_keys:
        index.pop(k, None)
    return index, sets, len(ambiguous_keys)


def _release_year(value) -> str | None:
    text = str(value or "")[:4]
    return text if len(text) == 4 and text.isdigit() else None


def match_sets(tcgdex_expansions, ptcg_sets) -> dict[str, list[str]]:
    """Map each TCGdex expansion id -> [pokemon-tcg-data set ids], in order.

    Per TCGdex set, first hit wins: explicit SET_OVERRIDES (hand-verified;
    must be able to beat a wrong code collision such as TCGdex 'TR' vs
    pokemon-tcg-data 'TRR'), then (a) set_code == ptcgoCode (case-insensitive,
    both non-empty) -> all ptcg sets with that code; (b) same normalized name
    + same release year; (c) same normalized name if exactly one ptcg set has
    it. Unmatched TCGdex sets are absent from the result.
    """
    by_code: dict[str, list[str]] = {}
    by_name: dict[str, list[dict]] = {}
    for s in ptcg_sets:
        code = str(s.get("ptcgoCode") or "").strip().lower()
        if code:
            by_code.setdefault(code, []).append(str(s.get("id") or ""))
        by_name.setdefault(normalize_key(str(s.get("name") or "")), []).append(s)

    result: dict[str, list[str]] = {}
    for exp in tcgdex_expansions:
        exp_id = str(exp.get("id") or "")
        if not exp_id:
            continue
        # Hand-written overrides win over every automatic rule.
        if exp_id in SET_OVERRIDES and SET_OVERRIDES[exp_id]:
            result[exp_id] = list(SET_OVERRIDES[exp_id])
            continue
        # (a) printed code
        code = str(exp.get("set_code") or "").strip().lower()
        if code and code in by_code:
            hits = [h for h in by_code[code] if h]
            if hits:
                result[exp_id] = hits
                continue
        name_key = normalize_key(str(exp.get("name") or ""))
        same_name = by_name.get(name_key, [])
        # (b) name + release year
        year = _release_year(exp.get("release_date"))
        if year and same_name:
            hits = [
                str(s.get("id") or "")
                for s in same_name
                if _release_year(s.get("releaseDate")) == year
            ]
            hits = [h for h in hits if h]
            if hits:
                result[exp_id] = hits
                continue
        # (c) unique name only
        unique_ids = [str(s.get("id") or "") for s in same_name]
        unique_ids = [h for h in unique_ids if h]
        if len(unique_ids) == 1:
            result[exp_id] = unique_ids
            continue
    return result


def names_similar(a: str, b: str) -> bool:
    ka, kb = normalize_key(a or ""), normalize_key(b or "")
    if not ka or not kb:
        return False
    if ka == kb or ka in kb or kb in ka:
        return True
    return difflib.SequenceMatcher(None, ka, kb).ratio() >= 0.6


def find_fallback_card(expansion_id, local_id, name, set_map, index,
                       stats: dict | None = None):
    """pokemon-tcg-data card for (set, number), name-checked, or None.

    Tries each mapped set in order. A number hit whose name disagrees is
    rejected (counted as name_mismatch in stats) rather than returned:
    wrong art is worse than a placeholder.
    """
    key = number_key(str(local_id or ""))
    for ptcg_set_id in set_map.get(expansion_id or "", []):
        card = index.get((ptcg_set_id, key))
        if card is None:
            continue
        if names_similar(str(name or ""), str(card.get("name") or "")):
            return card
        if stats is not None:
            stats["name_mismatch"] = stats.get("name_mismatch", 0) + 1
        return None
    return None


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
          types TEXT,
          image_source TEXT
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


def fingerprint_bytes(raw: bytes) -> tuple[str, str, str]:
    """(phash, dhash, histogram) hex fingerprints from raw image bytes."""
    import numpy as np
    from PIL import Image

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


def fingerprint(image_base: str) -> tuple[str | None, str | None, str | None]:
    """Legacy (phash, dhash, histogram) from the TCGdex low.webp thumbnail.

    Kept for cards whose image was reused from a previous run (no fresh
    download to hash); returns (None, None, None) when there is no artwork.
    """
    if not image_base:
        return None, None, None
    try:
        raw = fetch_bytes(f"{image_base}/low.webp", retries=2)
    except RuntimeError:
        # A few TCGdex cards list an image base whose artwork files 404 in
        # every size (e.g. dc1-1). They genuinely have no artwork to
        # fingerprint, so they stay NULL instead of failing the whole build.
        return None, None, None
    return fingerprint_bytes(raw)


_SAFE_ID = re.compile(r"[^A-Za-z0-9._-]")


def safe_image_stem(card_id: str) -> str:
    """Catalog id -> file stem: unsafe chars become '_'."""
    return _SAFE_ID.sub("_", str(card_id or ""))


def _image_ok(raw: bytes, *, min_width: int) -> bool:
    from PIL import Image

    try:
        with Image.open(io.BytesIO(raw)) as im:
            im.verify()
        with Image.open(io.BytesIO(raw)) as im:
            return im.width >= min_width
    except Exception:  # noqa: BLE001 - bad bytes just fall through the chain
        return False


def _valid_existing(path: str) -> bytes | None:
    """Bytes of an existing image file that Pillow can open, else None."""
    from PIL import Image

    try:
        with Image.open(path) as im:
            im.verify()
    except Exception:  # noqa: BLE001
        return None
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError:
        return None


def make_placeholder(path: str) -> None:
    """Write the shared 734x1024 'No image' placeholder (grey rounded card)."""
    from PIL import Image, ImageDraw

    img = Image.new("RGB", (734, 1024), (220, 220, 220))
    draw = ImageDraw.Draw(img)
    box = [20, 20, 714, 1004]
    draw.rounded_rectangle(box, radius=36, fill=(180, 180, 180), outline=(130, 130, 130), width=6)
    try:
        draw.text((367, 512), "No image", fill=(90, 90, 90), anchor="mm")
    except Exception:  # noqa: BLE001 - text is decorative; shape matters
        pass
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    img.save(path, format="WebP", quality=90)


def _load_sources(path: str) -> dict[str, dict]:
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def _save_sources(path: str, sources: dict[str, dict]) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(sources, fh, sort_keys=True)


def fetch_card(summary: dict, *, images_dir: str | None = None,
               image_base_url: str | None = None, set_map: dict | None = None,
               fallback_index: dict | None = None,
               stats: dict | None = None,
               sources: dict | None = None,
               sources_lock: threading.Lock | None = None) -> dict:
    """GET /cards/{id} and map it onto a `cards` row dict.

    With images_dir/image_base_url set, also resolves the image through the
    chain (TCGdex high -> pokemon-tcg-data -> placeholder), writes the file,
    and sets image_url/image_source to OUR storage. Image failures never
    raise; only the TCGdex JSON fetch may fail the build.
    """
    card_id = summary["id"]
    detail = fetch_json(f"{API_BASE}/cards/{urllib.parse.quote(str(card_id), safe='')}")
    if not isinstance(detail, dict) or detail.get("id") != card_id:
        raise RuntimeError(f"Unexpected card detail for {card_id!r}: {str(detail)[:200]}")

    name = detail.get("name") or ""
    set_info = detail.get("set") or {}
    local_id = str(detail.get("localId") or "")
    image_base = detail.get("image") or ""

    image_url: str | None
    image_source = "placeholder"
    phash = dhash = histogram = None
    if images_dir is not None and image_base_url is not None:
        base_url = image_base_url.rstrip("/")
        stem = safe_image_stem(detail["id"])
        path = os.path.join(images_dir, f"{stem}.webp")
        num_key = number_key(local_id)
        existing = _valid_existing(path) if os.path.exists(path) else None
        if existing is not None:
            # Resumable skip: keep the recorded source, hash existing bytes.
            rec = (sources or {}).get(stem) or {}
            image_source = rec.get("source") or "tcgdex"
            if image_source not in ("tcgdex", "pokemontcg"):
                image_source = "tcgdex"
            try:
                phash, dhash, histogram = fingerprint_bytes(existing)
            except Exception:  # noqa: BLE001 - best effort on reused files
                phash, dhash, histogram = fingerprint(image_base)
            image_url = f"{base_url}/{stem}.webp"
            if stats is not None:
                stats.setdefault("skipped", 0)
                stats["skipped"] += 1
        else:
            raw_saved: bytes | None = None
            # Source 1: TCGdex high.webp as-is.
            if image_base:
                try:
                    raw = fetch_bytes(f"{image_base}/high.webp", retries=2)
                except RuntimeError:
                    raw = None
                if raw is not None and _image_ok(raw, min_width=300):
                    with open(path, "wb") as fh:
                        fh.write(raw)
                    raw_saved = raw
                    image_source = "tcgdex"
            # Source 2: pokemon-tcg-data large (else small), re-encoded WebP.
            if raw_saved is None and fallback_index is not None and set_map:
                fb = find_fallback_card(
                    set_info.get("id"), local_id, name, set_map, fallback_index, stats)
                if fb is not None:
                    images = fb.get("images") or {}
                    for url in (images.get("large"), images.get("small")):
                        if not url:
                            continue
                        try:
                            raw = fetch_bytes(str(url), retries=2)
                        except RuntimeError:
                            continue
                        from PIL import Image

                        try:
                            with Image.open(io.BytesIO(raw)) as im:
                                buf = io.BytesIO()
                                im.convert("RGB").save(buf, format="WebP", quality=90)
                                saved = buf.getvalue()
                            phash, dhash, histogram = fingerprint_bytes(saved)
                        except Exception:  # noqa: BLE001 - try small / placeholder
                            continue
                        with open(path, "wb") as fh:
                            fh.write(saved)
                        raw_saved = saved
                        image_source = "pokemontcg"
                        break
            if raw_saved is not None:
                image_url = f"{base_url}/{stem}.webp"
                if image_source == "tcgdex":
                    # Fingerprints from low.webp (existing behaviour); fall
                    # back to the downloaded high bytes if low is unavailable.
                    fp = fingerprint(image_base)
                    if fp[0] is None:
                        try:
                            fp = fingerprint_bytes(raw_saved)
                        except Exception:  # noqa: BLE001
                            fp = (None, None, None)
                    phash, dhash, histogram = fp
                if sources is not None:
                    rec = {"source": image_source, "number_key": num_key}
                    if sources_lock is not None:
                        with sources_lock:
                            sources[stem] = rec
                    else:
                        sources[stem] = rec
                if stats is not None:
                    stats.setdefault("downloaded", 0)
                    stats["downloaded"] += 1
            else:
                image_url = f"{base_url}/placeholder.webp"
                image_source = "placeholder"
                phash = dhash = histogram = None
    else:
        phash, dhash, histogram = fingerprint(image_base)
        image_url = f"{image_base}/high.webp" if image_base else None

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
        "image_url": image_url,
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
        "image_source": image_source,
    }


CARD_COLUMNS = (
    "id", "name", "name_key", "set_name", "local_id", "local_id_key",
    "rarity", "variants", "image_url", "category", "sub_types", "hp",
    "expansion_id", "illustrator", "phash", "dhash", "histogram", "types",
    "image_source",
)


def _write_image_report(images_dir: str, report: dict) -> str:
    """Write tools/out/image_report.json (next to images-dir's tools/out)."""
    out_dir = os.path.join(os.path.dirname(os.path.abspath(images_dir)), "..", "out")
    # images_dir lives at <root>/tools/out/card_images -> report in tools/out
    parent = os.path.dirname(os.path.abspath(images_dir))
    if os.path.basename(parent) == "out":
        out_dir = parent
    else:
        out_dir = os.path.join(parent, "out")
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, "image_report.json")
    # Canonical location required by the task: tools/out/image_report.json.
    # When images_dir is inside tools/out that is exactly `path`; otherwise
    # also honour <cwd>/tools/out so test runs land in the expected place.
    canonical = os.path.abspath(os.path.join("tools", "out", "image_report.json"))
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(report, fh, indent=2, sort_keys=True)
    if os.path.abspath(path) != canonical:
        os.makedirs(os.path.dirname(canonical), exist_ok=True)
        with open(canonical, "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2, sort_keys=True)
        return canonical
    return path


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", required=True, help="path to card_catalog.db")
    ap.add_argument("--workers", type=int, default=8, help="parallel card fetchers")
    ap.add_argument("--limit", type=int, default=0, help="dev smoke test: only the first N cards")
    ap.add_argument("--images-dir", default="tools/out/card_images",
                    help="where downloaded card images (and placeholder.webp) go")
    ap.add_argument("--image-base-url", default=None,
                    help="REQUIRED for real builds: public base URL images are uploaded to, e.g. https://my-bucket.example.com/cards")
    ap.add_argument("--fallback-repo", default="tools/.cache/pokemon-tcg-data",
                    help="cloned pokemon-tcg-data checkout (image fallback only)")
    ap.add_argument("--match-report-only", action="store_true",
                    help="print set-match + would-be leftover summary without downloading images or writing a DB")
    args = ap.parse_args(argv)

    try:
        import numpy  # noqa: F401
        from PIL import Image  # noqa: F401
    except ImportError:
        print("This builder needs numpy and Pillow: pip install numpy pillow", file=sys.stderr)
        return 1

    if args.match_report_only:
        # Uses the bundled catalog's expansions (no network) when present,
        # so the report is fast; falls back to live TCGdex set details.
        fallback_index, ptcg_sets, ambiguous = load_fallback_index(args.fallback_repo)
        exp_rows = None
        bundled = "assets/database/card_catalog.db"
        if os.path.exists(bundled):
            try:
                c = sqlite3.connect(f"file:{os.path.abspath(bundled)}?mode=ro", uri=True)
                c.row_factory = sqlite3.Row
                try:
                    exp_rows = [dict(r) for r in c.execute(
                        "SELECT id, name, set_code, release_date FROM expansions")]
                    card_rows = [dict(r) for r in c.execute(
                        "SELECT id, name, local_id, expansion_id FROM cards")]
                finally:
                    c.close()
            except sqlite3.Error:
                exp_rows = None
        if exp_rows is None:
            expansions = fetch_expansions(workers=args.workers)
            exp_rows = expansions
            card_rows = None
        set_map = match_sets(exp_rows, ptcg_sets)
        unmatched = sorted(e["id"] for e in exp_rows if e["id"] not in set_map)
        print(f"Fallback sets: {len(ptcg_sets)}, index: {len(fallback_index)}, ambiguous keys: {ambiguous}", flush=True)
        print(f"Matched TCGdex sets: {len(set_map)}/{len(exp_rows)}; unmatched: {len(unmatched)}", flush=True)
        if unmatched:
            print("Unmatched TCGdex sets:", ", ".join(unmatched), flush=True)
        if card_rows is not None:
            probe = {"name_mismatch": 0}
            leftovers: dict[str, int] = {}
            for row in card_rows:
                if find_fallback_card(row["expansion_id"], row["local_id"], row["name"],
                                      set_map, fallback_index, probe) is None:
                    leftovers[row["expansion_id"]] = leftovers.get(row["expansion_id"], 0) + 1
            print(f"Would-be fallback misses (no set+number+name match): {sum(leftovers.values())} of {len(card_rows)}", flush=True)
            print(f"name_mismatch: {probe['name_mismatch']}, ambiguous keys: {ambiguous}", flush=True)
            for set_id, n in sorted(leftovers.items(), key=lambda kv: (-kv[1], kv[0]))[:15]:
                print(f"  leftover {set_id}: {n}", flush=True)
        report = {
            "ambiguous": ambiguous,
            "unmatched_tcgdex_sets": unmatched,
            "matched_sets": {k: set_map[k] for k in sorted(set_map)},
        }
        os.makedirs("tools/out", exist_ok=True)
        with open("tools/out/match_report.json", "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2, sort_keys=True)
        print("Wrote tools/out/match_report.json")
        return 0

    if not args.image_base_url:
        print("--image-base-url is REQUIRED (e.g. https://my-bucket.example.com/cards). "
              "For test runs use https://example.invalid/cards.", file=sys.stderr)
        return 2

    images_dir = os.path.abspath(args.images_dir)
    os.makedirs(images_dir, exist_ok=True)
    placeholder_path = os.path.join(images_dir, "placeholder.webp")
    if _valid_existing(placeholder_path) is None:
        make_placeholder(placeholder_path)
    sources_path = os.path.join(images_dir, "sources.json")
    sources = _load_sources(sources_path)
    sources_lock = threading.Lock()
    stats: dict = {"name_mismatch": 0, "downloaded": 0, "skipped": 0}
    stats_lock = threading.Lock()

    output = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(output), exist_ok=True)
    version_path = output[: -len(".db")] + ".version" if output.endswith(".db") else output + ".version"
    temp_db = output + ".tmp"

    print(f"Fetching sets from {API_BASE} ...", flush=True)
    expansions = fetch_expansions(workers=args.workers)
    fallback_index: dict = {}
    ptcg_sets: list[dict] = []
    ambiguous = 0
    set_map: dict[str, list[str]] = {}
    if os.path.isdir(args.fallback_repo):
        try:
            fallback_index, ptcg_sets, ambiguous = load_fallback_index(args.fallback_repo)
            set_map = match_sets(expansions, ptcg_sets)
            print(f"Fallback: {len(ptcg_sets)} sets, {len(fallback_index)} indexed cards, {ambiguous} ambiguous number_keys.", flush=True)
        except Exception as exc:  # noqa: BLE001 - fallback is best-effort; TCGdex still works
            print(f"WARNING: could not load fallback repo {args.fallback_repo}: {exc}", file=sys.stderr, flush=True)
            fallback_index, ptcg_sets, set_map = {}, [], {}
    else:
        print(f"WARNING: fallback repo not found at {args.fallback_repo}; fallback disabled.", file=sys.stderr, flush=True)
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
    leftovers: list[dict] = []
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
            futures = {
                pool.submit(
                    fetch_card, s,
                    images_dir=images_dir,
                    image_base_url=args.image_base_url,
                    set_map=set_map,
                    fallback_index=fallback_index,
                    stats=stats,
                    sources=sources,
                    sources_lock=sources_lock,
                ): s["id"]
                for s in summaries
            }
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
                if row.get("image_source") == "placeholder":
                    leftovers.append({
                        "id": row["id"], "name": row["name"],
                        "set": row["expansion_id"], "number": row["local_id"],
                    })
                done += 1
                if done % 2000 == 0:
                    print(f"  fetched {done}/{len(summaries)} ...", flush=True)
                    with sources_lock:
                        _save_sources(sources_path, sources)

        if failures:
            print(f"BUILD FAILED: {len(failures)} card(s) failed to fetch:", file=sys.stderr)
            for failure in failures[:50]:
                print(f"  {failure}", file=sys.stderr)
            conn.close()
            os.remove(temp_db)
            return 1

        conn.commit()
        total = conn.execute("SELECT COUNT(*) FROM cards").fetchone()[0]
        source_counts = {
            r[0]: r[1] for r in conn.execute(
                "SELECT image_source, COUNT(*) FROM cards GROUP BY image_source")
        }
        print(f"Built catalog: {total} cards, {len(expansions)} expansions.", flush=True)
        print(f"Image sources: {source_counts}", flush=True)
    except BaseException:
        conn.close()
        if os.path.exists(temp_db):
            os.remove(temp_db)
        raise
    conn.close()
    with sources_lock:
        _save_sources(sources_path, sources)
    unmatched_sets = sorted(e["id"] for e in expansions if e["id"] not in set_map)
    report = {
        "counts_by_source": source_counts,
        "placeholder_count": source_counts.get("placeholder", 0),
        "leftovers": sorted(leftovers, key=lambda x: x["id"]),
        "ambiguous": ambiguous,
        "name_mismatch": stats.get("name_mismatch", 0),
        "unmatched_tcgdex_sets": unmatched_sets,
        "downloaded": stats.get("downloaded", 0),
        "skipped": stats.get("skipped", 0),
        "images_dir": args.images_dir,
        "image_base_url": args.image_base_url,
    }
    report_path = _write_image_report(images_dir, report)
    print(f"Wrote {report_path}: sources={source_counts} downloaded={report['downloaded']} skipped={report['skipped']} name_mismatch={report['name_mismatch']} ambiguous={ambiguous}", flush=True)
    os.replace(temp_db, output)
    with open(version_path, "w", encoding="utf-8") as fh:
        fh.write(str(time.time_ns()))
    print(f"Wrote {output} and {version_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
