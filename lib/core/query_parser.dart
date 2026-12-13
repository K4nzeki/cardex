import 'text_normalizer.dart';

/// The Collector's Shorthand (plan §1, §4):
/// one free-text field parsed before the database is touched.
///
///   "SVI 198"        -> setCode SVI, number 198
///   "OBF 125/197"    -> setCode OBF, number 125, printedTotal 197
///   "036/072"        -> number 36, printedTotal 72 (set resolved by total)
///   "4/102"          -> number 4, printedTotal 102
///   "Pikachu 25"     -> name terms [pikachu], number 25
///   "BS 58"          -> setCode BS, number 58
///   "Pikachu"        -> name terms [pikachu]
///   "chariz ex"      -> name terms [chariz, ex]  (prefix FTS finds ex cards)
///   "Flabebe"        -> name terms [flabebe]     (accent-insensitive)
class ParsedQuery {
  final List<String> nameTerms;
  final String? setCode;
  final String? number; // normalized (no leading zeros)
  final int? printedTotal;

  const ParsedQuery({
    this.nameTerms = const [],
    this.setCode,
    this.number,
    this.printedTotal,
  });

  bool get isEmpty =>
      nameTerms.isEmpty && setCode == null && number == null;

  /// FTS5 MATCH expression: implicit AND with prefix `*` on every term,
  /// so typing the last word matches instantly (plan §2).
  String? get ftsMatch {
    final terms = <String>[
      ...nameTerms,
      ?setCode,
    ];
    if (terms.isEmpty) return null;
    return terms.map((t) => '$t*').join(' ');
  }

  @override
  String toString() =>
      'ParsedQuery(name: $nameTerms, set: $setCode, num: $number, total: $printedTotal)';
}

abstract final class QueryParser {
  static final RegExp _fraction = RegExp(r'^(\d{1,4})/(\d{1,4})$');
  static final RegExp _number = RegExp(r'^\d{1,4}$');
  static final RegExp _fractionLoose = RegExp(r'^(\d{1,4})\s*/\s*(\d{1,4})$');
  static final RegExp _setLike = RegExp(r'^[A-Za-z]{1,5}\d{0,3}[A-Za-z]?$');
  static final RegExp _gluedDigits = RegExp(r'(\d+)$');

  /// [knownSetCodes] are upper-case codes present in the local catalog
  /// (e.g. `SVI`, `MEW`, `BS`, `OBF`). A token only counts as a set code
  /// when it is in this set — otherwise names win ("V ex" stays a name).
  static ParsedQuery parse(String raw, {Set<String> knownSetCodes = const {}}) {
    var text = TextNormalizer.normalize(raw);
    if (text.isEmpty) return const ParsedQuery();

    // Collapse "125 / 197" -> "125/197" before tokenizing.
    text = text.replaceAllMapped(_fractionLoose, (m) => '${m[1]}/${m[2]}');
    final tokens = text.split(' ');

    String? setCode;
    String? number;
    int? printedTotal;
    final nameTerms = <String>[];

    bool claimedNumber = false;

    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final upper = token.toUpperCase();

      final frac = _fraction.firstMatch(token);
      if (frac != null) {
        number ??= TextNormalizer.stripLeadingZeros(frac.group(1)!);
        printedTotal ??= int.tryParse(frac.group(2)!);
        claimedNumber = true;
        continue;
      }

      // Bare number: number slot if free and looks like a collector number.
      if (_number.hasMatch(token) && number == null && !claimedNumber) {
        number = TextNormalizer.stripLeadingZeros(token);
        claimedNumber = true;
        continue;
      }

      // Set code + number shorthand ("SVI 198", "OBF 125/197", "OBF125/197").
      // Glued form: strip trailing digits and re-check the code ("BS58"->BS+58).
      final gluedDigits = _gluedDigits.firstMatch(upper)?.group(1) ?? '';
      final gluedCode = gluedDigits.isEmpty
          ? (knownSetCodes.contains(upper) ? upper : null)
          : upper.substring(0, upper.length - gluedDigits.length);
      // Disambiguation: some words are both a species and a set code
      // ("Mew" the Pokémon vs MEW // Pokémon 151). A lone set-like token
      // with no number context is a NAME; set codes require a number
      // (following/glued) or another token beside them.
      final isLoneToken = tokens.length == 1;
      final hasGluedNumber = gluedDigits.isNotEmpty;
      final numberFollows = i + 1 < tokens.length &&
          (_number.hasMatch(tokens[i + 1]) ||
              _fraction.hasMatch(tokens[i + 1]));
      final isSetToken = setCode == null &&
          _setLike.hasMatch(token) &&
          gluedCode != null &&
          knownSetCodes.contains(gluedCode) &&
          (!isLoneToken || hasGluedNumber || numberFollows);
      if (isSetToken) {
        setCode = gluedCode;
        // Inline number glued to the code: "BS58", "SVI198".
        if (gluedDigits.isNotEmpty && number == null) {
          number = TextNormalizer.stripLeadingZeros(gluedDigits);
          claimedNumber = true;
        }
        continue;
      }

      nameTerms.add(token);
    }

    return ParsedQuery(
      nameTerms: nameTerms,
      setCode: setCode,
      number: number,
      printedTotal: printedTotal,
    );
  }
}
