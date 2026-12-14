#!/usr/bin/env python3
"""Verify local card images and remote image accessibility."""

import argparse
import os
import random
import sqlite3
import sys
import urllib.request
import urllib.error

def safe_filename(card_id: str) -> str:
    """Replace any character not in A-Za-z0-9._- with _."""
    return "".join(ch if (ch.isalnum() or ch in "._-") else "_" for ch in card_id)

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--db", default="assets/database/card_catalog.db", help="Path to card_catalog.db")
    ap.add_argument("--sample", type=int, default=100, help="Number of random cards to check remotely")
    ap.add_argument("--seed", type=int, default=42, help="Random seed for sampling")
    ap.add_argument("--dir", default="tools/out/card_images", help="Directory containing card images")
    ap.add_argument("--remote", action="store_true", help="Perform remote HEAD/GET checks against image_url")
    args = ap.parse_args(argv)

    db_path = os.path.abspath(args.db)
    img_dir = os.path.abspath(args.dir)

    if not os.path.exists(db_path):
        print(f"Error: DB not found at {db_path}", file=sys.stderr)
        return 1

    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    try:
        rows = conn.execute(
            "SELECT id, image_source, image_url FROM cards"
        ).fetchall()
    finally:
        conn.close()

    print(f"Checking {len(rows)} cards against local directory {img_dir} ...")

    missing_local = 0
    missing_ids = []
    
    # Check placeholder exists
    placeholder_path = os.path.join(img_dir, "placeholder.webp")
    if not os.path.exists(placeholder_path):
        print(f"Warning: placeholder.webp not found in {img_dir}")
        missing_local += 1
        missing_ids.append("placeholder.webp")

    for row in rows:
        card_id = row["id"]
        source = row["image_source"]
        if source == "placeholder":
            continue
        
        filename = safe_filename(card_id) + ".webp"
        filepath = os.path.join(img_dir, filename)
        if not os.path.exists(filepath):
            missing_local += 1
            if len(missing_ids) < 20:
                missing_ids.append(card_id)

    print(f"Local check complete. Missing local images: {missing_local}")
    if missing_ids:
        print(f"First missing IDs: {missing_ids[:20]}")

    if missing_local > 0:
        print("Local check failed: some card images are missing.", file=sys.stderr)
        return 1

    print("Local check passed successfully!")

    if args.remote:
        print(f"Starting remote check (sample={args.sample}, seed={args.seed}) ...")
        # Collect non-placeholder rows or all rows including placeholder
        sample_pool = [r for r in rows if r["image_url"]]
        rng = random.Random(args.seed)
        sample = rng.sample(sample_pool, min(args.sample, len(sample_pool)))
        
        # Also check placeholder URL if present
        placeholder_url = None
        ph_row = next((r for r in rows if r["image_source"] == "placeholder"), None)
        if ph_row:
            placeholder_url = ph_row["image_url"]

        urls_to_check = [r["image_url"] for r in sample]
        if placeholder_url and placeholder_url not in urls_to_check:
            urls_to_check.append(placeholder_url)

        failures = 0
        user_agent = {"User-Agent": "cardex-verify-images/1.0"}

        for url in urls_to_check:
            success = False
            for method in ("HEAD", "GET"):
                try:
                    req = urllib.request.Request(url, headers=user_agent, method=method)
                    if method == "GET":
                        req.headers["Range"] = "bytes=0-0"
                    with urllib.request.urlopen(req, timeout=15) as resp:
                        if resp.status in (200, 206):
                            success = True
                            break
                except Exception:
                    pass
            if success:
                print(f"OK: {url}")
            else:
                print(f"FAIL: {url}")
                failures += 1

        print(f"Remote check complete. Failures: {failures}/{len(urls_to_check)}")
        if failures > 0:
            print("Remote check failed.", file=sys.stderr)
            return 1
        print("Remote check passed successfully!")

    return 0

if __name__ == "__main__":
    sys.exit(main())
