// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cardex/scanner/fingerprint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Fingerprint goldens match Python exactly (20/20)', () {
    final file = File('test/fixtures/fingerprint_goldens.json');
    expect(
      file.existsSync(),
      isTrue,
      reason: 'goldens file missing; run tools/make_fingerprint_goldens.py',
    );
    final data = jsonDecode(file.readAsStringSync()) as List;
    expect(data.length, 20);

    int matched = 0;
    for (final entry in data) {
      final e = entry as Map<String, dynamic>;
      final gray32 = Uint8List.fromList((e['gray32'] as List).cast<int>());
      final gray9x8 = Uint8List.fromList((e['gray9x8'] as List).cast<int>());
      final rgb64x64 = Uint8List.fromList((e['rgb64x64'] as List).cast<int>());

      final fp = Fingerprint.fromArrays(
        rgb64x64: rgb64x64,
        gray32: gray32,
        gray9x8: gray9x8,
      );

      final name = e['file'] as String? ?? e['filename'] as String? ?? '?';
      expect(
        fp.toPhashString(),
        e['phash'],
        reason: 'phash mismatch for $name',
      );
      expect(
        fp.toDhashString(),
        e['dhash'],
        reason: 'dhash mismatch for $name',
      );
      expect(
        fp.toHistogramHex(),
        e['histogram'],
        reason: 'histogram mismatch for $name',
      );
      matched++;
    }
    print('Golden matches: $matched/${data.length}');
    expect(matched, 20);
  });

  test('hamming known values', () {
    final zeroHist = Uint8List(64);
    final a = Fingerprint([0, 0, 0, 0], zeroHist);
    final same = Fingerprint([0, 0, 0, 0], zeroHist);
    expect(Fingerprint.hamming(a, same), 0);

    final allOnes = Fingerprint([
      0xFFFFFFFF,
      0xFFFFFFFF,
      0xFFFFFFFF,
      0xFFFFFFFF,
    ], zeroHist);
    expect(Fingerprint.hamming(a, allOnes), 128);

    final highBit = Fingerprint([0x80000000, 0, 0, 0], zeroHist);
    expect(Fingerprint.hamming(a, highBit), 1);

    expect(Fingerprint.hamming(allOnes, highBit), 127);
  });

  test('histogramDistance known values', () {
    final a = Fingerprint([0, 0, 0, 0], Uint8List(64));
    final same = Fingerprint([0, 0, 0, 0], Uint8List(64));
    expect(Fingerprint.histogramDistance(a, same), 0.0);

    final full = Fingerprint([
      0,
      0,
      0,
      0,
    ], Uint8List.fromList(List.filled(64, 255)));
    expect(Fingerprint.histogramDistance(a, full), 1.0);

    final halfHist = Uint8List(64);
    for (var i = 0; i < 32; i++) {
      halfHist[i] = 255;
    }
    final half = Fingerprint([0, 0, 0, 0], halfHist);
    expect(Fingerprint.histogramDistance(a, half), closeTo(0.5, 1e-9));
  });

  test('parse round-trips to strings', () {
    const phash =
        '1010101010101010101010101010101010101010101010101010101010101010';
    const dhash =
        '0101010101010101010101010101010101010101010101010101010101010101';
    final hist = 'ff' * 64;
    final fp = Fingerprint.parse(phash, dhash, hist);
    expect(fp.toPhashString(), phash);
    expect(fp.toDhashString(), dhash);
    expect(fp.toHistogramHex(), hist);
  });
}
