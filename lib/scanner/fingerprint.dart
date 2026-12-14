import 'dart:math';
import 'dart:typed_data';

/// 64-bit pHash/dHash packed as two 32-bit ints? packed bits.
class Fingerprint {
  // Packed hashes: 2 ints per 64-bit hash to avoid sign issues.
  // Store as List<int> of 4: [phashHi, phashLo, dhashHi, dhashLo]
  final List<int> hashes;
  final Uint8List histogram64;

  Fingerprint(this.hashes, this.histogram64);

  factory Fingerprint.fromArrays({
    required Uint8List rgb64x64,
    required Uint8List gray32,
    required Uint8List gray9x8,
  }) {
    // --- pHash ---
    final phashBits = _computePhash(gray32);
    final phashHi = _packBits32(phashBits.sublist(0, 32));
    final phashLo = _packBits32(phashBits.sublist(32, 64));

    // --- dHash ---
    final dhashBits = _computeDhash(gray9x8);
    final dhashHi = _packBits32(dhashBits.sublist(0, 32));
    final dhashLo = _packBits32(dhashBits.sublist(32, 64));

    // --- Histogram ---
    final hist = _computeHistogram(rgb64x64);

    return Fingerprint([phashHi, phashLo, dhashHi, dhashLo], hist);
  }

  factory Fingerprint.parse(String phash, String dhash, String histHex) {
    final pBits = _stringToBits(phash);
    final dBits = _stringToBits(dhash);
    final hist = Uint8List(64);
    for (int i = 0; i < 64; i++) {
      hist[i] = int.parse(histHex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return Fingerprint([
      _packBits32(pBits.sublist(0, 32)),
      _packBits32(pBits.sublist(32, 64)),
      _packBits32(dBits.sublist(0, 32)),
      _packBits32(dBits.sublist(32, 64)),
    ], hist);
  }

  static List<int> _stringToBits(String s) {
    return s.split('').map((c) => c == '1' ? 1 : 0).toList();
  }

  static int _packBits32(List<int> bits) {
    int val = 0;
    for (int i = 0; i < 32; i++) {
      val = (val << 1) | bits[i];
    }
    return val & 0xFFFFFFFF;
  }

  static List<int> _computePhash(Uint8List gray32) {
    // gray32 is 32x32
    final n = 32;
    // Build basis: basis[k][x] = cos(pi * (2x+1)*k / (2*n))
    final basis = List.generate(
      n,
      (k) => List.generate(n, (x) => cos(pi * (2 * x + 1) * k / (2 * n))),
    );

    // Compute DCT: spectrum = basis * small * basis.T
    // Step 1: tmp = basis * small (32x32)
    final tmp = List.generate(n, (_) => List<double>.filled(n, 0));
    for (int i = 0; i < n; i++) {
      for (int j = 0; j < n; j++) {
        double sum = 0;
        for (int k = 0; k < n; k++) {
          sum += basis[i][k] * gray32[k * n + j].toDouble();
        }
        tmp[i][j] = sum;
      }
    }
    // Step 2: spectrum = tmp * basis.T
    final spectrum = List.generate(n, (_) => List<double>.filled(n, 0));
    for (int i = 0; i < n; i++) {
      for (int j = 0; j < n; j++) {
        double sum = 0;
        for (int k = 0; k < n; k++) {
          sum += tmp[i][k] * basis[j][k]; // basis.T[k][j] = basis[j][k]
        }
        spectrum[i][j] = sum;
      }
    }

    // Extract top-left 8x8, compute mean (including DC term)
    double sum = 0;
    final lowFreq = List.generate(8, (_) => List<double>.filled(8, 0));
    for (int i = 0; i < 8; i++) {
      for (int j = 0; j < 8; j++) {
        lowFreq[i][j] = spectrum[i][j];
        sum += lowFreq[i][j];
      }
    }
    final mean = sum / 64.0;
    final bits = <int>[];
    for (int i = 0; i < 8; i++) {
      for (int j = 0; j < 8; j++) {
        bits.add(lowFreq[i][j] > mean ? 1 : 0);
      }
    }
    return bits;
  }

  static List<int> _computeDhash(Uint8List gray9x8) {
    // gray9x8: 9 wide, 8 tall. Index: row * 9 + col
    final bits = <int>[];
    for (int r = 0; r < 8; r++) {
      for (int c = 0; c < 8; c++) {
        final left = gray9x8[r * 9 + c];
        final right = gray9x8[r * 9 + c + 1];
        bits.add(left > right ? 1 : 0);
      }
    }
    return bits;
  }

  static Uint8List _computeHistogram(Uint8List rgb64x64) {
    final joint = List<int>.filled(64, 0);
    // rgb64x64: 64*64*3 bytes
    for (int i = 0; i < 64 * 64; i++) {
      final r = rgb64x64[i * 3] ~/ 64;
      final g = rgb64x64[i * 3 + 1] ~/ 64;
      final b = rgb64x64[i * 3 + 2] ~/ 64;
      final index = r * 16 + g * 4 + b;
      joint[index]++;
    }
    int peak = 0;
    for (final v in joint) {
      if (v > peak) peak = v;
    }
    if (peak == 0) peak = 1;
    final hist = Uint8List(64);
    for (int i = 0; i < 64; i++) {
      hist[i] = (joint[i] * 255 / peak).round();
    }
    return hist;
  }

  // Hamming distance between packed hashes (popcount)
  static int hamming(Fingerprint a, Fingerprint b) {
    int dist = 0;
    // a.hashes: [phashHi, phashLo, dhashHi, dhashLo], same for b
    for (int i = 0; i < 4; i++) {
      int xor = (a.hashes[i] ^ b.hashes[i]) & 0xFFFFFFFF;
      // Popcount for 32-bit int
      int count = 0;
      while (xor != 0) {
        xor &= xor - 1; // clears lowest set bit
        count++;
      }
      dist += count;
    }
    return dist;
  }

  static double histogramDistance(Fingerprint a, Fingerprint b) {
    int sum = 0;
    for (int i = 0; i < 64; i++) {
      sum += (a.histogram64[i] - b.histogram64[i]).abs();
    }
    return sum / (64 * 255);
  }

  String toPhashString() {
    return _unpackBits(hashes[0]) + _unpackBits(hashes[1]);
  }

  String toDhashString() {
    return _unpackBits(hashes[2]) + _unpackBits(hashes[3]);
  }

  String toHistogramHex() {
    return histogram64.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _unpackBits(int val) {
    final sb = StringBuffer();
    for (int i = 31; i >= 0; i--) {
      sb.write(((val >> i) & 1) == 1 ? '1' : '0');
    }
    return sb.toString();
  }
}
