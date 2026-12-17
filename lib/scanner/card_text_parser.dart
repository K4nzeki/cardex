import '../core/text_normalizer.dart';

/// Parsed collector text from OCR strips (JOB 4).
class ParsedCardText {
  /// Printed collector number digits (leading zeros stripped), e.g. "25".
  final String? number;

  /// Denominator of "025/165", e.g. 165.
  final int? printedTotal;

  /// Full printed fraction text, e.g. "025/165" (for display/debug).
  final String? numberText;

  /// Printed set-code letters near the number, e.g. "SVI", "PAF".
  final String? setCode;

  /// Longest letters-only top-strip line, normalized.
  final String? nameGuess;

  /// HP read from the nameplate strip (e.g. "100"), or null.
  final int? hp;

  const ParsedCardText({
    this.number,
    this.printedTotal,
    this.numberText,
    this.setCode,
    this.nameGuess,
    this.hp,
  });

  bool get isEmpty => number == null && setCode == null && nameGuess == null;

  @override
  String toString() =>
      'ParsedCardText(number: $numberText, total: $printedTotal, set: $setCode, name: $nameGuess)';
}

/// Pure-Dart OCR text parsing for card strips.
///
/// Bottom strip carries the collector number (+ printed total / set
/// code); top strip carries the card name. OCR mistakes (`O`↔`0`,
/// `l`/`I`↔`1`, stray spaces) are fixed digit-wise before matching.
abstract final class CardTextParser {
  static const _stageWords = {
    'basic',
    'stage',
    'stage1',
    'stage2',
    'stage3',
    'evolves',
    'from',
  };

  /// FRACTION with optional lettered prefix, e.g. SV110/SV122, TG05/TG30.
  /// The prefix groups exclude I/O/l (OCR digit confusions) so
  /// "025/I65" reads the denominator as 165, not "I" + 65.
  static final _fractionLettered = RegExp(
    r'(?<![A-Za-z])([A-HJ-NP-Za-km-z]{0,3})\s*([0-9OoIl|]{1,4})\s*/\s*([A-HJ-NP-Za-km-z]{0,3})\s*([0-9OoIl|]{1,4})',
  );

  /// Bare number without denominator, e.g. SWSH123, SVP 045, 025.
  static final _bareNumber = RegExp(r'(?:^|[^0-9])([0-9OoIl|]{2,4})(?![0-9])');

  /// Set-code candidate: 2–4 uppercase letters anywhere in bottom text.
  static final _setCodeCand = RegExp(r'\b([A-Z]{2,4})\b');

  /// Fixes common OCR digit confusions.
  static String _fixDigits(String s) => s
      .replaceAll('O', '0')
      .replaceAll('o', '0')
      .replaceAll('l', '1')
      .replaceAll('I', '1')
      .replaceAll('|', '1')
      .replaceAll(' ', '');

  static String? _fixNumber(String raw) {
    final fixed = _fixDigits(raw);
    if (!RegExp(r'^\d+$').hasMatch(fixed)) return null;
    return TextNormalizer.stripLeadingZeros(fixed);
  }

  static ParsedCardText parse({
    required String bottomText,
    required String topText,
  }) {
    final bottom = bottomText.replaceAll('\n', ' ');
    String? number;
    String? numberText;
    int? printedTotal;
    String? setCode;
    int? collectorStart;
    int? collectorEnd;

    // Pass 1: fraction patterns (lettered or plain).
    final frac = _fractionLettered.firstMatch(bottom);
    if (frac != null) {
      collectorStart = frac.start;
      collectorEnd = frac.end;
      final n = _fixNumber(frac.group(2)!);
      final t = int.tryParse(_fixDigits(frac.group(4)!));
      if (n != null) {
        number = n;
        printedTotal = t;
        numberText = '${frac.group(2)}/${frac.group(4)}';
        // Lettered prefix on denominator e.g. SV122 → set code SV.
        final pre = frac.group(3)?.trim() ?? '';
        if (pre.isNotEmpty) setCode = pre.toUpperCase();
        final preN = frac.group(1)?.trim() ?? '';
        setCode ??= preN.isEmpty ? null : preN.toUpperCase();
      }
    }

    // Pass 2: bare number (SWSH123 style / SVP 045 / lone 025).
    if (number == null) {
      final bare = _bareNumber.firstMatch(bottom);
      if (bare != null) {
        collectorStart = bare.start;
        collectorEnd = bare.end;
        final raw = bare.group(1)!;
        final fixed = _fixDigits(raw);
        // Avoid treating set-code digits glued to letters wrongly:
        // require the fixed token be all digits.
        if (RegExp(r'^\d+$').hasMatch(fixed) && fixed.length >= 2) {
          number = TextNormalizer.stripLeadingZeros(fixed);
          numberText = raw;
        }
      }
    }

    // A code is useful only when it is printed next to the collector number.
    if (setCode == null && collectorStart != null && collectorEnd != null) {
      var nearestDistance = 9;
      for (final m in _setCodeCand.allMatches(bottom)) {
        final code = m.group(1)!;
        if (code == 'HP') continue;
        final distance = m.end <= collectorStart
            ? collectorStart - m.end
            : m.start >= collectorEnd
            ? m.start - collectorEnd
            : 0;
        if (distance < nearestDistance) {
          nearestDistance = distance;
          setCode = code;
        }
      }
    }

    return ParsedCardText(
      number: number,
      printedTotal: printedTotal,
      numberText: numberText,
      setCode: setCode,
      nameGuess: _extractName(topText),
      hp: _extractHp(topText),
    );
  }

  static int? _extractHp(String topText) {
    final match = RegExp(
      r'(\d{2,3})\s*HP',
      caseSensitive: false,
    ).firstMatch(topText);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  static String? _extractName(String topText) {
    String? best;
    var bestLen = 0;
    for (final rawLine in topText.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      // Letters (+ spaces/hyphens/apostrophes) only for this pass.
      if (!RegExp(r"^[A-Za-z\s'\-]+$").hasMatch(line)) continue;
      final normalized = TextNormalizer.normalize(line);
      final cleaned = normalized
          .split(' ')
          .where((w) => !_stageWords.contains(w))
          .join(' ')
          .trim();
      // Strip trailing HP numbers if OCR glued them onto the line.
      final noHp = cleaned.replaceAll(RegExp(r'\s*\d+\s*hp$'), '').trim();
      final candidate = noHp.isEmpty ? cleaned : noHp;
      if (candidate.length > bestLen && candidate.contains(RegExp(r'[a-z]'))) {
        best = candidate;
        bestLen = candidate.length;
      }
    }
    return best;
  }
}
