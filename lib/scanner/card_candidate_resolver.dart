import 'package:sqflite/sqflite.dart';

import '../core/text_normalizer.dart';
import '../data/db/card_catalog_database.dart';
import '../models/card_model.dart';
import 'card_text_parser.dart';

/// Resolves [ParsedCardText] to catalog candidates (JOB 4.4).
///
/// Structured SQL mirrors the matcher's `_structuredSearch`:
/// - number on `local_id_key` (weak: keys collide across sets) and on
///   the digit part of `local_id` (exact),
/// - restricted to expansions with `card_count_official == printedTotal`
///   and/or `set_code == setCode` when those were read,
/// - name filter: `name_key` equals the guess or is within
///   Levenshtein distance 2.
/// Result capped at 25 cards.
abstract final class CardCandidateResolver {
  static const int maxResults = 25;
  static const int nameDistanceMax = 2;

  static Future<List<CardModel>> resolve(ParsedCardText parsed) async {
    if (parsed.isEmpty) return const [];
    final db = await CardCatalogDatabase.instance.database;
    return resolveOn(db, parsed);
  }

  static Future<List<CardModel>> resolveOn(
    Database db,
    ParsedCardText parsed,
  ) async {
    final where = <String>[];
    final args = <Object?>[];

    if (parsed.number != null) {
      // Exact digit match on local_id_key, or digit-suffix match on
      // local_id (SV110 → 110). local_id_key alone is a weak match,
      // so the printed total / set code below disambiguates.
      where.add('(c.local_id_key = ? OR CAST(c.local_id AS TEXT) LIKE ?)');
      args.add(parsed.number);
      args.add('%${parsed.number}');
    }
    if (parsed.printedTotal != null) {
      where.add(
        '(SELECT card_count_official FROM expansions e WHERE e.id = c.expansion_id) = ?',
      );
      args.add(parsed.printedTotal);
    }
    final hasNameNumberAndTotal =
        parsed.nameGuess != null &&
        parsed.nameGuess!.isNotEmpty &&
        parsed.number != null &&
        parsed.printedTotal != null;
    if (parsed.setCode != null && !hasNameNumberAndTotal) {
      final code = parsed.setCode!.toLowerCase();
      where.add('''(LOWER(c.expansion_id) = ?
          OR EXISTS (SELECT 1 FROM expansions e
                     WHERE e.id = c.expansion_id
                       AND (LOWER(e.set_code) = ? OR LOWER(e.id) = ?))
          OR LOWER(c.set_name) LIKE ?)''');
      args.addAll([code, code, code, '%$code%']);
    }
    if (parsed.nameGuess != null && parsed.nameGuess!.isNotEmpty) {
      where.add('LOWER(c.name_key) LIKE ?');
      args.add('%${parsed.nameGuess!.toLowerCase()}%');
    }
    if (where.isEmpty) return const [];

    final rows = await db.rawQuery(
      'SELECT c.*, e.card_count_official AS set_printed_total '
      'FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id '
      'WHERE ${where.join(' AND ')} LIMIT ?',
      [...args, maxResults * 4],
    );
    var cards = rows.map(CardModel.fromCatalogMap).toList();

    // Name-distance filter (Levenshtein <= 2 on normalized name_key)
    // when a name guess exists but the LIKE above was too strict.
    if (parsed.nameGuess != null && parsed.nameGuess!.isNotEmpty) {
      final guess = TextNormalizer.normalize(parsed.nameGuess!);
      final filtered = cards.where((c) {
        final nk = TextNormalizer.normalize(c.cleanName);
        return nk == guess || levenshtein(nk, guess) <= nameDistanceMax;
      }).toList();
      if (filtered.isNotEmpty) cards = filtered;
    }

    // Rank: exact name first, then printed-total/set matches.
    cards.sort((a, b) {
      int score(CardModel c) {
        var s = 0;
        if (parsed.nameGuess != null &&
            TextNormalizer.normalize(c.cleanName) ==
                TextNormalizer.normalize(parsed.nameGuess!)) {
          s += 4;
        }
        if (parsed.number != null && c.normalizedNumber == parsed.number) {
          s += 2;
        }
        if (parsed.printedTotal != null &&
            c.setCode.isNotEmpty &&
            parsed.setCode != null &&
            c.setCode.toLowerCase() == parsed.setCode!.toLowerCase()) {
          s += 2;
        }
        return s;
      }

      return score(b).compareTo(score(a));
    });

    return cards.take(maxResults).toList();
  }
}
