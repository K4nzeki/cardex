#!/usr/bin/env python3
"""Build offline image pack zips from tools/out/card_images/.

Splits the .webp files (incl. placeholder.webp) sequentially into parts of
at most --max-part-gib GiB, stored uncompressed (WebP is already compressed),
each with a manifest.json. Writes SHA256SUMS.txt to the out dir.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import zipfile

GIB = 1024 ** 3


def sha256_of(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--images-dir", default="tools/out/card_images")
    ap.add_argument("--out-dir", default="tools/out/packs")
    ap.add_argument("--version", type=int, default=1)
    ap.add_argument("--max-part-gib", type=float, default=1.8)
    ap.add_argument("--max-files", type=int, default=0,
                    help="test packs: only the first N .webp files (sorted)")
    args = ap.parse_args(argv)

    images_dir = os.path.abspath(args.images_dir)
    out_dir = os.path.abspath(args.out_dir)
    max_part = int(args.max_part_gib * GIB)
    if max_part <= 0:
        print("--max-part-gib must be positive", file=sys.stderr)
        return 2

    names = sorted(
        n for n in os.listdir(images_dir)
        if n.lower().endswith(".webp") and os.path.isfile(os.path.join(images_dir, n))
    )
    if args.max_files:
        names = names[: args.max_files]
    if not names:
        print(f"No .webp files in {images_dir}", file=sys.stderr)
        return 1

    # Sequential split: keep adding while the file still fits in this part.
    parts: list[list[str]] = []
    current: list[str] = []
    current_size = 0
    for name in names:
        size = os.path.getsize(os.path.join(images_dir, name))
        if current and current_size + size > max_part:
            parts.append(current)
            current, current_size = [], 0
        current.append(name)
        current_size += size
    if current:
        parts.append(current)

    os.makedirs(out_dir, exist_ok=True)
    total = len(parts)
    sums: list[str] = []
    grand_files = 0
    for i, part_names in enumerate(parts, start=1):
        if total == 1:
            zip_name = f"cardex-images-v{args.version}.zip"
        else:
            zip_name = f"cardex-images-v{args.version}-part{i}of{total}.zip"
        zip_path = os.path.join(out_dir, zip_name)
        manifest = {
            "pack": "cardex-images",
            "version": args.version,
            "part": i,
            "parts": total,
            "file_count": len(part_names),
        }
        with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_STORED) as zf:
            for name in part_names:
                zf.write(os.path.join(images_dir, name), arcname=name)
            zf.writestr("manifest.json", json.dumps(manifest))
        # Verify by re-opening.
        with zipfile.ZipFile(zip_path) as zf:
            listed = zf.namelist()
            webp = [n for n in listed if n.lower().endswith(".webp")]
            if len(webp) != len(part_names) or "manifest.json" not in listed:
                print(f"VERIFY FAILED {zip_name}: listed={len(webp)} manifest={len(part_names)}", file=sys.stderr)
                return 1
            reread = json.loads(zf.read("manifest.json").decode("utf-8"))
            if reread.get("file_count") != len(webp):
                print(f"VERIFY FAILED {zip_name}: manifest count mismatch", file=sys.stderr)
                return 1
        digest = sha256_of(zip_path)
        sums.append(f"{digest}  {zip_name}")
        grand_files += len(part_names)
        print(f"{zip_name}: {len(part_names)} files, {os.path.getsize(zip_path) / GIB:.3f} GiB, sha256 {digest[:16]}...", flush=True)

    sums_path = os.path.join(out_dir, "SHA256SUMS.txt")
    with open(sums_path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(sums) + "\n")

    print(f"Total: {grand_files} .webp files in {total} part(s) -> {out_dir}")
    print(f"Wrote {sums_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
