import json
import os
import sys
from pathlib import Path

# Import fingerprint_bytes from build_card_catalog.py without running its main
sys.path.insert(0, str(Path(__file__).parent))
from build_card_catalog import fingerprint_bytes  # noqa: E402

from PIL import Image  # noqa: E402


def main():
    images_dir = Path(__file__).parent / "out" / "card_images"
    out_path = Path(__file__).parent.parent / "test" / "fixtures" / "fingerprint_goldens.json"
    files = sorted(images_dir.glob("*.webp"))[:20]
    if len(files) < 20:
        print(f"Only found {len(files)} images, need 20")
        sys.exit(1)

    goldens = []
    for f in files:
        raw = f.read_bytes()
        phash, dhash, hist = fingerprint_bytes(raw)
        with Image.open(f) as im:
            gray = im.convert("L")
            gray32 = list(gray.resize((32, 32)).getdata())
            gray9x8 = list(gray.resize((9, 8)).getdata())
            rgb64x64 = list(im.convert("RGB").resize((64, 64)).getdata())
            # Flatten RGB tuples to byte list
            rgb_flat = []
            for r, g, b in rgb64x64:
                rgb_flat.extend([r, g, b])

        goldens.append({
            "file": f.name,
            "phash": phash,
            "dhash": dhash,
            "histogram": hist,
            "gray32": gray32,
            "gray9x8": gray9x8,
            "rgb64x64": rgb_flat,
        })
        print(f"Processed {f.name}: phash={phash[:8]}...")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with open(out_path, "w") as fh:
        json.dump(goldens, fh)
    print(f"Wrote {len(goldens)} goldens to {out_path}")


if __name__ == "__main__":
    main()
