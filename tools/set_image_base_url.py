#!/usr/bin/env python3
"""Switch the image base URL in the card catalog without a full rebuild."""

import argparse
import os
import sqlite3
import sys
import time

def detect_old_base(db_path: str) -> str:
    conn = sqlite3.connect(db_path)
    try:
        # Pick a card with a real image (source=tcgdex) to detect the current base
        row = conn.execute(
            "SELECT image_url FROM cards WHERE image_source = 'tcgdex' LIMIT 1"
        ).fetchone()
        if not row or not row[0]:
            raise RuntimeError("Could not find any tcgdex card images to detect old base URL.")
        
        url = row[0]
        # Base is everything before the last slash (e.g. https://.../cards/base1-1.webp -> https://.../cards)
        return url.rsplit('/', 1)[0]
    finally:
        conn.close()

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--db", default="assets/database/card_catalog.db", help="Path to card_catalog.db")
    ap.add_argument("--old-base-url", help="Current base URL prefix to replace (detected if omitted)")
    ap.add_argument("--new-base-url", required=True, help="New base URL prefix")
    args = ap.parse_args(argv)

    db_path = os.path.abspath(args.db)
    if not os.path.exists(db_path):
        print(f"Error: DB not found at {db_path}", file=sys.stderr)
        return 1

    old_base = args.old_base_url
    if not old_base:
        try:
            old_base = detect_old_base(db_path)
            print(f"Detected old base URL: {old_base}")
        except Exception as e:
            print(f"Error detecting old base URL: {e}", file=sys.stderr)
            return 1

    # Normalize: strip trailing slashes
    old_base = old_base.rstrip('/')
    new_base = args.new_base_url.rstrip('/')

    if old_base == new_base:
        print("Old and new base URLs are the same. Nothing to do.")
        return 0

    temp_db = db_path + ".tmp"
    import shutil
    shutil.copy2(db_path, temp_db)

    conn = sqlite3.connect(temp_db)
    try:
        # Count total cards first
        total_rows = conn.execute("SELECT COUNT(*) FROM cards").fetchone()[0]
        
        # Update cards.image_url where it starts with old_base
        # SQL replace is simple since we matched the prefix
        cursor = conn.execute(
            "UPDATE cards SET image_url = ? || substr(image_url, ?) "
            "WHERE image_url LIKE ? || '/%'",
            (new_base, len(old_base) + 1, old_base)
        )
        changed_rows = cursor.rowcount
        conn.commit()

        # Safety checks
        new_total = conn.execute("SELECT COUNT(*) FROM cards").fetchone()[0]
        if new_total != total_rows:
            raise RuntimeError(f"Row count mismatch! Expected {total_rows}, got {new_total}")

        # Check if any rows still have the old base
        remaining = conn.execute(
            "SELECT COUNT(*) FROM cards WHERE image_url LIKE ? || '/%'", (old_base,)
        ).fetchone()[0]
        if remaining > 0:
            # Note: This might happen if image_source was not correctly updated or if 
            # some URLs were weird, but we checked the prefix.
            raise RuntimeError(f"Safety check failed: {remaining} rows still use the old base URL.")

        # Check if all rows now start with new_base (including placeholders)
        bad_rows = conn.execute(
            "SELECT COUNT(*) FROM cards WHERE image_url NOT LIKE ? || '/%'", (new_base,)
        ).fetchone()[0]
        if bad_rows > 0:
            raise RuntimeError(f"Safety check failed: {bad_rows} rows do not start with the new base URL.")

        print(f"Successfully updated {changed_rows} rows.")

    except Exception as e:
        conn.close()
        if os.path.exists(temp_db):
            os.remove(temp_db)
        print(f"FAILED: {e}", file=sys.stderr)
        return 1
    finally:
        if conn:
            conn.close()

    # Success: atomic replace and version update
    os.replace(temp_db, db_path)
    
    version_path = db_path[: -len(".db")] + ".version" if db_path.endswith(".db") else db_path + ".version"
    with open(version_path, "w", encoding="utf-8") as fh:
        fh.write(str(time.time_ns()))
    
    print(f"Updated {db_path} and {version_path}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
