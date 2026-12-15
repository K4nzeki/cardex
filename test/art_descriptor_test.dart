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
    expect(config['claheClip'], ScannerConfig.kArtClaheClip);
    expect(config['claheTile'], ScannerConfig.kArtClaheTile);
    expect(config['glareThreshold'], ScannerConfig.kArtGlareThreshold);
    expect(
      config['hashSimilarityWeight'],
      ScannerConfig.kArtHashSimilarityWeight,
    );
    expect(
      config['colorSimilarityWeight'],
      ScannerConfig.kArtColorSimilarityWeight,
    );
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
}

List<int> _hexBytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];
