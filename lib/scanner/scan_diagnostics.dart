import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/card_model.dart';
import 'art_cropper.dart';
import 'art_descriptor.dart';
import 'art_index.dart';
import 'card_detector.dart';
import 'card_recognizer.dart';
import 'card_text_parser.dart';
import 'fingerprint.dart';
import 'scanner_config.dart';

class ScanDiagnostics {
  static Future<String?> write({
    required cv.Mat still,
    required DetectionResult? detection,
    required String decision,
    required Map<String, int> timings,
    required List<ArtCandidate> candidates,
    required List<CardModel> candidateCards,
    required ScanResult result,
    required ParsedCardText? parsed,
    required bool ocrRan,
    required ArtLayout layout,
    required int orientation,
    required double similarity0,
    required double similarity180,
    required ArtDescriptor? descriptor,
    required Fingerprint? oldFingerprint,
    required Map<String, int> oldFingerprintDistances,
    cv.Mat? rectified,
    cv.Mat? artCrop,
    cv.Mat? artCrop180,
  }) async {
    if (!kDebugMode) return null;
    final root = Directory(
      '${(await getTemporaryDirectory()).path}/scan_debug',
    );
    await root.create(recursive: true);
    final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      ':',
      '-',
    );
    final folder = Directory('${root.path}/$timestamp');
    await folder.create();

    final stillWidth = still.width > 1280 ? 1280 : still.width;
    final stillHeight = still.height > 1280
        ? (still.height * stillWidth / still.width).round()
        : still.height;
    final stillResized = cv.resize(still, (
      stillWidth,
      stillHeight,
    ), interpolation: cv.INTER_AREA);
    try {
      cv.imwrite('${folder.path}/still.jpg', stillResized);
    } finally {
      stillResized.dispose();
    }
    if (rectified != null) {
      cv.imwrite('${folder.path}/rectified.png', rectified);
    }
    if (artCrop != null) {
      cv.imwrite('${folder.path}/art_crop.png', artCrop);
    }
    if (artCrop180 != null) {
      cv.imwrite('${folder.path}/art_crop_180.png', artCrop180);
    }

    final cardById = {for (final card in candidateCards) card.id: card};
    final top = <Map<String, Object?>>[];
    for (var i = 0; i < candidates.length && i < 10; i++) {
      final candidate = candidates[i];
      final card = cardById[candidate.cardId];
      top.add({
        'rank': i + 1,
        'cardId': candidate.cardId,
        'name': card?.displayName,
        'set': card?.setName,
        'number': card?.number,
        'artSimilarity': candidate.similarity,
        'pHashDistance': candidate.pHashDist,
        'dHashDistance': candidate.dHashDist,
        'colorDistance': candidate.colorDist,
        'keypointInliers': 0,
        'oldFingerprintDistance': oldFingerprintDistances[candidate.cardId],
      });
    }
    final best = candidates.isEmpty ? null : candidates.first;
    final second = candidates.length > 1 ? candidates[1] : null;
    final data = <String, Object?>{
      'images': {
        'still': 'still.jpg',
        'rectified': rectified == null ? null : 'rectified.png',
        'artCrop': artCrop == null ? null : 'art_crop.png',
        'artCrop180': artCrop180 == null ? null : 'art_crop_180.png',
      },
      'quadAndGates': {
        'quadInStillPixels': detection == null
            ? null
            : [
                for (final point in detection.quad)
                  {
                    'x': point.x * still.width,
                    'y': point.y * still.height,
                  },
              ],
        'passesGates': detection?.passesGates,
        'areaFraction': detection?.areaFrac,
        'rectifyShrink': ScannerConfig.kRectifyShrink,
        'layout': layout.name,
        'orientation': orientation,
        'similarity0': similarity0,
        'similarity180': similarity180,
      },
      'descriptor': {
        'pHash': descriptor?.phashHex,
        'dHash': descriptor?.dhashHex,
        'colorLayout': descriptor?.colorHex,
        'keypointCount': 0,
        'oldFingerprint': oldFingerprint == null
            ? null
            : '${oldFingerprint.toPhashString()}${oldFingerprint.toDhashString()}',
      },
      'topCandidates': top,
      'margin': best == null || second == null
          ? null
          : best.similarity - second.similarity,
      'decision': {
        'rule': decision,
        'thresholds': {
          'artMinSimilarity': ScannerConfig.kArtMinSimilarity,
          'artMargin': ScannerConfig.kArtMargin,
          'orientGap': ScannerConfig.kArtOrientGap,
          'tieBand': ScannerConfig.kArtTieBand,
        },
        'ocrRan': ocrRan,
        'ocrText': parsed?.toString(),
        'bestId': result.best?.id,
        'result': result.best == null ? 'list' : 'best',
      },
      'timingsMs': timings,
    };
    await File('${folder.path}/result.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await _retainLast20(root);

    final block = StringBuffer()
      ..writeln('[CardexScan] diagnostics=$folder')
      ..writeln(
        '[CardexScan] decision=$decision orientation=$orientation '
        'similarity0=${similarity0.toStringAsFixed(4)} '
        'similarity180=${similarity180.toStringAsFixed(4)} '
        'ocr=$ocrRan best=${result.best?.id ?? "list"}',
      )
      ..writeln(
        '[CardexScan] timings=${timings.entries.map((e) => '${e.key}=${e.value}ms').join(' ')}',
      );
    debugPrint(block.toString());
    return folder.path;
  }

  static Future<void> _retainLast20(Directory root) async {
    final folders = await root
        .list()
        .where((entry) => entry is Directory)
        .cast<Directory>()
        .toList();
    folders.sort((a, b) => a.path.compareTo(b.path));
    for (var i = 0; i < folders.length - 20; i++) {
      await folders[i].delete(recursive: true);
    }
  }
}
