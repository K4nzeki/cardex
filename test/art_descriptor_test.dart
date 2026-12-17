import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/scanner_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Python and Dart artwork config values match', () {
    final json = jsonDecode(
      File('test/fixtures/art_goldens.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final config = json['config'] as Map<String, dynamic>;
    expect(config['artCanvasWidth'], ScannerConfig.kArtCanvasWidth);
    expect(config['artCanvasHeight'], ScannerConfig.kArtCanvasHeight);
    expect(config['phashSize'], ScannerConfig.kArtPhashSize);
    expect(config['phashBlock'], ScannerConfig.kArtPhashBlock);
    expect(config['dhashWidth'], ScannerConfig.kArtDhashWidth);
    expect(config['dhashHeight'], ScannerConfig.kArtDhashHeight);
    expect(config['colorWidth'], ScannerConfig.kArtColorWidth);
    expect(config['colorHeight'], ScannerConfig.kArtColorHeight);
    expect(config['emptyColorBinFill'], ScannerConfig.kArtEmptyColorBinFill);
    expect(config['claheClip'], ScannerConfig.kArtClaheClip);
    expect(config['claheTile'], ScannerConfig.kArtClaheTile);
    expect(config['glareThreshold'], ScannerConfig.kArtGlareThreshold);
    expect(config['labEncoding'], ScannerConfig.kArtLabEncoding);
    expect(
      config['hashSimilarityWeight'],
      ScannerConfig.kArtHashSimilarityWeight,
    );
    expect(
      config['colorSimilarityWeight'],
      ScannerConfig.kArtColorSimilarityWeight,
    );
    expect(config['artMinSimilarity'], ScannerConfig.kArtMinSimilarity);
    expect(config['artMargin'], ScannerConfig.kArtMargin);
    expect(config['orientGap'], ScannerConfig.kArtOrientGap);
    expect(config['artTieBand'], ScannerConfig.kArtTieBand);
    expect(config['rectifyShrink'], ScannerConfig.kRectifyShrink);
  });

  test('Dart art descriptor matches Python goldens', () {
    final json = jsonDecode(
      File('test/fixtures/art_goldens.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final fixtures = json['fixtures'] as List<dynamic>;
    for (final fixture in fixtures) {
      final cardId = fixture['cardId'] as String;
      final samples = fixture['samples'] as List<dynamic>;
      for (final sample in samples) {
        final kind = sample['kind'] as String;
        final fileKind = kind == 'reference' ? 'ref' : 'photo';
        final bytes = File('test/fixtures/art_goldens/$cardId-$fileKind.png')
            .readAsBytesSync();
        final mat = cv.imdecode(bytes, cv.IMREAD_COLOR);
        try {
          expect(mat.width, sample['width']);
          expect(mat.height, sample['height']);
          final descriptor = ArtDescriptor.fromCrop(mat);
          expect(
            descriptor.phashHex,
            sample['phash'],
            reason: '$cardId/$kind pHash',
          );
          expect(
            descriptor.dhashHex,
            sample['dhash'],
            reason: '$cardId/$kind dHash',
          );
          final expected = Uint8List.fromList(
            _hexBytes(sample['color'] as String),
          );
          var maxDelta = 0;
          for (var i = 0; i < expected.length; i++) {
            final delta = (descriptor.color[i] - expected[i]).abs();
            if (delta > maxDelta) maxDelta = delta;
          }
          expect(
            maxDelta,
            lessThanOrEqualTo(2),
            reason: '$cardId/$kind colour layout',
          );
        } finally {
          mat.dispose();
        }
      }
    }
  });

  test(
    'raw Lab color layout separates red, blue, and gray without clipping',
    () {
      final redMat = _solid(16, 16, [0, 0, 255]);
      final blueMat = _solid(16, 16, [255, 0, 0]);
      final grayMat = _solid(16, 16, [128, 128, 128]);
      try {
        final red = ArtDescriptor.fromCrop(redMat);
        final blue = ArtDescriptor.fromCrop(blueMat);
        final gray = ArtDescriptor.fromCrop(grayMat);

        expect(red.color, isNot(equals(blue.color)));
        expect(red.color, isNot(equals(gray.color)));
        expect(blue.color, isNot(equals(gray.color)));
        expect(red.color.any((channel) => channel == 255), isFalse);
        expect(blue.color.any((channel) => channel == 255), isFalse);
        for (var i = 0; i < 16; i++) {
          expect(gray.color[i * 3 + 1], closeTo(128, 1));
          expect(gray.color[i * 3 + 2], closeTo(128, 1));
        }
      } finally {
        redMat.dispose();
        blueMat.dispose();
        grayMat.dispose();
      }
    },
  );

  test('fully glare-covered bins copy the nearest valid Lab mean', () {
    final pixels = <int>[];
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        pixels.addAll(y < 2 && x < 2 ? [0, 0, 255] : [255, 255, 255]);
      }
    }
    final partiallyGlared = cv.Mat.fromList(8, 8, cv.MatType.CV_8UC3, pixels);
    final redMat = _solid(8, 8, [0, 0, 255]);
    try {
      final descriptor = ArtDescriptor.fromCrop(partiallyGlared);
      final red = ArtDescriptor.fromCrop(redMat);
      expect(descriptor.color, red.color);
    } finally {
      partiallyGlared.dispose();
      redMat.dispose();
    }
  });

  test('a completely glare-covered crop is rejected explicitly', () {
    final white = _solid(16, 16, [255, 255, 255]);
    try {
      expect(
        () => ArtDescriptor.fromCrop(white),
        throwsA(isA<ArtDescriptorUnavailable>()),
      );
    } finally {
      white.dispose();
    }
  });
}

List<int> _hexBytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

cv.Mat _solid(int width, int height, List<int> bgr) => cv.Mat.fromList(
  height,
  width,
  cv.MatType.CV_8UC3,
  [for (var i = 0; i < width * height; i++) ...bgr],
);
