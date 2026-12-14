#!/usr/bin/env python3
"""Verify bundled catalog accuracy against live TCGdex (plan.md JOB 4.1).

Picks ~100 random cards from ``assets/database/card_catalog.db`` and
compares ``name``, ``set_name``, ``local_id``, ``rarity`` and
``expansion_id`` against live ``GET /cards/{id}``. Every mismatch is
printed; the exit code is non-zero when any mismatch or fetch failure
occurs. Fix the build script (`tools/build_card_catalog.py`), not the
data, when mismatches appear.

Usage:
    python3 tools/verify_catalog.py [--db assets/database/card_catalog.db]
                                    [--sample 100] [--seed 42]
"""
from __future__ import annotations

import argparse
import json
import random
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API_BASE = "https://api.tcgdex.net/v2/en"
USER_AGENT = {"User-Agent": "cardex-catalog-verifier/1.0"}
FIELDS = ("name", "set_name", "local_id", "rarity", "expansion_id")


def fetch_card(card_id: str, *, retries: int = 4) -> dict:
    url = f"{API_BASE}/cards/{urllib.parse.quote(card_id, safe='')}"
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


def live_row(detail: dict) -> dict:
    set_info = detail.get("set") or {}
    return {
        "name": detail.get("name"),
        "set_name": set_info.get("name"),
        "local_id": str(detail.get("localId")) if detail.get("localId") is not None else None,
        "rarity": detail.get("rarity"),
        "expansion_id": set_info.get("id"),
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--db", default="assets/database/card_catalog.db")
    ap.add_argument("--sample", type=int, default=100)
    ap.add_argument("--seed", type=int, default=None,
                    help="random seed for a reproducible sample")
    args = ap.parse_args(argv)

    conn = sqlite3.connect(args.db)
    conn.row_factory = sqlite3.Row
    try:
        ids = [r[0] for r in conn.execute("SELECT id FROM cards ORDER BY id")]
    finally:
        conn.close()
    if not ids:
        print(f"No cards in {args.db}", file=sys.stderr)
        return 1

    sample = random.Random(args.seed).sample(ids, min(args.sample, len(ids)))
    print(f"Verifying {len(sample)} random cards from {args.db} against live TCGdex...")

    conn = sqlite3.connect(args.db)
    conn.row_factory = sqlite3.Row
    mismatches = 0
    failures = 0
    for card_id in sample:
        row = conn.execute(
            "SELECT name, set_name, local_id, rarity, expansion_id FROM cards WHERE id = ?",
            (card_id,),
        ).fetchone()
        try:
            detail = fetch_card(card_id)
        except RuntimeError as exc:
            failures += 1
            print(f"FETCH-FAILED {card_id}: {exc}")
            continue
        if detail.get("id") != card_id:
            failures += 1
            print(f"FETCH-FAILED {card_id}: live id is {detail.get('id')!r}")
            continue
        expected = live_row(detail)
        for field in FIELDS:
            local = row[field]
            remote = expected[field]
            if local != remote:
                mismatches += 1
                print(f"MISMATCH {card_id} {field}: db={local!r} live={remote!r}")
    conn.close()

    print(f"Done: {mismatches} mismatch(es), {failures} fetch failure(s) "
          f"across {len(sample)} sampled cards.")
    return 1 if (mismatches or failures) else 0


if __name__ == "__main__":
    raise SystemExit(main())
