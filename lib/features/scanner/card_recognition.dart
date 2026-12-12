import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'frame_converter.dart';

class CardFingerprint {
  final Uint8List phash;
  final Uint8List dhash;
  final Uint8List histogram;

  const CardFingerprint({
    required this.phash,
    required this.dhash,
    required this.histogram,
  });

  Map<String, Object?> toMap() => {
    'phash': phash,
    'dhash': dhash,
    'histogram': histogram,
  };

  factory CardFingerprint.fromMap(Map<String, Object?> map) => CardFingerprint(
    phash: map['phash']! as Uint8List,
    dhash: map['dhash']! as Uint8List,
    histogram: map['histogram']! as Uint8List,
  );
}

CardFingerprint fingerprintRgb(Uint8List rgb, int width, int height) {
  if (width <= 0 || height <= 0 || rgb.length < width * height * 3) {
    throw ArgumentError('RGB frame dimensions do not match its pixel data');
  }
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    numChannels: 3,
  );
  return fingerprintImage(image);
}

CardFingerprint fingerprintImage(img.Image image) {
  final gray = img.copyResize(
    img.grayscale(image.clone()),
    width: 32,
    height: 32,
    interpolation: img.Interpolation.average,
  );
  final grayPixels = List.generate(
    32 * 32,
    (index) => gray.getPixel(index % 32, index ~/ 32).r.toDouble(),
  );
  final dctCosines = List.generate(
    8,
    (frequency) => List.generate(
      32,
      (position) => math.cos((2 * position + 1) * frequency * math.pi / 64),
    ),
  );
  final coefficients = <double>[];
  for (var u = 0; u < 8; u++) {
    for (var v = 0; v < 8; v++) {
      if (u == 0 && v == 0) continue;
      var sum = 0.0;
      for (var y = 0; y < 32; y++) {
        for (var x = 0; x < 32; x++) {
          final value = grayPixels[y * 32 + x];
          sum += value * dctCosines[u][y] * dctCosines[v][x];
        }
      }
      final scale =
          (u == 0 ? 1 / math.sqrt(2) : 1) * (v == 0 ? 1 / math.sqrt(2) : 1);
      coefficients.add(sum * scale);
    }
  }
  final sorted = [...coefficients]..sort();
  final median = sorted[sorted.length ~/ 2];
  final phash = Uint8List(8);
  for (var i = 0; i < coefficients.length; i++) {
    if (coefficients[i] > median) phash[i ~/ 8] |= 1 << (7 - (i % 8));
  }

  final graySource = img.grayscale(image.clone());
  final sampleX = List.generate(
    9,
    (x) => (((x + 0.5) * image.width / 9).floor()).clamp(0, image.width - 1),
  );
  final sampleY = List.generate(
    8,
    (y) => (((y + 0.5) * image.height / 8).floor()).clamp(0, image.height - 1),
  );
  final dhash = Uint8List(8);
  var bit = 0;
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      if (graySource.getPixel(sampleX[x + 1], sampleY[y]).r >
          graySource.getPixel(sampleX[x], sampleY[y]).r) {
        dhash[bit ~/ 8] |= 1 << (7 - (bit % 8));
      }
      bit++;
    }
  }

  final histogramX = List.generate(
    64,
    (x) => (((x + 0.5) * image.width / 64).floor()).clamp(0, image.width - 1),
  );
  final histogramY = List.generate(
    64,
    (y) => (((y + 0.5) * image.height / 64).floor()).clamp(0, image.height - 1),
  );
  final counts = List<int>.filled(24, 0);
  for (final y in histogramY) {
    for (final x in histogramX) {
      final pixel = image.getPixel(x, y);
      counts[pixel.r.toInt() ~/ 32]++;
      counts[8 + pixel.g.toInt() ~/ 32]++;
      counts[16 + pixel.b.toInt() ~/ 32]++;
    }
  }
  final histogram = Uint8List(24);
  for (var i = 0; i < histogram.length; i++) {
    histogram[i] = (counts[i] * 255 / (64 * 64)).round();
  }
  return CardFingerprint(phash: phash, dhash: dhash, histogram: histogram);
}

Future<CardFingerprint> fingerprintCameraFrame(
  Map<String, Object?> frame,
) async {
  final fingerprint = await compute<Map<String, Object?>, Map<String, Object?>>(
    fingerprintCameraFrameInIsolate,
    frame,
  );
  return CardFingerprint.fromMap(fingerprint);
}

Map<String, Object?> fingerprintCameraFrameInIsolate(
  Map<String, Object?> frame,
) {
  final width = frame['width']! as int;
  final height = frame['height']! as int;
  final format = frame['format']! as String;
  late final Uint8List rgb;
  if (format == 'nv21') {
    final planes = frame['planes']! as List<Map<String, Object?>>;
    final y = planes[0]['bytes']! as Uint8List;
    final yStride = planes[0]['bytesPerRow']! as int;
    final Uint8List vu;
    late final int vuStride;
    if (planes.length > 1) {
      vu = planes[1]['bytes']! as Uint8List;
      vuStride = planes[1]['bytesPerRow']! as int;
    } else {
      final ySize = yStride * height;
      if (y.length < ySize + yStride * ((height + 1) ~/ 2)) {
        throw ArgumentError('NV21 plane is shorter than its dimensions');
      }
      vu = Uint8List.sublistView(y, ySize);
      vuStride = yStride;
      rgb = FrameConverter.nv21ToRgb(
        y: Uint8List.sublistView(y, 0, ySize),
        yStride: yStride,
        vu: vu,
        vuStride: vuStride,
        width: width,
        height: height,
      );
      final image = img.Image.fromBytes(
        width: width,
        height: height,
        bytes: rgb.buffer,
        numChannels: 3,
      );
      final rotated = _rotate(image, frame['rotation']! as int);
      final crop = _centerCardCrop(rotated);
      return fingerprintImage(crop).toMap();
    }
    rgb = FrameConverter.nv21ToRgb(
      y: y,
      yStride: yStride,
      vu: vu,
      vuStride: vuStride,
      width: width,
      height: height,
    );
  } else {
    final plane = (frame['planes']! as List<Map<String, Object?>>).first;
    rgb = FrameConverter.bgraToRgb(
      bytes: plane['bytes']! as Uint8List,
      stride: plane['bytesPerRow']! as int,
      width: width,
      height: height,
    );
  }

  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    numChannels: 3,
  );
  final rotated = _rotate(image, frame['rotation']! as int);
  return fingerprintImage(_centerCardCrop(rotated)).toMap();
}

img.Image _rotate(img.Image image, int degrees) =>
    degrees == 0 ? image : img.copyRotate(image, angle: degrees);

img.Image _centerCardCrop(img.Image image) {
  final cropWidth = math.max(1, (image.width * 0.9).round());
  final cropHeight = math.max(1, (image.height * 0.9).round());
  return img.copyCrop(
    image,
    x: (image.width - cropWidth) ~/ 2,
    y: (image.height - cropHeight) ~/ 2,
    width: cropWidth,
    height: cropHeight,
  );
}

double visualDistance(CardFingerprint a, CardFingerprint b) {
  final p = _hammingDistance(a.phash, b.phash) / 64;
  final d = _hammingDistance(a.dhash, b.dhash) / 64;
  var histogramChiSquare = 0.0;
  for (var i = 0; i < 24; i++) {
    final left = a.histogram[i].toDouble();
    final right = b.histogram[i].toDouble();
    final total = left + right;
    if (total > 0) {
      histogramChiSquare += (left - right) * (left - right) / total;
    }
  }
  final histogram = (histogramChiSquare / (3 * 255)).clamp(0.0, 1.0).toDouble();
  return (0.4 * p + 0.2 * d + 0.4 * histogram).clamp(0.0, 1.0).toDouble();
}

int _hammingDistance(Uint8List a, Uint8List b) {
  if (a.length != b.length) {
    return 64;
  }
  var distance = 0;
  for (var i = 0; i < a.length; i++) {
    var bits = a[i] ^ b[i];
    while (bits != 0) {
      distance++;
      bits &= bits - 1;
    }
  }
  return distance;
}
