import 'dart:math' as math;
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

class ScanResult {
  final String cardUid;
  final String name;
  final String? collectorNumber;
  final String? setPrefix;
  final String? cardTreatment;
  final int? hp;
  final List<String> attacks;
  final bool autoCommit;
  final double confidence;

  const ScanResult({
    required this.cardUid,
    required this.name,
    this.collectorNumber,
    this.setPrefix,
    this.cardTreatment,
    this.hp,
    this.attacks = const [],
    this.autoCommit = true,
    this.confidence = 0.95,
  });

  static String generateUid(String name, String? collectorNumber, int? hp, List<String> attacks) {
    final cleanName = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '-');
    if (collectorNumber != null && collectorNumber.isNotEmpty) {
      final cleanNum = collectorNumber.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '-');
      return '${cleanName}_$cleanNum';
    }
    if (hp != null && attacks.isNotEmpty) {
      final cleanAttack = attacks.first.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '-');
      return '${cleanName}_${hp}_$cleanAttack';
    }
    return cleanName;
  }
}

class CardTextParserResult {
  final String? name;
  final String? collectorNumber;
  final int? hp;
  final List<String> attacks;
  final List<String> rawLines;

  const CardTextParserResult({
    this.name,
    this.collectorNumber,
    this.hp,
    this.attacks = const [],
    this.rawLines = const [],
  });

  bool get isValid => name != null && name!.isNotEmpty;

  String get key => '${name?.toLowerCase().trim() ?? ''}|${collectorNumber?.toLowerCase().trim() ?? ''}';
}

class CardTextParser {
  static final RegExp collectorNumberRegex = RegExp(
    r'\b([A-Z]{0,4}\s*\d{1,4}\s*/\s*[A-Z]{0,4}\s*\d{1,4}|(SWSH|SV|TG|GG|RC|SVP|SM|XY|BW|SL|H)\s*\d{1,4})\b',
    caseSensitive: false,
  );

  static final RegExp hpRegex = RegExp(r'\b(?:HP\s*(\d{2,3})|(\d{2,3})\s*HP)\b', caseSensitive: false);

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

  static String? sanitizeCollectorNumber(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final cleaned = raw.trim();
    final match = collectorNumberRegex.firstMatch(cleaned);
    if (match != null) {
      final sanitized = match.group(0)?.replaceAll(' ', '') ?? '';
      debugPrint('OCR Sanitizer -> Raw: "$raw" | Sanitized Collector No: "$sanitized"');
      return sanitized;
    }
    debugPrint('OCR Sanitizer -> Raw: "$raw" | Sanitized Collector No: null (Rejected as noise)');
    return null;
  }

  static CardTextParserResult parse(List<String> lines) {
    String? collectorNumber;
    String? name;
    int? hp;
    final List<String> attacks = [];

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (hp == null && hpRegex.hasMatch(line)) {
        final match = hpRegex.firstMatch(line);
        if (match != null) {
          final hpStr = match.group(1) ?? match.group(2);
          hp = int.tryParse(hpStr ?? '');
        }
      }

      if (collectorNumber == null && collectorNumberRegex.hasMatch(line)) {
        collectorNumber = sanitizeCollectorNumber(line);
        continue;
      }

      final lower = line.toLowerCase();
      if (noiseKeywords.any((kw) => lower.contains(kw))) {
        continue;
      }

      if (RegExp(r'\s+\d+$').hasMatch(line)) {
        final attackName = line.replaceAll(RegExp(r'\s+\d+$'), '').trim();
        if (attackName.length >= 3) {
          attacks.add(attackName);
        }
        continue;
      }

      final cleaned = cleanName(line);
      if (cleaned != null && cleaned.length >= 2 && name == null) {
        if (!RegExp(r'^\d+$').hasMatch(cleaned)) {
          name = cleaned;
        }
      }
    }

    return CardTextParserResult(
      name: name,
      collectorNumber: collectorNumber,
      hp: hp,
      attacks: attacks,
      rawLines: lines,
    );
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
  /// Instant scan lock on the very first valid parsed frame for maximum responsiveness over wireless/live camera streams.
  bool processFrame(CardTextParserResult result) {
    return result.isValid && result.name != null;
  }

  void reset() {}
}
