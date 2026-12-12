import 'dart:math' as math;
import 'package:flutter/foundation.dart';

class StageLatencyMetrics {
  final int sharpnessCheckMs;
  final int ocrMs;
  final int visionApiMs;
  final int totalMs;

  const StageLatencyMetrics({
    this.sharpnessCheckMs = 0,
    this.ocrMs = 0,
    this.visionApiMs = 0,
    this.totalMs = 0,
  });

  @override
  String toString() => 'Latency [Sharpness: ${sharpnessCheckMs}ms | OCR: ${ocrMs}ms | VisionAPI: ${visionApiMs}ms | Total: ${totalMs}ms]';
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

class CardCandidate {
  final String id;
  final String name;
  final String? localId;
  final int? hp;
  final List<String> abilities;
  final List<String> attacks;
  final Map<String, dynamic> rawData;

  const CardCandidate({
    required this.id,
    required this.name,
    this.localId,
    this.hp,
    this.abilities = const [],
    this.attacks = const [],
    required this.rawData,
  });

  factory CardCandidate.fromMap(Map<String, dynamic> map) {
    final List<String> abs = [];
    if (map['abilities'] is List) {
      for (final a in map['abilities']) {
        if (a is Map && a['name'] != null) {
          abs.add(a['name'].toString());
        } else if (a is String) {
          abs.add(a);
        }
      }
    }
    final List<String> atts = [];
    if (map['attacks'] is List) {
      for (final at in map['attacks']) {
        if (at is Map && at['name'] != null) {
          atts.add(at['name'].toString());
        } else if (at is String) {
          atts.add(at);
        }
      }
    }

    final rawLocalId = map['localId']?.toString() ?? map['id']?.toString().split('-').last;

    return CardCandidate(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      localId: rawLocalId,
      hp: map['hp'] is int ? map['hp'] : int.tryParse(map['hp']?.toString() ?? ''),
      abilities: abs,
      attacks: atts,
      rawData: map,
    );
  }
}

String? normalizeCardNumber(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final left = raw.toUpperCase().split('/').first.replaceAll(RegExp(r'[\s-]'), '');
  final match = RegExp(r'^([A-Z]*)0*([0-9]+[A-Z]?)$').firstMatch(left);
  if (match == null) return left;
  return '${match.group(1)}${match.group(2)}';
}

/// Same normalized number, or same digits when only one side has a set/promo prefix:
/// the print reads "SVP 001" while TCGdex stores that card as "001".
bool cardNumbersMatch(String a, String b) {
  if (a == b) return true;
  final pa = RegExp(r'^[A-Z]*').stringMatch(a)!;
  final pb = RegExp(r'^[A-Z]*').stringMatch(b)!;
  return (pa.isEmpty || pb.isEmpty) && a.substring(pa.length) == b.substring(pb.length);
}

CardCandidate? findBestCardMatch(
    List<CardCandidate> candidates, {
      String? scannedName,
      required String? scannedNumber,
      required int? scannedHp,
      required List<String> scannedAbilitiesOrAttacks,
    }) {
  if (candidates.isEmpty) return null;

  final normScanNum = normalizeCardNumber(scannedNumber);
  final normMoves = scannedAbilitiesOrAttacks.map((s) => s.toLowerCase().trim()).toSet();
  final normScanName = normalizeCardName(scannedName);

  CardCandidate? best;
  int bestScore = -1;
  var bestCount = 0;
  var matchingNameCount = 0;

  for (final card in candidates) {
    if (normScanName != null && !namesMatch(card.name, scannedName)) {
      continue;
    }
    matchingNameCount++;

    final normCardNum = normalizeCardNumber(card.localId);
    final hasScanNum = normScanNum != null && normScanNum.isNotEmpty;
    if (hasScanNum && (normCardNum == null || !cardNumbersMatch(normCardNum, normScanNum))) {
      continue;
    }

    int score = 0;

    if (hasScanNum) {
      score += normCardNum == normScanNum ? 100 : 90; // exact prefix beats prefix-less
    }

    final cardMoveNames = {
      ...card.abilities.map((a) => a.toLowerCase().trim()),
      ...card.attacks.map((a) => a.toLowerCase().trim()),
    };
    final overlap = cardMoveNames.intersection(normMoves).length;
    score += overlap * 40;

    if (scannedHp != null && card.hp == scannedHp) {
      score += 15;
    }

    if (score > bestScore) {
      bestScore = score;
      best = card;
      bestCount = 1;
    } else if (score == bestScore) {
      bestCount++;
    }
  }

  if (best == null || bestCount != 1) return null;

  final bestNum = normalizeCardNumber(best.localId);
  final hasExactNumber = normScanNum != null &&
      normScanNum.isNotEmpty &&
      bestNum != null &&
      cardNumbersMatch(bestNum, normScanNum);
  final bestMoves = {
    ...best.abilities.map((a) => a.toLowerCase().trim()),
    ...best.attacks.map((a) => a.toLowerCase().trim()),
  };
  final hasMoveEvidence = normMoves.isNotEmpty && bestMoves.intersection(normMoves).isNotEmpty;
  // Fuzzy (typo-tolerant) name hits need a number or move to back them up.
  final hasUniqueNameEvidence = normScanName != null &&
      matchingNameCount == 1 &&
      normalizeCardName(best.name) == normScanName;

  return hasExactNumber || hasMoveEvidence || hasUniqueNameEvidence ? best : null;
}

/// TCGdex list results carry no attacks/HP; once full details are fetched, keep only the
/// candidates that agree best with the attack/ability names and HP read from the card.
/// Returns [detailed] unchanged when nothing agrees, so the caller can still ask the user.
List<CardCandidate> narrowByDetails(
    List<CardCandidate> detailed, {
      int? scannedHp,
      required List<String> scannedMoves,
    }) {
  if (detailed.length < 2) return detailed;
  int scoreOf(CardCandidate c) {
    var s = 0;
    final moves = [...c.abilities, ...c.attacks];
    for (final m in scannedMoves) {
      if (moves.any((cm) => namesMatch(cm, m))) s += 40;
    }
    if (scannedHp != null && c.hp == scannedHp) s += 15;
    return s;
  }

  final scores = [for (final c in detailed) scoreOf(c)];
  final top = scores.reduce(math.max);
  if (top == 0) return detailed;
  return [
    for (var i = 0; i < detailed.length; i++)
      if (scores[i] == top) detailed[i],
  ];
}

String? normalizeCardName(String? name) {
  if (name == null || name.trim().isEmpty) return null;
  return name
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-zA-ZÀ-ÿ0-9]"), '')
      .trim();
}

int editDistance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = math.min(
        math.min(cur[j - 1], prev[j]) + 1,
        prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Typo-tolerant name compare: 1 edit allowed, 2 for names longer than 10 chars.
/// Uses the shorter name's length so "Charizard" never matches "Charizard ex".
bool namesMatch(String? a, String? b) {
  final x = normalizeCardName(a);
  final y = normalizeCardName(b);
  if (x == null || y == null) return false;
  return editDistance(x, y) <= (math.min(x.length, y.length) > 10 ? 2 : 1);
}

const _regionalPrefixes = {'alolan', 'galarian', 'hisuisan', 'hisuian', 'paldean', 'radiant', 'shiny', 'mega', 'm'};

bool isRegionalPrefixOnly(String name) {
  final norm = normalizeCardName(name);
  if (norm == null) return false;
  return _regionalPrefixes.contains(norm);
}

bool isSuffixOnly(String text) {
  final cleaned = text.trim().toUpperCase().replaceAll('-', '');
  return const {'VMAX', 'VSTAR', 'VUNION', 'EX', 'GX', 'V', 'BREAK', 'TAG TEAM'}.contains(cleaned);
}

/// Alternate spellings to query when the printed name is not in TCGdex as-is.
List<String> nameVariants(String name) {
  final noPrefix = name.replaceFirst(
    RegExp(r'^(Alolan|Galarian|Hisuian|Paldean|Radiant|Shiny|Mega|M)\s+', caseSensitive: false),
    '',
  );
  final noSuffix = name.replaceFirst(
    RegExp(r'[\s-]+(ex|GX|V|VMAX|VSTAR|V-UNION|BREAK)$', caseSensitive: false),
    '',
  );
  final baseName = noPrefix.replaceFirst(
    RegExp(r'[\s-]+(ex|GX|V|VMAX|VSTAR|V-UNION|BREAK)$', caseSensitive: false),
    '',
  );
  return {
    name,
    noPrefix,
    noSuffix,
    baseName,
    if (baseName == noPrefix) '$noPrefix ex',
  }.where((s) => s.isNotEmpty).toList();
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

  bool get isValid => name != null && name!.isNotEmpty && !isRegionalPrefixOnly(name!);

  String get key => '${name?.toLowerCase().trim() ?? ''}|${collectorNumber?.toLowerCase().trim() ?? ''}';
}

class CardTextParser {
  /// Printed set/promo prefixes that may stand in front of a number (SWSH123, SVP 001, GG04, TG12).
  /// Longest first so SVP/SWSH win over SV/SM; no generic letters, or "Gnaw 10" would read as a number.
  static const _setPrefixes = 'SWSH|SVP|HGSS|SMP|XYP|BWP|SV|SM|XY|BW|DP|NP|SL|TG|GG|RC';

  static final RegExp collectorNumberRegex = RegExp(
    '\\b([A-Z]{0,4}\\s*\\d{1,4}\\s*/\\s*[A-Z]{0,4}\\s*\\d{1,4}|(?:$_setPrefixes|H)[\\s-]*\\d{1,4})\\b',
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
    'pokemon', // matched after accent strip, so Pokémon too
    'ability',
  ];

  static bool _isCollectorCandidate(String line) {
    if (line.contains('/')) return true;
    return collectorNumberRegex.hasMatch(line);
  }

  static String? sanitizeCollectorNumber(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;

    // Clean read first (token must start clean, so damaged "o09"/"sVI17" still get repaired): the repair steps below can glue stray symbol digits onto the number
    // (e.g. "E 6 009/163" -> "6009/163").
    // (?![\dOol]): a trailing misread 0/1 ("GG7O") must fall through to the repair path, not match "GG7".
    final direct = RegExp(
      '(?<!\\S)((?:$_setPrefixes)?\\d{1,4})\\s*/\\s*((?:$_setPrefixes)?\\d{1,4})(?![\\dOol])',
      caseSensitive: false,
    ).firstMatch(raw);
    if (direct != null) return '${direct.group(1)}/${direct.group(2)}'.toUpperCase();

    var cleaned = raw.trim();

    // Strip regulation mark or OCR noise prefix (e.g. E, D, F, G, I, MW, M, MM, W) before numbers or set codes
    cleaned = cleaned.replaceFirst(
      RegExp('^(?:[A-G]|I|MW|MM|M|W)\\s*(?=[oO0-9]|$_setPrefixes)', caseSensitive: false),
      '',
    );

    // Convert OCR 'o' or 'O' to '0' when adjacent to digits or slashes
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'([oO]+(?=\d)|(?<=\d)[oO]+|(?<=/)[oO]+|([oO]+(?=/)))'),
          (m) => '0' * m.group(0)!.length,
    );

    // Fix OCR 'l' or 'I' after set prefix or inside digits (e.g. sVI17 -> sV117)
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'(?<=[A-Za-z0-9])[lI](?=\d)|(?<=\d)l(?![A-Za-z])'), // also a trailing "SVP00l"
          (_) => '1',
    );

    // Remove spaces within digit sequences around slash (e.g. "1 63" -> "163")
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'(?<=\d|\b[oO0-9]+)\s+(?=\d)'),
          (_) => '',
    );

    final match = collectorNumberRegex.firstMatch(cleaned);
    if (match != null) {
      var sanitized = match.group(0)!.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
      sanitized = sanitized.replaceFirst(RegExp(r'^SV[IL](?=\d)'), 'SV1');
      sanitized = sanitized.replaceFirst(RegExp(r'^[A-GI](?=\d{3,4}/\d{3,4})'), '');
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

      if (collectorNumber == null && _isCollectorCandidate(line)) {
        final sanitizedNum = sanitizeCollectorNumber(line);
        if (sanitizedNum != null) {
          collectorNumber = sanitizedNum;
          continue;
        }
      }

      final lower = line.toLowerCase().replaceAll('é', 'e');
      if (noiseKeywords.any((kw) => lower.contains(kw))) {
        continue;
      }

      if (!hpRegex.hasMatch(line) && RegExp(r'\s+\d+$').hasMatch(line)) {
        final attackName = line.replaceAll(RegExp(r'\s+\d+$'), '').trim();
        if (attackName.length >= 3) {
          attacks.add(attackName);
        }
        continue;
      }

      // HP read without its "HP" label, glued to the name ("VaX330"): keep it when it looks like an HP value.
      if (hp == null) {
        final glued = int.tryParse(RegExp(r'(?<=[A-Za-z])(\d{2,3})$').firstMatch(line)?.group(1) ?? '');
        if (glued != null && glued >= 30 && glued <= 340 && glued % 10 == 0) hp = glued;
      }

      final cleaned = cleanName(line);
      if (cleaned != null && cleaned.length >= 2) {
        if (!RegExp(r'^\d+$').hasMatch(cleaned)) {
          if (name == null) {
            name = cleaned;
          } else if (isRegionalPrefixOnly(name)) {
            name = '$name $cleaned';
          } else if (isSuffixOnly(cleaned) && !_endsWithSuffix(name, cleaned)) {
            name = '$name $cleaned';
          }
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

  /// True when the name already ends with [suffix] (a repaired "VMAX" must not get a second one).
  static bool _endsWithSuffix(String name, String suffix) =>
      name.split(' ').last.toUpperCase().replaceAll('-', '') == suffix.toUpperCase().replaceAll('-', '');

  static String? cleanName(String text) {
    var s = text;
    s = s.replaceAll(RegExp(r'\b(Basic|Stage\s*1|Stage\s*2|RESTORED)\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\b(\d+\s*HP|HP\s*\d*)\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r"[^a-zA-ZÀ-ÿ0-9\s\-.'vVxXgG]"), '');
    s = s.replaceAll(RegExp(r'\s+\d+$'), '').trim(); // stray HP digits; "Porygon2" has no space so survives
    s = s.replaceAll(RegExp(r"^[\-.'\s]+|[\-'\s]+$|\s\.+$"), ''); // glare specks around the name
    s = repairOcrName(s);
    if (s.isEmpty) return null;
    return s;
  }
}

/// Repairs common foil/glare OCR damage in a card name so TCGdex can find it:
/// "NAY CentiskorchWMAX" -> "Centiskorch VMAX" (junk caps prefix, V read as W, glued suffix).
/// Also fixes VSTAR, V-UNION, GX, ex, BREAK and MEGA: glued, split ("V MAX"), or wrong-cased.
String repairOcrName(String name) {
  var s = name;
  // HP digits glued to the last word ("VaX330"); one digit stays for names like "Porygon2".
  s = s.replaceFirst(RegExp(r'(?<=[A-Za-z])\d{2,3}$'), '');
  // Damaged VMAX token: "Charizard VaX" -> "Charizard VMAX" (V, one or two junk letters, X).
  s = s.replaceFirst(RegExp(r'(?<=\s)V[A-Za-z]{1,2}X$'), 'VMAX');
  // Glued suffix, V possibly misread as W, any case: "CentiskorchWMAX", "Mewtwovmax" -> "... VMAX".
  s = s.replaceAllMapped(RegExp(r'(?<=[a-z])[VvWw]\s?(MAX|max|Max|STAR|star|Star)\b'), (m) => ' V${m[1]!.toUpperCase()}');
  // Standalone or split: "WMAX", "V MAX", "Vmax", "V STAR" -> "VMAX" / "VSTAR".
  s = s.replaceAllMapped(RegExp(r'\b[VvWw]\s?(MAX|max|Max|STAR|star|Star)\b'), (m) => 'V${m[1]!.toUpperCase()}');
  s = s.replaceAllMapped(RegExp(r'(?<=[a-z])-(?=V(?:MAX|STAR)\b)'), (_) => ' '); // "Mewtwo-VMAX"
  s = s.replaceAll(RegExp(r'(?<=[a-z])V[\s-]?UNION\b'), ' V-UNION'); // "ZacianV-UNION"
  s = s.replaceAll(RegExp(r'\bV[\s-]?UNION\b', caseSensitive: false), 'V-UNION');
  // Glued GX / EX / V / BREAK ("PikachuGX", "ZacianV", "GreninjaBREAK"); the hyphenated form "Mewtwo-EX" is left alone.
  s = s.replaceAllMapped(RegExp(r'(?<=[a-z])(GX|EX|V|BREAK)\b'), (m) => ' ${m[1]}');
  // Glued lowercase "ex" only after a long lowercase run, so real names are not cut ("Charizardex").
  s = s.replaceAllMapped(RegExp(r'(?<=[a-z]{4})ex\b'), (_) => ' ex');
  // Wrong case: "Ex" -> "ex" (modern suffix), "gx"/"Gx" -> "GX", "Break" -> "BREAK".
  s = s.replaceAll(RegExp(r'\bEx\b'), 'ex');
  s = s.replaceAll(RegExp(r'\b(?:gx|Gx|gX)\b'), 'GX');
  s = s.replaceAll(RegExp(r'(?<=\s)(?:Break|break)$'), 'BREAK');
  // "MEGA Charizard X ex": keep MEGA as a word, not as junk caps.
  s = s.replaceAllMapped(RegExp(r'\bMEGA(?=\s+[A-Z])'), (_) => 'Mega');
  // Stray all-caps junk in front of the real name (needs a Capitalised word after it).
  s = s.replaceFirst(RegExp(r'^(?:[A-Z]{2,4}\s+)+(?=[A-Z][a-z])'), '');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// True when some OCR token is (nearly) the longest word of [name], so a vision read
/// of that name is backed by what the on-device OCR actually saw on the card.
bool ocrMentionsName(String name, List<String> lines) {
  final words = name
      .split(RegExp(r'\s+'))
      .map((w) => normalizeCardName(w) ?? '')
      .where((w) => w.length >= 4)
      .toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  if (words.isEmpty) return false;
  final target = words.first;
  final allowed = target.length > 7 ? 2 : 1;
  for (final line in lines) {
    for (final token in line.split(RegExp(r'\s+'))) {
      final t = normalizeCardName(token);
      if (t != null && t.length >= 4 && editDistance(t, target) <= allowed) return true;
    }
  }
  return false;
}

/// A single vision read can hallucinate a different card, so it only counts when it is
/// corroborated: it agrees with the OCR name, or (when OCR found no name) the OCR text
/// mentions it, or a second vision read returned the same name.
bool visionReadIsTrusted({
  required CardTextParserResult ocr,
  required CardTextParserResult vision,
  required List<String> lines,
  required bool repeatedRead,
}) {
  if (!vision.isValid) return false;
  if (ocr.isValid) {
    final repaired = repairOcrName(ocr.name!);
    return namesMatch(repaired, vision.name) ||
        namesMatch(ocr.name, vision.name) ||
        ocrMentionsName(vision.name!, lines);
  }
  return repeatedRead || ocrMentionsName(vision.name!, lines);
}

class ScanLockDetector {
  final List<CardTextParserResult?> _recent = []; // null = frame without a valid name

  bool processFrame(CardTextParserResult result) {
    _recent.add(result.isValid ? result : null);
    if (_recent.length > 5) _recent.removeAt(0);

    final key = result.isValid ? normalizeCardName(result.name) : null;
    return key != null && _sameCard(key).length >= 3;
  }

  /// Fields voted across the recent frames that show the newest frame's card, so one frame
  /// with a missing or misread number, HP or attack no longer decides the scan.
  CardTextParserResult? get consensus {
    final latest = _recent.isEmpty ? null : _recent.last;
    final key = latest == null ? null : normalizeCardName(latest.name);
    if (latest == null || key == null) return null;
    final frames = _sameCard(key);

    // Number: vote on the normalized number, then keep the longest read of it (it may carry "/122").
    final numKey = _mode(frames.map((r) => normalizeCardNumber(r.collectorNumber)));
    String? number;
    for (final r in frames) {
      final raw = r.collectorNumber;
      if (numKey == null || raw == null || normalizeCardNumber(raw) != numKey) continue;
      if (number == null || raw.length >= number.length) number = raw;
    }

    // Attacks: only names read in at least two frames; the newest frame's list if none qualify.
    final counts = <String, int>{};
    final shown = <String, String>{};
    for (final r in frames) {
      for (final a in r.attacks) {
        final k = normalizeCardName(a);
        if (k == null) continue;
        counts[k] = (counts[k] ?? 0) + 1;
        shown.putIfAbsent(k, () => a);
      }
    }
    final agreed = [for (final e in counts.entries) if (e.value >= 2) shown[e.key]!];

    return CardTextParserResult(
      name: _mode(frames.map((r) => r.name)),
      collectorNumber: number,
      hp: _mode(frames.map((r) => r.hp)),
      attacks: agreed.isEmpty ? latest.attacks : agreed,
      rawLines: latest.rawLines,
    );
  }

  List<CardTextParserResult> _sameCard(String key) => [
    for (final r in _recent)
      if (r != null && normalizeCardName(r.name) == key) r,
  ];

  /// Most frequent non-null value; the newest wins a tie.
  static T? _mode<T>(Iterable<T?> values) {
    final counts = <T, int>{};
    T? best;
    var bestCount = 0;
    for (final v in values) {
      if (v == null) continue;
      final n = counts[v] = (counts[v] ?? 0) + 1;
      if (n >= bestCount) {
        best = v;
        bestCount = n;
      }
    }
    return best;
  }

  void reset() => _recent.clear();
}