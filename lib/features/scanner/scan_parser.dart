import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

class StageLatencyMetrics {
  final int sharpnessCheckMs;
  final int objectDetectionOcrMs;
  final int visionApiMs;
  final int totalMs;

  const StageLatencyMetrics({
    this.sharpnessCheckMs = 0,
    this.objectDetectionOcrMs = 0,
    this.visionApiMs = 0,
    this.totalMs = 0,
  });

  @override
  String toString() => 'Latency [Sharpness: ${sharpnessCheckMs}ms | OCR/Detection: ${objectDetectionOcrMs}ms | VisionAPI: ${visionApiMs}ms | Total: ${totalMs}ms]';
}

class ImageSharpnessEvaluator {
  /// Computes a fast Laplacian variance or edge gradient score from Y plane bytes.
  static double computeLaplacianVariance(Uint8List yBytes, int width, int height) {
    if (yBytes.isEmpty || width <= 2 || height <= 2) return 0.0;

    double sum = 0.0;
    double sumSq = 0.0;
    int count = 0;

    // Subsample step for speed
    const step = 4;
    for (int y = 1; y < height - 1; y += step) {
      final rowOffset = y * width;
      for (int x = 1; x < width - 1; x += step) {
        final idx = rowOffset + x;
        final center = yBytes[idx];
        final top = yBytes[idx - width];
        final bottom = yBytes[idx + width];
        final left = yBytes[idx - 1];
        final right = yBytes[idx + 1];

        // Laplacian kernel approximation: 4 * center - (top + bottom + left + right)
        final laplacian = (4 * center - top - bottom - left - right).abs().toDouble();
        sum += laplacian;
        sumSq += laplacian * laplacian;
        count++;
      }
    }

    if (count == 0) return 0.0;
    final mean = sum / count;
    final variance = (sumSq / count) - (mean * mean);
    return variance > 0 ? variance : 0.0;
  }
}

class BoundingBoxOverlapHelper {
  /// Computes Intersection over Union (IoU) between two bounding boxes [left, top, right, bottom].
  static double computeIoU(List<double> boxA, List<double> boxB) {
    final xA = math.max(boxA[0], boxB[0]);
    final yA = math.max(boxA[1], boxB[1]);
    final xB = math.min(boxA[2], boxB[2]);
    final yB = math.min(boxA[3], boxB[3]);

    final interArea = math.max(0.0, xB - xA) * math.max(0.0, yB - yA);
    if (interArea <= 0) return 0.0;

    final boxAArea = (boxA[2] - boxA[0]) * (boxA[3] - boxA[1]);
    final boxBArea = (boxB[2] - boxB[0]) * (boxB[3] - boxB[1]);

    final unionArea = boxAArea + boxBArea - interArea;
    if (unionArea <= 0) return 0.0;

    return interArea / unionArea;
  }
}

class CardTextParserResult {
  final String? name;
  final String? collectorNumber;
  final List<String> rawLines;

  const CardTextParserResult({this.name, this.collectorNumber, this.rawLines = const []});

  bool get isValid => name != null && name!.isNotEmpty;

  String get key => '${name?.toLowerCase().trim() ?? ''}|${collectorNumber?.toLowerCase().trim() ?? ''}';
}

class CardTextParser {
  static final RegExp collectorNumberRegex = RegExp(
    r'\b([A-Z]{0,3}\s*\d{1,3}\s*/\s*[A-Z]{0,3}\s*\d{1,3}|SWSH\s*\d{1,3}|SV\s*\d{1,3}|PROMO\s+\d+)\b',
    caseSensitive: false,
  );

  static final List<String> noiseKeywords = [
    'evolves from',
    'trainer',
    'supporter',
    'item',
    'stadium',
    'retreat',
    'weakness',
    'resistance',
    'illus',
    '©',
    'rule',
    'basic',
    'stage',
    'pokemon',
    'ability',
  ];

  static CardTextParserResult parse(List<String> lines) {
    String? collectorNumber;
    String? name;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (collectorNumber == null && collectorNumberRegex.hasMatch(line)) {
        final match = collectorNumberRegex.firstMatch(line)?.group(0);
        if (match != null) {
          collectorNumber = match.replaceAll(' ', '');
        }
        continue;
      }

      final lower = line.toLowerCase();
      if (noiseKeywords.any((kw) => lower.contains(kw))) {
        continue;
      }

      if (RegExp(r'\s+\d+$').hasMatch(line)) {
        continue;
      }

      final cleaned = cleanName(line);
      if (cleaned != null && cleaned.length >= 2 && name == null) {
        if (!RegExp(r'^\d+$').hasMatch(cleaned)) {
          name = cleaned;
        }
      }
    }

    return CardTextParserResult(name: name, collectorNumber: collectorNumber, rawLines: lines);
  }

  static String? cleanName(String text) {
    var s = text;
    s = s.replaceAll(RegExp(r'\b(Basic|Stage\s*1|Stage\s*2|RESTORED)\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\bHP\s*\d+\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\b\d+\s*HP\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r"[^a-zA-ZÀ-ÿ0-9\s\-.'vVxXgG]"), '');
    s = s.trim();
    if (s.isEmpty) return null;
    return s;
  }
}

class ScanLockDetector {
  final List<String> _history = [];
  final int windowSize = 3;
  final int requiredMatches = 2;

  bool processFrame(CardTextParserResult result) {
    if (!result.isValid || result.name == null) {
      _history.clear();
      return false;
    }

    final normalizedName = result.name!.toLowerCase().trim();
    _history.add(normalizedName);
    if (_history.length > windowSize) {
      _history.removeAt(0);
    }

    final matches = _history.where((name) => name == normalizedName).length;
    if (matches >= requiredMatches) {
      _history.clear();
      return true;
    }

    return false;
  }

  void reset() {
    _history.clear();
  }
}
