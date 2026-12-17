import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'scanner_config.dart';

class ArtDescriptor {
  final Uint8List phash;
  final Uint8List dhash;
  final Uint8List color;

  const ArtDescriptor({
    required this.phash,
    required this.dhash,
    required this.color,
  });

  static ArtDescriptor fromCrop(cv.Mat cropBgr) {
    final lab = cv.cvtColor(cropBgr, cv.COLOR_BGR2Lab);
    final normalized = normalizeGray(cropBgr);
    try {
      return ArtDescriptor(
        phash: _phash(normalized),
        dhash: _dhash(normalized),
        color: _colorLayout(cropBgr, lab),
      );
    } finally {
      normalized.dispose();
      lab.dispose();
    }
  }

  static cv.Mat normalizeGray(cv.Mat cropBgr) {
    final gray = cv.cvtColor(cropBgr, cv.COLOR_BGR2GRAY);
    final clahe = cv.createCLAHE(
      clipLimit: ScannerConfig.kArtClaheClip,
      tileGridSize: (ScannerConfig.kArtClaheTile, ScannerConfig.kArtClaheTile),
    );
    try {
      final normalized = clahe.apply(gray);
      try {
        // Inpaint saturated glare so holo/sleeve highlights do not
        // dominate the pHash/dHash. No-op when nothing is saturated.
        final mask = _glareMask(cropBgr);
        try {
          if (cv.countNonZero(mask) == 0) return normalized;
          final inpainted = cv.inpaint(normalized, mask, 3, cv.INPAINT_TELEA);
          normalized.dispose();
          return inpainted;
        } finally {
          mask.dispose();
        }
      } catch (_) {
        return normalized;
      }
    } finally {
      clahe.dispose();
      gray.dispose();
    }
  }

  static cv.Mat _glareMask(cv.Mat bgr) {
    final t = ScannerConfig.kArtGlareThreshold.toDouble();
    return cv.inRangebyScalar(bgr, cv.Scalar(t, t, t), cv.Scalar.all(255));
  }

  static Uint8List _phash(cv.Mat gray) {
    final resized = cv.resize(gray, (
      ScannerConfig.kArtPhashSize,
      ScannerConfig.kArtPhashSize,
    ), interpolation: cv.INTER_AREA);
    final float = resized.convertTo(cv.MatType.CV_32FC1);
    final spectrum = cv.dct(float);
    try {
      final values = spectrum.toList();
      final coefficients = <double>[];
      for (var row = 0; row < ScannerConfig.kArtPhashBlock; row++) {
        for (var col = 0; col < ScannerConfig.kArtPhashBlock; col++) {
          coefficients.add(values[row][col].toDouble());
        }
      }
      final informative = coefficients.sublist(1, 64);
      final sorted = [...informative]..sort();
      final median = sorted[sorted.length ~/ 2];
      final bits = Uint8List(64);
      for (var i = 0; i < 63; i++) {
        bits[i + 1] = informative[i] > median ? 1 : 0;
      }
      return _packBits(bits);
    } finally {
      spectrum.dispose();
      float.dispose();
      resized.dispose();
    }
  }

  static Uint8List _dhash(cv.Mat gray) {
    final resized = cv.resize(gray, (
      ScannerConfig.kArtDhashWidth,
      ScannerConfig.kArtDhashHeight,
    ), interpolation: cv.INTER_AREA);
    try {
      final rows = resized.toList();
      final bits = Uint8List(64);
      var bit = 0;
      for (final row in rows) {
        for (var col = 0; col < ScannerConfig.kArtDhashWidth - 1; col++) {
          bits[bit++] = row[col] > row[col + 1] ? 1 : 0;
        }
      }
      return _packBits(bits);
    } finally {
      resized.dispose();
    }
  }

  /// Build a 4×4 Lab colour layout from the art crop.
  ///
  /// OpenCV's 8-bit `BGR2Lab` already returns L, a, b in 0–255.
  /// We store those raw bytes directly (no double-transform).
  static Uint8List _colorLayout(cv.Mat bgr, cv.Mat lab) {
    final bgrRows = bgr.toList();
    final labRows = lab.toList();
    final h = bgr.height;
    final w = bgr.width;
    final maskValues = <double>[];
    final labValues = <double>[];
    for (var y = 0; y < h; y++) {
      final bgrRow = bgrRows[y];
      final labRow = labRows[y];
      for (var x = 0; x < w; x++) {
        final pixel = x * 3;
        final glare =
            bgrRow[pixel] >= ScannerConfig.kArtGlareThreshold &&
            bgrRow[pixel + 1] >= ScannerConfig.kArtGlareThreshold &&
            bgrRow[pixel + 2] >= ScannerConfig.kArtGlareThreshold;
        final valid = glare ? 0.0 : 1.0;
        maskValues.addAll([valid, valid, valid]);
        labValues.addAll([
          labRow[pixel].toDouble(),
          labRow[pixel + 1].toDouble(),
          labRow[pixel + 2].toDouble(),
        ]);
      }
    }
    final mask = cv.Mat.fromList(h, w, cv.MatType.CV_32FC3, maskValues);
    final labFloat = cv.Mat.fromList(h, w, cv.MatType.CV_32FC3, labValues);
    final masked = cv.multiply(labFloat, mask);
    final weighted = cv.resize(masked, (
      ScannerConfig.kArtColorWidth,
      ScannerConfig.kArtColorHeight,
    ), interpolation: cv.INTER_AREA);
    final denominator = cv.resize(mask, (
      ScannerConfig.kArtColorWidth,
      ScannerConfig.kArtColorHeight,
    ), interpolation: cv.INTER_AREA);
    final color = cv.divide(weighted, denominator);
    try {
      final colorRows = color.toList();
      final result = Uint8List(48);
      var out = 0;
      for (final row in colorRows) {
        for (var channel = 0; channel < row.length; channel += 3) {
          if (row[channel] <= 1e-6) {
            throw StateError('art crop bin is entirely glare');
          }
          result[out++] = row[channel].round().clamp(0, 255);
          result[out++] = row[channel + 1].round().clamp(0, 255);
          result[out++] = row[channel + 2].round().clamp(0, 255);
        }
      }
      return result;
    } finally {
      color.dispose();
      denominator.dispose();
      weighted.dispose();
      masked.dispose();
      labFloat.dispose();
      mask.dispose();
    }
  }

  static Uint8List _packBits(Uint8List bits) {
    final packed = Uint8List(8);
    for (var i = 0; i < 64; i++) {
      packed[i ~/ 8] |= bits[i] << (7 - i % 8);
    }
    return packed;
  }

  int hashDistance(ArtDescriptor other) {
    var distance = 0;
    for (var i = 0; i < 8; i++) {
      var xor = phash[i] ^ other.phash[i];
      while (xor != 0) {
        xor &= xor - 1;
        distance++;
      }
      xor = dhash[i] ^ other.dhash[i];
      while (xor != 0) {
        xor &= xor - 1;
        distance++;
      }
    }
    return distance;
  }

  double colorDistance(ArtDescriptor other) {
    var sum = 0;
    for (var i = 0; i < color.length; i++) {
      sum += (color[i] - other.color[i]).abs();
    }
    return sum / (color.length * 255);
  }

  double similarity(ArtDescriptor other) {
    final hash = hashDistance(other) / 128;
    final color = colorDistance(other);
    return 1 -
        ScannerConfig.kArtHashSimilarityWeight * hash -
        ScannerConfig.kArtColorSimilarityWeight * color;
  }

  String get phashHex =>
      phash.map((v) => v.toRadixString(16).padLeft(2, '0')).join();

  String get dhashHex =>
      dhash.map((v) => v.toRadixString(16).padLeft(2, '0')).join();

  String get colorHex =>
      color.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
}
