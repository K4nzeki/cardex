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
  final String? setId; // TCGdex id prefix, e.g. sv03.5, base1, sv3pt5 alias
  final String? number; // normalized (no leading zeros)
  final int? printedTotal;

  const ParsedQuery({
    this.nameTerms = const [],
    this.setCode,
    this.setId,
    this.number,
    this.printedTotal,
  });

  bool get isEmpty =>
      nameTerms.isEmpty && setCode == null && number == null;

  /// Set token (printed code or TCGdex id), whichever was parsed.
  String? get setToken => setCode ?? setId;

  /// FTS5 MATCH expression: implicit AND with prefix `*` on every term,
  /// so typing the last word matches instantly (plan §2).
  String? get ftsMatch {
    final terms = <String>[
      ...nameTerms,
      ?setCode,
      ?setId,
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

  /// [knownSetCodes] are upper-case printed abbreviations present in the
  /// local catalog (e.g. `SVI`, `MEW`, `BS`); [knownSetIds] are the
  /// lower-case TCGdex expansion ids (e.g. `sv03.5`, `base1`). A token
  /// only counts as a set code/id when it is in these sets — otherwise
  /// names win ("V ex" stays a name).
  static ParsedQuery parse(String raw,
      {Set<String> knownSetCodes = const {},
      Set<String> knownSetIds = const {}}) {
    var text = TextNormalizer.normalize(raw);
    if (text.isEmpty) return const ParsedQuery();

    // Collapse "125 / 197" -> "125/197" before tokenizing.
    text = text.replaceAllMapped(_fractionLoose, (m) => '${m[1]}/${m[2]}');
    final tokens = text.split(' ');

    String? setCode;
    String? setId;
    String? number;
    int? printedTotal;
    final nameTerms = <String>[];

    bool claimedNumber = false;

    // A lone TCGdex alias like "sv3pt5" (old site id) resolves to the
    // canonical dotted id "sv03.5" when the catalog knows the latter.
    String? canonicalId(String token) {
      if (knownSetIds.contains(token)) return token;
      final m = RegExp(r'^([a-z]+)0*(\d+)[pt](\d+)$').firstMatch(token);
      if (m != null) {
        final dotted = '${m[1]}${m[2]}.${m[3]}';
        if (knownSetIds.contains(dotted)) return dotted;
      }
      return null;
    }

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

      // TCGdex set-id shorthand: tokens containing a dot (sv03.5) or matching a
      // known id are set identifiers. This handles "sv03.5", "base1" alone and
      // combined with a number, while plain names still fall through.
      if (setCode == null && setId == null) {
        final hasDot = token.contains('.');
        final idLike = RegExp(r'^[a-z]+[0-9.]*[0-9]*$').hasMatch(token) &&
            token.contains(RegExp(r'[0-9]'));
        final alias = canonicalId(token);
        if (hasDot && idLike) {
          setId = token;
          continue;
        }
        if (alias != null && tokens.length > 1) {
          setId = alias;
          continue;
        }
        if (alias != null && tokens.length == 1) {
          setId = alias;
          continue;
        }
      }

      // Set code + number shorthand ("SVI 198", "OBF 125/197", "OBF125/197").
      // Glued form: strip trailing digits and re-check the code ("BS58"->BS+58).
      final gluedDigits = _gluedDigits.firstMatch(upper)?.group(1) ?? '';
      final gluedCode = gluedDigits.isEmpty
          ? (knownSetCodes.contains(upper) ? upper : null)
          : upper.substring(0, upper.length - gluedDigits.length);
      // Disambiguation: a lone token that is exactly a known printed
      // set code (MEW, BS, SVI) or expansion id (base1, sv03.5) is a SET
      // query (JOB4.3: "MEW", "sv03.5", "base1" alone must return that
      // set). The matcher merges name hits underneath set results and
      // ranking still floats exact-species Mew cards for "Mew", so
      // species search keeps working. Set codes with a number keep the
      // number-pinning behaviour below.
      final isLoneToken = tokens.length == 1;
      final hasGluedNumber = gluedDigits.isNotEmpty;
      final numberFollows = i + 1 < tokens.length &&
          (_number.hasMatch(tokens[i + 1]) ||
              _fraction.hasMatch(tokens[i + 1]));
      final isSetToken = setCode == null &&
          setId == null &&
          _setLike.hasMatch(token) &&
          gluedCode != null &&
          knownSetCodes.contains(gluedCode) &&
          (isLoneToken || hasGluedNumber || numberFollows || !isLoneToken);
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
      setId: setId,
      number: number,
      printedTotal: printedTotal,
    );
  }
}
