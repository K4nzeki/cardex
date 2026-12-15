import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../core/query_parser.dart';
import '../../core/ranking.dart';
import '../../core/text_normalizer.dart';
import '../../models/card_model.dart';
import 'card_catalog_database.dart';

/// Catalog queries over the bundled read-only DB (`cards`, `expansions`,
/// `card_ngrams`): accent-insensitive name search, typo tolerance via
/// 3-grams, set code/id/name lookup, and collector-number matching on
/// `local_id_key` — alone or combined (`pikachu 025`, `mew 151`,
/// `base1 4`).
///
/// Every query is paged with `limit`/`offset`; callers never load the
/// whole catalog at once.
class CardCatalogMatcher {
  CardCatalogMatcher._();

  static final CardCatalogMatcher instance = CardCatalogMatcher._();

  /// One page of catalog cards matching [query] (plus optional finish /
  /// rarity filters), ranked collector-shorthand-first.
  Future<CardPage> queryCatalogCards(
    String query, {
    CardVariant? variant,
    String? rarity,
    int offset = 0,
    int limit = 36,
  }) async {
    final db = await CardCatalogDatabase.instance.database;
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit < 1 ? 1 : limit;

    // Resolve set-code knowledge from the catalog itself (expansion ids
    // + printed abbreviations are not stored on cards, so the parser's
    // known codes come from `expansions.id`).
    final knownCodes = await _knownSetCodes(db);
    final knownIds = await _knownSetIds(db);
    final parsed = QueryParser.parse(
      query.trim(),
      knownSetCodes: knownCodes,
      knownSetIds: knownIds,
    );

    // Empty-query browse (and variant/rarity-only filtering of it) is
    // paged directly in SQL — ordered newest-set-first — so scrolling
    // the grid walks sets from >=3 expansions within the first pages
    // instead of ranking a 2000-card candidate window.
    if (query.trim().isEmpty) {
      return _browsePage(
        db,
        variant: variant,
        rarity: rarity,
        offset: safeOffset,
        limit: safeLimit,
      );
    }

    final candidates = await _candidates(db, parsed, query);
    var results = candidates;

    if (variant != null) {
      results = results.where(variant.existsOn).toList();
    }
    if (rarity != null && rarity.isNotEmpty) {
      final needle = TextNormalizer.normalize(rarity);
      results = results
          .where((c) => TextNormalizer.normalize(c.rarity).contains(needle))
          .toList();
    }

    final ranked = _rank(results, parsed);
    if (safeOffset >= ranked.length) {
      return CardPage(
        items: const [],
        total: ranked.length,
        offset: safeOffset,
        hasMore: false,
      );
    }
    final end = (safeOffset + safeLimit).clamp(0, ranked.length);
    return CardPage(
      items: ranked.sublist(safeOffset, end),
      total: ranked.length,
      offset: safeOffset,
      hasMore: end < ranked.length,
    );
  }

  /// All cards whose `expansion_id` is [expansionId], paged.
  Future<CardPage> queryCardsByExpansion(
    String expansionId, {
    int offset = 0,
    int limit = 36,
  }) async {
    final db = await CardCatalogDatabase.instance.database;
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit < 1 ? 1 : limit;
    final total =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM cards WHERE expansion_id = ?',
            [expansionId],
          ),
        ) ??
        0;
    final rows = await db.rawQuery(
      'SELECT * FROM cards WHERE expansion_id = ? ORDER BY local_id_key LIMIT ? OFFSET ?',
      [expansionId, safeLimit, safeOffset],
    );
    final items = rows.map(CardModel.fromCatalogMap).toList();
    return CardPage(
      items: items,
      total: total,
      offset: safeOffset,
      hasMore: safeOffset + items.length < total,
    );
  }

  /// SQL-paged browse-all page: `LIMIT`/`OFFSET` + `COUNT(*)` over the
  /// catalog, newest sets first. Never loads the whole catalog.
  Future<CardPage> _browsePage(
    Database db, {
    CardVariant? variant,
    String? rarity,
    required int offset,
    required int limit,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (variant != null) {
      final column = switch (variant) {
        CardVariant.normal => 'normal',
        CardVariant.holo => 'holo',
        CardVariant.reverse => 'reverse',
        CardVariant.firstEdition => 'firstEdition',
        CardVariant.pokeball => 'pokeball',
        CardVariant.masterball => 'masterball',
      };
      where.add("COALESCE(json_extract(c.variants, ?) = 1, 0)");
      args.add('\$.$column');
    }
    if (rarity != null && rarity.isNotEmpty) {
      where.add('c.rarity LIKE ?');
      args.add('%$rarity%');
    }
    final whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final total =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id $whereSql',
            args,
          ),
        ) ??
        0;
    final rows = await db.rawQuery(
      'SELECT c.* FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id $whereSql '
      'ORDER BY e.release_date DESC, c.local_id_key ASC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
    final items = rows.map(CardModel.fromCatalogMap).toList();
    return CardPage(
      items: items,
      total: total,
      offset: offset,
      hasMore: offset + items.length < total,
    );
  }

  Future<CardModel?> cardById(String id) async {
    final db = await CardCatalogDatabase.instance.database;
    final rows = await db.rawQuery(
      'SELECT c.*, e.card_count_official AS set_printed_total '
      'FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id '
      'WHERE c.id = ? LIMIT 1',
      [id],
    );
    return rows.isEmpty ? null : CardModel.fromCatalogMap(rows.first);
  }

  Future<List<CardModel>> cardsByIds(Iterable<String> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return const [];
    final placeholders = List.filled(unique.length, '?').join(',');
    final db = await CardCatalogDatabase.instance.database;
    final rows = await db.rawQuery(
      'SELECT c.*, e.card_count_official AS set_printed_total '
      'FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id '
      'WHERE c.id IN ($placeholders)',
      unique,
    );
    final byId = {
      for (final row in rows)
        (row['id'] as String): CardModel.fromCatalogMap(row),
    };
    return [
      for (final id in unique)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<List<ExpansionModel>> expansions() async {
    final db = await CardCatalogDatabase.instance.database;
    final rows = await db.query('expansions', orderBy: 'release_date DESC');
    return rows.map(ExpansionModel.fromMap).toList();
  }

  // ------------------------------------------------------------------
  // internals
  // ------------------------------------------------------------------

  static const int _candidateCap = 2000;

  Future<Set<String>> _knownSetCodes(Database db) async {
    try {
      // Printed abbreviations from TCGdex (MEW, BS, SVI, ...).
      final rows = await db.rawQuery(
        "SELECT DISTINCT UPPER(set_code) AS code FROM expansions WHERE set_code IS NOT NULL AND set_code != ''",
      );
      final codes = {
        for (final r in rows) (r['code'] as String? ?? '').toUpperCase(),
      }..remove('');
      if (codes.isNotEmpty) return codes;
    } catch (_) {
      // Pre-set_code catalogs: fall through to expansion ids.
    }
    try {
      final rows = await db.rawQuery(
        "SELECT DISTINCT UPPER(id) AS code FROM expansions WHERE id IS NOT NULL AND id != ''",
      );
      return {for (final r in rows) (r['code'] as String? ?? '').toUpperCase()}
        ..remove('');
    } catch (_) {
      return const {};
    }
  }

  Future<Set<String>> _knownSetIds(Database db) async {
    try {
      final rows = await db.rawQuery(
        "SELECT DISTINCT id FROM expansions WHERE id IS NOT NULL AND id != ''",
      );
      return {for (final r in rows) (r['id'] as String? ?? '').toLowerCase()}
        ..remove('');
    } catch (_) {
      return const {};
    }
  }

  Future<List<CardModel>> _candidates(
    Database db,
    ParsedQuery parsed,
    String rawQuery,
  ) async {
    final text = TextNormalizer.normalize(rawQuery);
    if (text.isEmpty) {
      // Browse-all: true SQL paging, newest sets first.
      final rows = await db.rawQuery(
        'SELECT c.* FROM cards c '
        'LEFT JOIN expansions e ON e.id = c.expansion_id '
        'ORDER BY e.release_date DESC, c.local_id_key ASC LIMIT ?',
        [_candidateCap],
      );
      return rows.map(CardModel.fromCatalogMap).toList();
    }

    final seen = <String>{};
    final out = <CardModel>[];
    void merge(List<CardModel> more) {
      for (final c in more) {
        if (seen.add(c.id)) out.add(c);
      }
    }

    merge(await _structuredSearch(db, parsed));
    if (parsed.nameTerms.isNotEmpty) {
      merge(await _nameSearch(db, parsed));
      // Typo tolerance: also when structured/name hits exist but none of
      // them actually matches the (mistyped) terms — e.g. "charzard"
      // LIKE-matches nothing, while "mew 151" must not be diluted.
      final nameHit = out.any(
        (c) => parsed.nameTerms.every(
          (t) => TextNormalizer.normalize(c.cleanName).contains(t),
        ),
      );
      if (!nameHit) merge(await _ngramTypoSearch(db, parsed));
    }
    if (parsed.setToken != null &&
        parsed.nameTerms.isEmpty &&
        parsed.number == null &&
        parsed.printedTotal == null) {
      // Lone set query (MEW / sv03.5 / base1): structured results above
      // are the intended set members; nothing else to add.
      return out;
    }
    if (out.isEmpty) merge(await _fallbackLike(db, parsed, text));
    return out;
  }

  /// Exact structured matches: set (code/id/name) and/or collector
  /// number on `local_id_key`, restricted to name terms when present.
  Future<List<CardModel>> _structuredSearch(
    Database db,
    ParsedQuery parsed,
  ) async {
    final where = <String>[];
    final args = <Object?>[];

    final setToken = parsed.setCode ?? parsed.setId;
    if (setToken != null) {
      // Match expansion id, printed set_code, or set name (JOB4.2/4.3).
      where.add('''(LOWER(c.expansion_id) = ?
          OR EXISTS (SELECT 1 FROM expansions e
                     WHERE e.id = c.expansion_id
                       AND (LOWER(e.set_code) = ? OR LOWER(e.name) LIKE ?))
          OR LOWER(c.set_name) LIKE ?)''');
      final token = setToken.toLowerCase();
      args.addAll([token, token, '%$token%', '%$token%']);
    }
    if (parsed.number != null) {
      where.add('c.local_id_key = ?');
      args.add(parsed.number);
    }
    if (parsed.printedTotal != null) {
      where.add(
        "(SELECT card_count_official FROM expansions WHERE id = c.expansion_id) = ?",
      );
      args.add(parsed.printedTotal);
    }
    for (final term in parsed.nameTerms) {
      where.add('c.name_key LIKE ?');
      args.add('%$term%');
    }
    if (where.isEmpty) return const [];

    final rows = await db.rawQuery(
      'SELECT c.* FROM cards c WHERE ${where.join(' AND ')} LIMIT ?',
      [...args, _candidateCap],
    );
    return rows.map(CardModel.fromCatalogMap).toList();
  }

  /// Name search over `name_key`: every term must appear (AND), which
  /// keeps `charizard ex` from surfacing plain `Charizard`.
  Future<List<CardModel>> _nameSearch(Database db, ParsedQuery parsed) async {
    if (parsed.nameTerms.isEmpty) return const [];
    final where = <String>[];
    final args = <Object?>[];
    for (final term in parsed.nameTerms) {
      where.add('name_key LIKE ?');
      args.add('%$term%');
    }
    if (parsed.setCode != null ||
        parsed.setId != null ||
        parsed.number != null) {
      final token = (parsed.setCode ?? parsed.setId)?.toLowerCase();
      if (token != null) {
        where.add('''(LOWER(expansion_id) = ?
            OR EXISTS (SELECT 1 FROM expansions e
                       WHERE e.id = cards.expansion_id
                         AND (LOWER(e.set_code) = ? OR LOWER(e.name) LIKE ?))
            OR LOWER(set_name) LIKE ?)''');
        args.addAll([token, token, '%$token%', '%$token%']);
      }
      if (parsed.number != null) {
        where.add('local_id_key = ?');
        args.add(parsed.number);
      }
    }
    final rows = await db.rawQuery(
      'SELECT * FROM cards WHERE ${where.join(' AND ')} LIMIT ?',
      [...args, _candidateCap],
    );
    return rows.map(CardModel.fromCatalogMap).toList();
  }

  /// Typo tolerance: cards sharing the most 3-grams with the mistyped
  /// term (e.g. `charzard` -> `charizard`).
  Future<List<CardModel>> _ngramTypoSearch(
    Database db,
    ParsedQuery parsed,
  ) async {
    final scored = <String, int>{};
    for (final term in parsed.nameTerms) {
      if (term.length < 4) continue;
      final grams = _trigrams(term);
      if (grams.isEmpty) continue;
      final placeholders = List.filled(grams.length, '?').join(',');
      final rows = await db.rawQuery(
        'SELECT card_id, COUNT(*) AS hits FROM card_ngrams '
        'WHERE gram IN ($placeholders) GROUP BY card_id ORDER BY hits DESC LIMIT ?',
        [...grams, _candidateCap],
      );
      for (final r in rows) {
        final id = r['card_id'] as String? ?? '';
        if (id.isEmpty) continue;
        scored[id] = (scored[id] ?? 0) + ((r['hits'] as num?)?.toInt() ?? 0);
      }
    }
    if (scored.isEmpty) return const [];
    final ids = scored.keys.take(_candidateCap).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final rows = await db.rawQuery(
      'SELECT * FROM cards WHERE id IN ($placeholders)',
      ids,
    );
    final cards = rows.map(CardModel.fromCatalogMap).toList();
    cards.sort((a, b) => (scored[b.id] ?? 0).compareTo(scored[a.id] ?? 0));
    return cards;
  }

  /// Last-resort substring pass over the raw query text (set names,
  /// ids, numbers like `025/165`).
  Future<List<CardModel>> _fallbackLike(
    Database db,
    ParsedQuery parsed,
    String normalizedRaw,
  ) async {
    final conditions = <String>[];
    final args = <Object?>[];
    for (final term in parsed.nameTerms) {
      conditions.add('name_key LIKE ?');
      args.add('%$term%');
    }
    conditions.addAll([
      'set_name LIKE ?',
      'LOWER(expansion_id) LIKE ?',
      'local_id LIKE ?',
      'local_id_key = ?',
    ]);
    args.addAll([
      '%$normalizedRaw%',
      '%$normalizedRaw%',
      '%$normalizedRaw%',
      normalizedRaw.replaceAll(RegExp(r'^0+(?=\d)'), ''),
    ]);
    if (parsed.number != null) {
      conditions.add('local_id_key = ?');
      args.add(parsed.number);
    }
    final rows = await db.rawQuery(
      'SELECT * FROM cards WHERE ${conditions.join(' OR ')} LIMIT ?',
      [...args, _candidateCap],
    );
    return rows.map(CardModel.fromCatalogMap).toList();
  }

  List<CardModel> _rank(List<CardModel> cards, ParsedQuery parsed) {
    return CardRanking.rank(cards, parsed);
  }

  static List<String> _trigrams(String term) {
    final compact = term.replaceAll(' ', '');
    if (compact.length < 3) return compact.isEmpty ? const [] : [compact];
    return {
      for (var i = 0; i <= compact.length - 3; i++) compact.substring(i, i + 3),
    }.toList();
  }

  /// Decodes the `variants` JSON column (`{"holo":true,...}`) — kept
  /// here so the matcher owns the catalog column semantics.
  static bool variantPresent(Map<String, dynamic> row, String key) {
    final raw = row['variants'];
    if (raw is! String || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded[key] == true;
    } catch (_) {
      return false;
    }
  }
}
