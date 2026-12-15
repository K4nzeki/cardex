#!/usr/bin/env python3
"""Audit legacy and artwork fingerprint coverage offline.

This tool never downloads images and never invents fingerprints for
placeholder rows. It can be rerun safely; generation remains in
``build_card_catalog.py`` (legacy) and ``build_card_art.py`` (artwork).
"""

from __future__ import annotations

import argparse
import collections
import hashlib
import json
import sqlite3
from pathlib import Path


def _safe_stem(card_id: str) -> str:
    return "".join(ch if ch.isalnum() or ch in "._-" else "_" for ch in card_id)


def _legacy_ok(row: sqlite3.Row) -> bool:
    return (
        row["phash"] is not None
        and len(row["phash"]) == 64
        and set(row["phash"]) <= {"0", "1"}
        and row["dhash"] is not None
        and len(row["dhash"]) == 64
        and set(row["dhash"]) <= {"0", "1"}
        and row["histogram"] is not None
        and len(row["histogram"]) == 128
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--catalog", default="assets/database/card_catalog.db"
    )
    parser.add_argument("--art-db", default="assets/database/card_art.db")
    parser.add_argument(
        "--images-dir", default="tools/out/card_images"
    )
    parser.add_argument(
        "--report", default="tools/out/fingerprint_audit.json"
    )
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()

    catalog = sqlite3.connect(args.catalog)
    catalog.row_factory = sqlite3.Row
    rows = catalog.execute(
        """
        SELECT id, name, set_name, local_id, rarity, image_url,
               image_source, phash, dhash, histogram, variants
        FROM cards ORDER BY id
        """
    ).fetchall()
    catalog.close()

    legacy_ids: set[str] = set()
    malformed: list[str] = []
    missing_legacy: list[dict[str, str]] = []
    for row in rows:
        if row["phash"] is None and row["dhash"] is None and row["histogram"] is None:
            missing_legacy.append(
                {
                    "id": row["id"],
                    "name": row["name"] or "",
                    "set_name": row["set_name"] or "",
                    "local_id": row["local_id"] or "",
                    "rarity": row["rarity"] or "",
                    "image_source": row["image_source"] or "",
                    "image_url": row["image_url"] or "",
                    "reason": "placeholder image; no usable card image",
                }
            )
        elif not _legacy_ok(row):
            malformed.append(row["id"])
        else:
            legacy_ids.add(row["id"])

    art_ids: set[str] = set()
    art_malformed: list[str] = []
    art_path = Path(args.art_db)
    if art_path.exists():
        art = sqlite3.connect(art_path)
        for card_id, phash, dhash, color in art.execute(
            "SELECT card_id, phash, dhash, color FROM art"
        ):
            if len(phash) == 8 and len(dhash) == 8 and len(color) == 48:
                art_ids.add(card_id)
            else:
                art_malformed.append(card_id)
        art.close()

    images_dir = Path(args.images_dir)
    missing_local = [
        row["id"]
        for row in rows
        if row["id"] in legacy_ids
        and not (images_dir / f"{_safe_stem(row['id'])}.webp").exists()
    ]

    def _dup_groups(values: dict[str, list[str]]) -> list[list[str]]:
        return [sorted(ids) for ids in values.values() if len(ids) > 1]

    legacy_groups: dict[tuple[str, str, str], list[str]] = collections.defaultdict(list)
    legacy_hash_groups: dict[tuple[str, str], list[str]] = collections.defaultdict(list)
    for row in rows:
        if row["id"] in legacy_ids:
            legacy_groups[(row["phash"], row["dhash"], row["histogram"])].append(row["id"])
            legacy_hash_groups[(row["phash"], row["dhash"])].append(row["id"])

    art_groups: dict[tuple[bytes, bytes, bytes], list[str]] = collections.defaultdict(list)
    if art_path.exists():
        art = sqlite3.connect(art_path)
        for card_id, phash, dhash, color in art.execute(
            "SELECT card_id, phash, dhash, color FROM art"
        ):
            art_groups[(phash, dhash, color)].append(card_id)
        art.close()

    def _by(key: str, subset: set[str]) -> dict[str, int]:
        counts = collections.Counter(
            (row[key] or "") for row in rows if row["id"] in subset
        )
        return dict(sorted(counts.items()))

    placeholder_missing = [
        row for row in missing_legacy if row["image_source"] == "placeholder"
    ]
    unexplained_missing = [
        row for row in missing_legacy if row["image_source"] != "placeholder"
    ]

    report = {
        "total_cards": len(rows),
        "legacy_fingerprints": len(legacy_ids),
        "art_fingerprints": len(art_ids),
        "both": len(legacy_ids & art_ids),
        "legacy_only": len(legacy_ids - art_ids),
        "art_only": len(art_ids - legacy_ids),
        "missing_both": len(rows) - len(legacy_ids | art_ids),
        "malformed_legacy": malformed,
        "malformed_art": art_malformed,
        "fingerprinted_missing_local_image": missing_local,
        "placeholder_missing_count": len(placeholder_missing),
        "unexplained_missing_count": len(unexplained_missing),
        "unexplained_missing": unexplained_missing,
        "missing_legacy": missing_legacy,
        "legacy_full_duplicates": _dup_groups(
            {str(i): ids for i, ids in enumerate(legacy_groups.values())}
        ),
        "legacy_hash_duplicate_groups": sum(
            1 for ids in legacy_hash_groups.values() if len(ids) > 1
        ),
        "art_full_duplicate_groups": sum(
            1 for ids in art_groups.values() if len(ids) > 1
        ),
        "coverage_by_rarity": {
            rarity: {
                "total": sum(1 for row in rows if (row["rarity"] or "") == rarity),
                "legacy": _by("rarity", legacy_ids).get(rarity, 0),
                "art": _by("rarity", art_ids).get(rarity, 0),
            }
            for rarity in sorted({row["rarity"] or "" for row in rows})
        },
        "coverage_by_set": {
            set_name: {
                "total": sum(
                    1 for row in rows if (row["set_name"] or "") == set_name
                ),
                "legacy": _by("set_name", legacy_ids).get(set_name, 0),
                "art": _by("set_name", art_ids).get(set_name, 0),
            }
            for set_name in sorted({row["set_name"] or "" for row in rows})
        },
        "coverage_by_number_family": {
            family: {
                "total": sum(
                    1
                    for row in rows
                    if (row["local_id"] or "").startswith(family)
                ),
                "legacy": sum(
                    1
                    for row in rows
                    if row["id"] in legacy_ids
                    and (row["local_id"] or "").startswith(family)
                ),
                "art": sum(
                    1
                    for row in rows
                    if row["id"] in art_ids
                    and (row["local_id"] or "").startswith(family)
                ),
            }
            for family in ("SV", "TG", "GG")
        },
        "source": {
            "catalog": args.catalog,
            "art_db": args.art_db,
            "images_dir": args.images_dir,
            "legacy_format": "64-bit pHash (32x32 DCT, mean incl. DC) + 64-bit dHash (9x8) + 64-bin RGB histogram; hex columns phash/dhash/histogram",
            "art_format": "48x48 DCT pHash (DC excluded, 64 bits) + 9x8 dHash + 4x4 Lab color (48 bytes); card_art.db meta version/art_config",
            "generation": "tools/build_card_catalog.py fingerprint_bytes() and tools/build_card_art.py descriptor_bytes()",
        },
    }

    report_path = Path(args.report)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    digest = hashlib.sha256(report_path.read_bytes()).hexdigest()
    print(f"total={report['total_cards']}")
    print(
        f"legacy={report['legacy_fingerprints']} art={report['art_fingerprints']} "
        f"missing_both={report['missing_both']} unexplained={len(unexplained_missing)}"
    )
    print(f"malformed_legacy={len(malformed)} malformed_art={len(art_malformed)}")
    print(f"report={report_path} sha256={digest}")
    if args.strict and (
        malformed
        or art_malformed
        or unexplained_missing
        or missing_local
        or report["legacy_full_duplicates"]
    ):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
