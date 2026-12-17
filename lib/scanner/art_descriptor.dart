import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'scanner_config.dart';

final class ArtDescriptorUnavailable implements Exception {
  final String message;

  const ArtDescriptorUnavailable(this.message);

  @override
  String toString() => message;
}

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
      return clahe.apply(gray);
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
      final bytes = spectrum.data;
      final values = Float32List.view(
        bytes.buffer,
        bytes.offsetInBytes,
        spectrum.total,
      );
      final coefficients = <double>[];
      for (var row = 0; row < ScannerConfig.kArtPhashBlock; row++) {
        for (var col = 0; col < ScannerConfig.kArtPhashBlock; col++) {
          coefficients.add(
            values[row * ScannerConfig.kArtPhashSize + col].toDouble(),
          );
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
      final values = resized.data;
      final bits = Uint8List(64);
      var bit = 0;
      for (var row = 0; row < ScannerConfig.kArtDhashHeight; row++) {
        final rowStart = row * ScannerConfig.kArtDhashWidth;
        for (var col = 0; col < ScannerConfig.kArtDhashWidth - 1; col++) {
          bits[bit++] = values[rowStart + col] > values[rowStart + col + 1]
              ? 1
              : 0;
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
    cv.Mat? glare;
    cv.Mat? valid;
    cv.Mat? validBgr;
    cv.Mat? validFloat;
    cv.Mat? labFloat;
    cv.Mat? masked;
    cv.Mat? weighted;
    cv.Mat? denominator;
    cv.Mat? color;
    try {
      final glareMask = _glareMask(bgr);
      glare = glareMask;
      final validMask = cv.bitwiseNOT(glareMask);
      valid = validMask;
      final validColor = cv.cvtColor(validMask, cv.COLOR_GRAY2BGR);
      validBgr = validColor;
      final valid32 = validColor.convertTo(cv.MatType.CV_32FC3, alpha: 1 / 255);
      validFloat = valid32;
      final lab32 = lab.convertTo(cv.MatType.CV_32FC3);
      labFloat = lab32;
      final maskedLab = cv.multiply(lab32, valid32);
      masked = maskedLab;
      final weightedMat = cv.resize(maskedLab, (
        ScannerConfig.kArtColorWidth,
        ScannerConfig.kArtColorHeight,
      ), interpolation: cv.INTER_AREA);
      weighted = weightedMat;
      final denominatorMat = cv.resize(valid32, (
        ScannerConfig.kArtColorWidth,
        ScannerConfig.kArtColorHeight,
      ), interpolation: cv.INTER_AREA);
      denominator = denominatorMat;
      final colorMat = cv.divide(weightedMat, denominatorMat);
      color = colorMat;
      final colorData = _floatData(colorMat);
      final denominatorData = _floatData(denominatorMat);
      final bins = List<List<double>?>.filled(
        ScannerConfig.kArtColorWidth * ScannerConfig.kArtColorHeight,
        null,
      );
      for (var i = 0; i < bins.length; i++) {
        final offset = i * 3;
        if (denominatorData[offset] > 1e-6) {
          bins[i] = [
            colorData[offset],
            colorData[offset + 1],
            colorData[offset + 2],
          ];
        }
      }
      if (bins.every((bin) => bin == null)) {
        throw const ArtDescriptorUnavailable(
          'art crop is entirely masked by glare',
        );
      }

      final result = Uint8List(48);
      var out = 0;
      for (var i = 0; i < bins.length; i++) {
        final bin = bins[i] ?? _nearestColorBin(bins, i);
        for (final channel in bin) {
          result[out++] = channel.round().clamp(0, 255);
        }
      }
      return result;
    } finally {
      color?.dispose();
      denominator?.dispose();
      weighted?.dispose();
      masked?.dispose();
      labFloat?.dispose();
      validFloat?.dispose();
      validBgr?.dispose();
      valid?.dispose();
      glare?.dispose();
    }
  }

  static Float32List _floatData(cv.Mat mat) {
    final bytes = mat.data;
    return Float32List.view(
      bytes.buffer,
      bytes.offsetInBytes,
      mat.total * mat.channels,
    );
  }

  static List<double> _nearestColorBin(List<List<double>?> bins, int index) {
    final width = ScannerConfig.kArtColorWidth;
    final x = index % width;
    final y = index ~/ width;
    var bestDistance = width + ScannerConfig.kArtColorHeight;
    List<double>? nearest;
    for (var i = 0; i < bins.length; i++) {
      final candidate = bins[i];
      if (candidate == null) continue;
      final distance = (x - i % width).abs() + (y - i ~/ width).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        nearest = candidate;
      }
    }
    return nearest!;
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
