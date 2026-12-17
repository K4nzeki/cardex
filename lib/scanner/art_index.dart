import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../data/db/card_art_database.dart';
import 'art_cropper.dart';
import 'art_descriptor.dart';
import 'scanner_config.dart';

typedef ArtCandidate = ({
  String cardId,
  ArtLayout layout,
  double similarity,
  int hashDist,
  int pHashDist,
  int dHashDist,
  double colorDist,
});

class ArtIndex {
  final List<String> ids;
  final Uint8List phashes;
  final Uint8List dhashes;
  final Uint8List colors;
  final List<ArtLayout> layouts;
  final bool isAvailable;

  const ArtIndex._({
    required this.ids,
    required this.phashes,
    required this.dhashes,
    required this.colors,
    required this.layouts,
    required this.isAvailable,
  });

  int get length => ids.length;

  static final _empty = ArtIndex._(
    ids: [],
    phashes: Uint8List(0),
    dhashes: Uint8List(0),
    colors: Uint8List(0),
    layouts: [],
    isAvailable: false,
  );

  static ArtIndex empty() => _empty;

  factory ArtIndex.fromDescriptors(
    List<String> ids,
    List<ArtLayout> layouts,
    List<ArtDescriptor> descriptors,
  ) {
    assert(ids.length == layouts.length);
    assert(ids.length == descriptors.length);
    final phashes = BytesBuilder(copy: false);
    final dhashes = BytesBuilder(copy: false);
    final colors = BytesBuilder(copy: false);
    for (final descriptor in descriptors) {
      phashes.add(descriptor.phash);
      dhashes.add(descriptor.dhash);
      colors.add(descriptor.color);
    }
    return ArtIndex._(
      ids: ids,
      phashes: phashes.toBytes(),
      dhashes: dhashes.toBytes(),
      colors: colors.toBytes(),
      layouts: layouts,
      isAvailable: ids.isNotEmpty,
    );
  }

  static Future<ArtIndex> load() async {
    final db = await CardArtDatabase.instance.database;
    if (db == null) return _empty;
    try {
      final meta = await db.query('meta');
      final values = <String, String>{
        for (final row in meta) row['key'] as String: row['value'] as String,
      };
      final config = jsonDecode(values['art_config'] ?? '{}');
      if (values['version'] != ScannerConfig.kArtVersion.toString() ||
          config is! Map ||
          config['artCanvasWidth'] != ScannerConfig.kArtCanvasWidth ||
          config['artCanvasHeight'] != ScannerConfig.kArtCanvasHeight ||
          config['phashSize'] != ScannerConfig.kArtPhashSize ||
          config['phashBlock'] != ScannerConfig.kArtPhashBlock ||
          config['dhashWidth'] != ScannerConfig.kArtDhashWidth ||
          config['dhashHeight'] != ScannerConfig.kArtDhashHeight ||
          config['colorWidth'] != ScannerConfig.kArtColorWidth ||
          config['colorHeight'] != ScannerConfig.kArtColorHeight ||
          config['claheClip'] != ScannerConfig.kArtClaheClip ||
          config['claheTile'] != ScannerConfig.kArtClaheTile ||
          config['glareThreshold'] != ScannerConfig.kArtGlareThreshold ||
          config['labEncoding'] != ScannerConfig.kArtLabEncoding ||
          config['emptyColorBinFill'] != ScannerConfig.kArtEmptyColorBinFill ||
          config['hashSimilarityWeight'] !=
              ScannerConfig.kArtHashSimilarityWeight ||
          config['colorSimilarityWeight'] !=
              ScannerConfig.kArtColorSimilarityWeight ||
          config['artMinSimilarity'] != ScannerConfig.kArtMinSimilarity ||
          config['artMargin'] != ScannerConfig.kArtMargin ||
          config['orientGap'] != ScannerConfig.kArtOrientGap ||
          config['artTieBand'] != ScannerConfig.kArtTieBand ||
          config['rectifyShrink'] != ScannerConfig.kRectifyShrink) {
        debugPrint(
          '[CardexScan] art database version/config mismatch '
          '(dbVersion=${values['version']}, '
          'appVersion=${ScannerConfig.kArtVersion}); art matching disabled',
        );
        return _empty;
      }
      final rows = await db.query(
        'art',
        columns: ['card_id', 'layout', 'phash', 'dhash', 'color'],
        orderBy: 'card_id',
      );
      final ids = <String>[];
      final phashes = BytesBuilder(copy: false);
      final dhashes = BytesBuilder(copy: false);
      final colors = BytesBuilder(copy: false);
      final layouts = <ArtLayout>[];
      for (final row in rows) {
        final p = row['phash'];
        final d = row['dhash'];
        final c = row['color'];
        if (p is! Uint8List ||
            d is! Uint8List ||
            c is! Uint8List ||
            p.length != 8 ||
            d.length != 8 ||
            c.length != 48) {
          continue;
        }
        ids.add(row['card_id'] as String);
        phashes.add(p);
        dhashes.add(d);
        colors.add(c);
        layouts.add(ArtLayoutValue.fromValue(row['layout'] as int));
      }
      return ArtIndex._(
        ids: ids,
        phashes: phashes.toBytes(),
        dhashes: dhashes.toBytes(),
        colors: colors.toBytes(),
        layouts: layouts,
        isAvailable: ids.isNotEmpty,
      );
    } catch (error) {
      debugPrint('[CardexScan] art database unavailable: $error');
      return _empty;
    }
  }

  List<ArtCandidate> topK(
    ArtDescriptor query, {
    int k = 30,
    ArtLayout? layout,
  }) {
    if (!isAvailable || k <= 0) return const [];
    final candidates = <ArtCandidate>[];
    for (var i = 0; i < length; i++) {
      if (layout != null && layouts[i] != layout) continue;
      final pBase = i * 8;
      final cBase = i * 48;
      var pHashDist = 0;
      var dHashDist = 0;
      for (var j = 0; j < 8; j++) {
        var xor = phashes[pBase + j] ^ query.phash[j];
        while (xor != 0) {
          xor &= xor - 1;
          pHashDist++;
        }
        xor = dhashes[pBase + j] ^ query.dhash[j];
        while (xor != 0) {
          xor &= xor - 1;
          dHashDist++;
        }
      }
      final hashDist = pHashDist + dHashDist;
      var colorSum = 0;
      for (var j = 0; j < 48; j++) {
        colorSum += (colors[cBase + j] - query.color[j]).abs();
      }
      final colorDist = colorSum / (48 * 255);
      final similarity =
          1 -
          ScannerConfig.kArtHashSimilarityWeight * hashDist / 128 -
          ScannerConfig.kArtColorSimilarityWeight * colorDist;
      final candidate = (
        cardId: ids[i],
        layout: layouts[i],
        similarity: similarity,
        hashDist: hashDist,
        pHashDist: pHashDist,
        dHashDist: dHashDist,
        colorDist: colorDist,
      );
      if (candidates.length == k &&
          _compareCandidates(candidate, candidates.last) >= 0) {
        continue;
      }
      var low = 0;
      var high = candidates.length;
      while (low < high) {
        final middle = (low + high) ~/ 2;
        if (_compareCandidates(candidate, candidates[middle]) < 0) {
          high = middle;
        } else {
          low = middle + 1;
        }
      }
      candidates.insert(low, candidate);
      if (candidates.length > k) candidates.removeLast();
    }
    return List<ArtCandidate>.unmodifiable(candidates);
  }

  static int _compareCandidates(ArtCandidate a, ArtCandidate b) {
    final bySimilarity = b.similarity.compareTo(a.similarity);
    return bySimilarity != 0 ? bySimilarity : a.cardId.compareTo(b.cardId);
  }
}
