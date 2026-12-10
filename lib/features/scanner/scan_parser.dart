class CardTextParserResult {
  final String? name;
  final String? collectorNumber;
  final List<String> rawLines;

  const CardTextParserResult({this.name, this.collectorNumber, this.rawLines = const []});

  bool get isValid =>
      (collectorNumber != null && collectorNumber!.isNotEmpty) ||
      (name != null && name!.isNotEmpty);

  String get key => '${name?.toLowerCase().trim() ?? ''}|${collectorNumber?.toLowerCase().trim() ?? ''}';
}

class CardTextParser {
  static final RegExp collectorNumberRegex = RegExp(
    r'\b(\d{1,3}\s*/\s*\d{1,3}|SWSH\s*\d{1,3}|SV\s*\d{1,3}|PROMO\s*\d*)\b',
    caseSensitive: false,
  );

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
      } else if (name == null) {
        final lower = line.toLowerCase();
        if (lower.contains('basic') || lower.contains('stage') || lower.contains('pokemon')) {
          continue;
        }
        final cleaned = cleanName(line);
        if (cleaned != null && cleaned.length >= 2) {
          name = cleaned;
        }
      }
    }

    // Fallback name if we found collector number but no name: use first non-empty line
    if (name == null && collectorNumber != null && lines.isNotEmpty) {
      for (final l in lines) {
        final cleaned = cleanName(l);
        if (cleaned != null && cleaned.length >= 2 && !collectorNumberRegex.hasMatch(cleaned)) {
          name = cleaned;
          break;
        }
      }
    }

    return CardTextParserResult(name: name, collectorNumber: collectorNumber, rawLines: lines);
  }

  static String? cleanName(String text) {
    var s = text;
    s = s.replaceAll(RegExp(r'\b(Basic|Stage\s*1|Stage\s*2|VMAX|VSTAR|MEGA|RESTORED)\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\bHP\s*\d+\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\b\d+\s*HP\b', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\d+'), '');
    s = s.replaceAll(RegExp(r"[^a-zA-Z0-9\s\-\.']"), '');
    s = s.trim();
    if (s.isEmpty) return null;
    return s;
  }
}

class ScanLockDetector {
  String? _previousKey;

  bool processFrame(CardTextParserResult result) {
    if (!result.isValid) {
      _previousKey = null;
      return false;
    }

    final currentKey = result.key;
    if (_previousKey != null && _previousKey == currentKey) {
      _previousKey = null; // Lock triggered! Reset state
      return true;
    } else {
      _previousKey = currentKey;
      return false;
    }
  }

  void reset() {
    _previousKey = null;
  }
}
