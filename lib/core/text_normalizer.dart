/// Diacritic folding for collector shorthand (plan §2).
///
/// "Flabébé" -> "flabebe", "Pokémon" -> "pokemon". FTS5's unicode61
/// tokenizer with `remove_diacritics 2` does this inside SQLite; this
/// Dart-side folder mirrors it for ranking, typo correction and LIKE
/// fallbacks, so both layers agree.
abstract final class TextNormalizer {
  static const Map<String, String> _map = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
    'æ': 'ae',
    'ç': 'c', 'ć': 'c',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'ñ': 'n',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
    'œ': 'oe',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'ý': 'y', 'ÿ': 'y',
    'ß': 'ss',
    '♀': 'f', '♂': 'm',
  };

  static String normalize(String input) {
    final sb = StringBuffer();
    for (final rune in input.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      sb.write(_map[ch] ?? ch);
    }
    return sb.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Letters/digits only — used for set-code and number comparisons.
  static String alnum(String input) =>
      normalize(input).replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Strips a leading zero run: "036" -> "36", "025" -> "25", "0" -> "0".
  static String stripLeadingZeros(String digits) {
    final stripped = digits.replaceFirst(RegExp(r'^0+'), '');
    return stripped.isEmpty ? '0' : stripped;
  }
}

/// Classic Levenshtein edit distance (plan §4 typo tolerance).
int levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = prev[j] + 1;
      if (curr[j - 1] + 1 < v) v = curr[j - 1] + 1;
      if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
      curr[j] = v;
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}
