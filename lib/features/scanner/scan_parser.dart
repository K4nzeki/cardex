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

      // Skip lines that look like attacks ending with damage numbers (e.g. "Gnaw 10")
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
