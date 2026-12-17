# Card artwork descriptor specification

This file is the source of truth for `tools/build_card_art.py`,
`tools/art_spike.py`, and the Dart artwork pipeline.

## Layout classes

`layout` is stored as an integer:

- `0` standard: modern cards (`release_date >= 2007-01-01`) and any card
  without a usable date/rarity classification.
- `1` vintage: cards released before `2007-01-01`.
- `2` full-art: rarity contains `illustration rare`, `special illustration
  rare`, `full art`, `alternate art`, `gold`, `hyper rare`, `secret rare`,
  `shiny rare`, `ultra rare`, or `rare v` (case-insensitive).

The full-art rule is checked first. Unknown cards use standard.

## Rectified card and crop

The app rectifies the detected card to `252 x 352` BGR pixels. Reference
images are resized to the same canvas with OpenCV `INTER_AREA`. The artwork
crop is a fractional rectangle, with a small inset from the card frame:

| layout | x0 | y0 | x1 | y1 |
|---|---:|---:|---:|---:|
| standard | 0.07 | 0.11 | 0.93 | 0.50 |
| vintage | 0.09 | 0.10 | 0.91 | 0.50 |
| full-art | 0.08 | 0.08 | 0.92 | 0.92 |

Coordinates are converted with `floor(x0 * width)` and `ceil(x1 * width)`
(and the same for y). The crop is never enlarged or padded.

## Photo normalisation

Convert BGR to grayscale and apply CLAHE with `clipLimit=2.0`,
`tileGridSize=(8,8)`. Do not inpaint the grayscale image: reference and
query hashing use the same CLAHE-only preprocessing. The colour layout
uses Lab (`BGR2Lab`) because Lab is perceptually closer to human colour
distance than HSV and has stable byte-scale channels.

Pixels with all BGR channels `>= 250` are glare pixels. They are excluded
from Lab colour-layout bins. If a 4x4 bin has no valid pixels, copy the
mean of the nearest valid bin using Manhattan distance (ties go to the
first bin in row-major order). If the whole crop is masked, reject the
descriptor; callers must fall back to OCR rather than fail the scan.

## Descriptor

1. Resize the CLAHE grayscale crop to `48 x 48` with `INTER_AREA`.
2. Convert to float32 and run two-dimensional DCT-II (`cv2.dct` /
   `cv.dct`).
3. Take the top-left `12 x 12` block. Exclude the DC term and keep the
   first 64 coefficients after it. Threshold those coefficients against
   their median. The DC bit is explicitly zero. This produces 64 packed
   bits with 63 informative bits and avoids the old whole-card pHash's
   degenerate mean-including-DC behaviour.
4. Resize the CLAHE grayscale crop to `9 x 8` with `INTER_AREA`; pack
   `left > right` for every row as a 64-bit dHash.
5. Resize the Lab crop to `4 x 4` with `INTER_AREA`, excluding glare
   pixels. OpenCV's 8-bit `BGR2Lab` already returns L, a, b in 0–255.
   Store those raw bytes directly (no double-transform):
   `L = round(L)`, `a = round(a)`, `b = round(b)`.
   Clamp each result to `0..255`. This is 48 bytes.

The descriptor is 8-byte pHash + 8-byte dHash + 48-byte colour layout.
The `kp` and `desc` columns are empty BLOBs. The calibration showed that
ORB verification did not improve recall and was not worth the database
size or scan latency, so the shipped matching stage uses only the hash
and colour descriptor.

## Similarity

`hashDist = popcount(phash xor) + popcount(dhash xor)` (0..128).
`colorDist = mean(abs(colorA - colorB)) / 255` (0..1).
`similarity = 1 - 0.70 * hashDist / 128 - 0.30 * colorDist`.

## Database row

`art(card_id TEXT PRIMARY KEY, layout INTEGER, phash BLOB, dhash BLOB,
color BLOB, kp BLOB, desc BLOB)`.

`meta(key TEXT, value TEXT)` contains `version=2` and
`art_config=<JSON>` with the exact constants below.

## Configuration

```json
{
  "artCanvasWidth": 252,
  "artCanvasHeight": 352,
  "phashSize": 48,
  "phashBlock": 12,
  "dhashWidth": 9,
  "dhashHeight": 8,
  "colorWidth": 4,
  "colorHeight": 4,
  "emptyColorBinFill": "nearest_valid",
  "claheClip": 2.0,
  "claheTile": 8,
  "glareThreshold": 250,
  "glareInpaintRadius": 3,
  "glareInpaintMethod": "telea",
  "labEncoding": "opencv_8bit_raw",
  "hashSimilarityWeight": 0.70,
  "colorSimilarityWeight": 0.30,
  "artMinSimilarity": 0.86,
  "artMargin": 0.060,
  "orientGap": 0.010,
  "artTieBand": 0.020,
  "rectifyShrink": 0.0
}
```
