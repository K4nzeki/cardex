import '../models/card_model.dart';
import 'query_parser.dart';
import 'text_normalizer.dart';

/// Weighted relevance ranking (plan §3).
///
/// Score ladder:
///  1. Exact number + (name | set) match pins the card to #1 — applies to
///     "Pikachu 25", "BS 58" and fraction queries ("4/102").
///  2. Exact species match beats a substring match — "Mew" ranks Mew and
///     Mew ex above Mewtwo.
///  3. Prefix beats mid-string containment ("Mew" vs "Mewtwo").
///  4. Rarity prestige and, as the final tiebreak, newest `release_date`
///     first — newer sets (SV/SWSH) surface before obscure older commons,
///     while Base Set icons still win through the rarity boost when the
///     query is an exact name.
///
/// Owned cards get a small boost so the binder you are building floats up.
class CardRanking {
  static int score(CardModel card, ParsedQuery query) {
    var score = 0;
    final clean = TextNormalizer.normalize(card.cleanName);
    final species = clean.split(' ').first;

    // --- number / fraction / set exactness (highest priority) ---
    if (query.number != null && query.number == card.normalizedNumber) {
      score += 1000;
      if (query.printedTotal != null &&
          query.printedTotal == card.printedTotal) {
        score += 600; // "4/102" resolves the set by denominator
      }
      if (query.setCode != null &&
          query.setCode!.toUpperCase() == card.setCode.toUpperCase()) {
        score += 600; // "SVI 198"
      }
      if (query.setId != null &&
          query.setId!.toLowerCase() == card.expansionId.toLowerCase()) {
        score += 600; // "base1 4", "sv03.5 025"
      }
      if (query.nameTerms.isNotEmpty &&
          query.nameTerms.every(
              (t) => clean == t || species == t || clean.contains(t))) {
        score += 400; // "Pikachu 25"
      }
    } else if (query.number != null) {
      score -= 50; // right name, wrong number: keep reachable, rank low
    }

    if (query.setCode != null &&
        query.setCode!.toUpperCase() == card.setCode.toUpperCase()) {
      score += 120;
    }
    if (query.setId != null &&
        query.setId!.toLowerCase() == card.expansionId.toLowerCase()) {
      score += 120;
    }
    // Set-name text (e.g. "base set") also counts when it survives parsing
    // as name terms: cards from that set rank above same-name others.
    if (query.nameTerms.isNotEmpty &&
        TextNormalizer.normalize(card.setName)
            .contains(query.nameTerms.join(' '))) {
      score += 80;
    }

    // --- name matching ---
    if (query.nameTerms.isNotEmpty) {
      final joined = query.nameTerms.join(' ');
      if (clean == joined) score += 500;
      if (species == joined) score += 400;
      // Species-tier cards ("Mew ex") outrank form cards ("Mew VMAX")
      // for a bare species query; substring species ("Mewtwo") last.
      final isExactSpecies =
          query.nameTerms.length == 1 && species == query.nameTerms.first;
      if (isExactSpecies) {
        final secondWord = clean.split(' ').length > 1
            ? clean.split(' ')[1]
            : '';
        if (secondWord == 'ex') {
          score += 70;
        } else if (secondWord.isEmpty) {
          score += 60;
        }
      }
      for (final term in query.nameTerms) {
        if (species == term) {
          score += 250;
        } else if (clean.startsWith(term)) {
          score += 140;
        } else if (clean.contains(term)) {
          score += 60;
        }
      }
    }

    // --- rarity prestige (tiny; only breaks near-ties) ---
    score += _rarityBoost(card.rarity);

    return score;
  }

  static int _rarityBoost(String rarity) {
    final r = rarity.toLowerCase();
    if (r.contains('special illustration')) return 40;
    if (r.contains('secret') || r.contains('gold')) return 35;
    if (r.contains('illustration rare') || r.contains('ultra rare')) return 30;
    if (r.contains('rare holo') || r.contains('double rare')) return 20;
    if (r.contains('rare')) return 10;
    return 0;
  }

  /// Sorts [cards] best-first. Stable, deterministic: score desc, then
  /// release date desc (newer sets first), then display name.
  static List<CardModel> rank(
    List<CardModel> cards,
    ParsedQuery query, {
    Set<String> ownedIds = const {},
  }) {
    final scored = cards
        .map((c) => (card: c, score: score(c, query) + (ownedIds.contains(c.id) ? 15 : 0)))
        .toList();
    scored.sort((a, b) {
      var cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      cmp = b.card.releaseDate.compareTo(a.card.releaseDate);
      if (cmp != 0) return cmp;
      return a.card.displayName.compareTo(b.card.displayName);
    });
    return [for (final s in scored) s.card];
  }
}

/// Typo tolerance (plan §4): when a search returns nothing, correct the
/// mistyped species against the catalog's species list with Levenshtein
/// distance <= 2 and retry once.
class TypoCorrector {
  /// Best correction for [term] among [species] (normalized species names),
  /// or null when nothing is within 2 edits.
  static String? correct(String term, Iterable<String> species) {
    if (term.length < 4) return null; // too short to correct safely
    String? best;
    var bestDistance = 3; // accept <= 2
    for (final candidate in species) {
      final d = levenshtein(term, candidate);
      if (d < bestDistance) {
        bestDistance = d;
        best = candidate;
        if (d == 1) break;
      }
    }
    return best;
  }
}
