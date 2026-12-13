import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
// On Android the platform SQLite often ships without FTS5 (observed on
// RMX3760: "no such module: fts5"), which made the whole catalog fail to
// load. package:sqlite3 bundles its own SQLite with FTS5 enabled, so on
// Android (and desktop) we open via the FFI factory instead of the
// platform channel. iOS keeps the platform factory (FTS5 is present).
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    if (dart.library.html) 'database_factory_stub.dart' as ffi_factory;

import '../core/query_parser.dart';
import '../core/ranking.dart';
import '../core/text_normalizer.dart';
import '../data/seed_cards.dart';
import '../models/card_model.dart';

/// Local SQLite store (plan §2, §6, §7).
///
/// - `cards` — one row per printed card with per-variant `has_*` flags.
/// - `cards_fts` — FTS5 virtual table, unicode61 tokenizer with
///   diacritic removal, so "Flabebe" finds Flabébé and "Pokemon" finds
///   Pokémon in prefix searches.
/// - `collection` — the user's binder: (card, variant) -> copies owned.
///
/// The full ~23k-card offline pack is dropped in as `cardex.db` next to
/// this file at build time (see `tools/build_seed_db.py`); until then a
/// curated seed catalog is inserted on first launch so the app works
/// fully offline out of the box.
class DatabaseService {
  DatabaseService._();

  static final DatabaseService instance = DatabaseService._();

  /// Test seam: unit/widget tests can inject a sqflite_common_ffi
  /// in-memory database factory instead of platform channels.
  static DatabaseFactory? debugDatabaseFactory;

  static const int _schemaVersion = 6;

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database {
    final cached = _db;
    if (cached != null) return Future.value(cached);
    return _opening ??= _open().then((db) {
      _db = db;
      return db;
    });
  }

  /// The bundled-sqlite3 FFI factory (FTS5-capable). On Android the
  /// platform SQLite may lack FTS5 entirely, so we never use it there.
  static DatabaseFactory _ffiFactory() => ffi_factory.databaseFactoryFfi;

  static bool get _useFfiFactory =>
      !kIsWeb && (Platform.isAndroid || isDesktop);

  Future<Database> _open() async {
    final debugFactory = debugDatabaseFactory;
    if (debugFactory != null) {
      return debugFactory.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              version: _schemaVersion, onCreate: _createSchema));
    }
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'cardex.db');
    final options = OpenDatabaseOptions(
      version: _schemaVersion,
      onCreate: _createSchema,
      onUpgrade: _onUpgrade,
      onOpen: _ensureSeeded,
    );
    if (_useFfiFactory) {
      return _ffiFactory().openDatabase(path, options: options);
    }
    return openDatabase(path, options: options);
  }

  /// True when the FTS5 virtual table exists on this device. Some
  /// Android SQLite builds lack FTS5; search then falls back to LIKE
  /// (see [_ftsAvailable]) instead of failing the whole catalog.
  bool _ftsOk = false;
  bool get ftsAvailable => _ftsOk;

  Future<void> _createFts(Database db) async {
    try {
      await db.execute(_ftsDdl);
      _ftsOk = true;
    } on DatabaseException {
      _ftsOk = false;
    }
  }

  Future<void> _createIndexes(Database db) async {
    final idxs = [
      'CREATE INDEX IF NOT EXISTS idx_cards_category ON cards(category)',
      'CREATE INDEX IF NOT EXISTS idx_cards_rarity ON cards(rarity)',
      'CREATE INDEX IF NOT EXISTS idx_cards_expansion ON cards(expansion_id)',
      'CREATE INDEX IF NOT EXISTS idx_cards_illustrator ON cards(illustrator)',
      'CREATE INDEX IF NOT EXISTS idx_cards_hp ON cards(hp)',
    ];
    for (final sql in idxs) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 5) {
      try {
        await db.execute('ALTER TABLE cards ADD COLUMN price_standard REAL DEFAULT 2.50');
        await db.execute('ALTER TABLE cards ADD COLUMN price_reverse_holo REAL DEFAULT 4.50');
        await db.execute('ALTER TABLE collection ADD COLUMN custom_value REAL');
      } catch (_) {}
    }
    if (oldVersion < 6) {
      try {
        await db.execute("ALTER TABLE cards ADD COLUMN category TEXT NOT NULL DEFAULT 'Pokemon'");
        await db.execute("ALTER TABLE cards ADD COLUMN sub_types TEXT");
        await db.execute("ALTER TABLE cards ADD COLUMN hp INTEGER");
        await db.execute("ALTER TABLE cards ADD COLUMN expansion_id TEXT");
        await db.execute("ALTER TABLE cards ADD COLUMN illustrator TEXT");
      } catch (_) {}
    }
    await db.execute(_cardsDdl);
    await db.execute(_expansionsDdl);
    await _createIndexes(db);
    await _createFts(db);
    await db.execute(_collectionDdl);
    await _insertSeed(db);
  }

  Future<void> _createSchema(Database db, int version) async {
    await db.execute(_cardsDdl);
    await db.execute(_expansionsDdl);
    await _createIndexes(db);
    await _createFts(db);
    await db.execute(_collectionDdl);
    await _insertSeed(db);
  }

  Future<void> _ensureSeeded(Database db) async {
    final count =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM cards')) ??
            0;
    if (count == 0) await _insertSeed(db);
  }

  static const String _cardsDdl = '''
    CREATE TABLE IF NOT EXISTS cards (
      id TEXT PRIMARY KEY,
      clean_name TEXT NOT NULL,
      display_name TEXT NOT NULL,
      set_code TEXT NOT NULL,
      set_name TEXT NOT NULL,
      number TEXT NOT NULL,
      normalized_number TEXT NOT NULL,
      set_printed_total INTEGER,
      rarity TEXT,
      artist TEXT,
      release_date TEXT,
      image_path TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'Pokemon',
      sub_types TEXT,
      hp INTEGER,
      expansion_id TEXT,
      illustrator TEXT,
      has_normal INTEGER DEFAULT 0,
      has_holo INTEGER DEFAULT 0,
      has_reverse INTEGER DEFAULT 0,
      has_first_edition INTEGER DEFAULT 0,
      has_pokeball INTEGER DEFAULT 0,
      has_masterball INTEGER DEFAULT 0,
      price_standard REAL DEFAULT 2.50,
      price_reverse_holo REAL DEFAULT 4.50
    )''';

  static const String _expansionsDdl = '''
    CREATE TABLE IF NOT EXISTS expansions (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        series TEXT,
        release_date TEXT,
        card_count_official INTEGER,
        symbol_url TEXT,
        logo_url TEXT
    )''';

  static const String _ftsDdl = '''
    CREATE VIRTUAL TABLE IF NOT EXISTS cards_fts USING fts5(
      card_id UNINDEXED,
      name,
      set_name,
      set_code,
      number,
      artist,
      rarity,
      tokenize = 'unicode61 remove_diacritics 2'
    )''';

  static const String _collectionDdl = '''
    CREATE TABLE IF NOT EXISTS collection (
      card_id TEXT NOT NULL,
      variant TEXT NOT NULL,
      count INTEGER NOT NULL DEFAULT 1,
      custom_value REAL,
      PRIMARY KEY (card_id, variant)
    )''';

  Future<void> _insertSeed(Database db) async {
    final existingRows = await db.query('cards', columns: ['id']);
    final existingIds = {
      for (final r in existingRows) r['id'] as String? ?? '',
    };
    final batch = db.batch();
    var added = 0;
    for (final card in seedCards) {
      if (existingIds.contains(card.id)) continue;
      added++;
      batch.insert('cards', card.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore);
      if (_ftsOk) {
        batch.insert('cards_fts', {
          'card_id': card.id,
          'name': card.displayName,
          'set_name': card.setName,
          'set_code': card.setCode,
          'number': card.number,
          'artist': card.artist,
          'rarity': card.rarity,
        });
      }
    }
    if (added > 0) {
      await batch.commit(noResult: true);
    }
  }

  /// Distinct upper-case set codes in the catalog, for the shorthand
  /// parser ("SVI 198" only parses as a set code when SVI exists locally).
  Future<Set<String>> knownSetCodes() async {
    final db = await database;
    final rows =
        await db.rawQuery('SELECT DISTINCT UPPER(set_code) AS code FROM cards');
    return {for (final r in rows) r['code'] as String? ?? ''}..remove('');
  }

  /// Species appearing in the catalog, for typo correction (plan §4).
  Future<Set<String>> knownSpecies() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT clean_name FROM cards');
    return {
      for (final r in rows)
        TextNormalizer.normalize((r['clean_name'] as String? ?? '').split(' ').first),
    }..remove('');
  }

  /// Back-compat wrapper: first [limit] ranked results, no paging.
  Future<List<CardModel>> searchCards(
    String rawQuery, {
    CardVariant? variant,
    String? rarity,
    int limit = 60,
  }) async {
    final page = await searchCardsPaged(rawQuery,
        variant: variant, rarity: rarity, offset: 0, limit: limit);
    return page.items;
  }

  /// Smart search (plan §1–§4) with paging for infinite-scroll lazy
  /// loading: parse the shorthand, query FTS5 with prefix terms, fall
  /// back to typo correction on zero results, rank by the weighted
  /// relevance ladder, then slice `[offset, offset + limit)`.
  ///
  /// Ranking stays global (never `LIMIT` before rank), so page order
  /// is stable while scrolling. [CardPage.total] is the full ranked
  /// count before slicing; [CardPage.hasMore] drives the next fetch.
  Future<CardPage> searchCardsPaged(
    String rawQuery, {
    CardVariant? variant,
    String? rarity,
    int offset = 0,
    int limit = 36,
  }) async {
    final db = await database;
    final query = rawQuery.trim();
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit < 1 ? 1 : limit;

    if (query.isEmpty) {
      return _emptyQueryPage(db,
          variant: variant,
          rarity: rarity,
          offset: safeOffset,
          limit: safeLimit);
    }

    final parsed = QueryParser.parse(query,
        knownSetCodes: await knownSetCodes());

    // Candidate cap: ranked globally then sliced, so the cap only
    // bounds work per page fetch (FTS BM25 + LIKE merge on a local
    // 23k-row DB is still a few ms).
    const candidateCap = 2000;
    var results = await _ftsSearch(db, parsed, limit: candidateCap);
    // Prefix FTS is token-based: "mew*" cannot see inside "Mewtwo".
    // plan §3 wants Mewtwo reachable-but-ranked-last, so widen the net
    // with a substring LIKE pass merged under the FTS hits.
    if (parsed.nameTerms.isNotEmpty) {
      final extra =
          await _likeFallback(db, parsed, rawQuery, limit: candidateCap);
      final seen = results.map((c) => c.id).toSet();
      results = [
        ...results,
        for (final c in extra)
          if (seen.add(c.id)) c,
      ];
    }
    if (results.isEmpty && parsed.nameTerms.isNotEmpty) {
      results = await _typoFallback(db, parsed, limit: candidateCap);
    }
    if (results.isEmpty) {
      results = await _likeFallback(db, parsed, query, limit: candidateCap);
    }

    if (variant != null) {
      results = results.where(variant.existsOn).toList();
    }
    if (rarity != null && rarity.isNotEmpty) {
      final needle = TextNormalizer.normalize(rarity);
      results = results
          .where((c) => TextNormalizer.normalize(c.rarity).contains(needle))
          .toList();
    }

    final owned = await ownedCardIds();
    final ranked = CardRanking.rank(results, parsed, ownedIds: owned);
    return _slice(ranked, safeOffset, safeLimit);
  }

  /// Empty-query browse path: true SQL paging (`LIMIT`/`OFFSET` +
  /// `COUNT(*)`) ordered newest-first, then the usual ranking pass
  /// (score is ~flat with no terms; owned boost + date tiebreak apply).
  Future<CardPage> _emptyQueryPage(
    Database db, {
    CardVariant? variant,
    String? rarity,
    required int offset,
    required int limit,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (variant != null) {
      where.add('${_variantColumn(variant)} = 1');
    }
    if (rarity != null && rarity.isNotEmpty) {
      where.add('rarity LIKE ?');
      args.add('%$rarity%');
    }
    final whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final total = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM cards $whereSql', args)) ??
        0;
    final rows = await db.rawQuery(
      'SELECT * FROM cards $whereSql '
      'ORDER BY release_date DESC, display_name ASC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
    final cards = rows.map(CardModel.fromMap).toList();
    // Empty-query order is release_date DESC (SQL above); ranking with
    // no terms would only add the owned boost, so keep SQL order for
    // stable paging (wrapper searchCards('') matches this exactly).
    final ranked = cards;
    return CardPage(
      items: ranked,
      total: total,
      offset: offset,
      hasMore: offset + ranked.length < total,
    );
  }

  static CardPage _slice(List<CardModel> ranked, int offset, int limit) {
    if (offset >= ranked.length) {
      return CardPage(
          items: const [], total: ranked.length, offset: offset, hasMore: false);
    }
    final end = (offset + limit).clamp(0, ranked.length);
    final items = ranked.sublist(offset, end);
    return CardPage(
      items: items,
      total: ranked.length,
      offset: offset,
      hasMore: end < ranked.length,
    );
  }

  Future<List<CardModel>> _ftsSearch(Database db, ParsedQuery parsed,
      {required int limit}) async {
    final match = parsed.ftsMatch;
    final where = <String>[];
    final args = <Object?>[];

    if (parsed.setCode != null) {
      where.add('UPPER(cards.set_code) = ?');
      args.add(parsed.setCode!.toUpperCase());
    }
    if (parsed.number != null) {
      where.add('cards.normalized_number = ?');
      args.add(parsed.number);
    }
    if (parsed.printedTotal != null) {
      where.add('cards.set_printed_total = ?');
      args.add(parsed.printedTotal);
    }

    if (match != null && _ftsOk) {
      final ftsWhere = ['cards_fts MATCH ?', ...where];
      final ftsArgs = [match, ...args];
      try {
        final rows = await db.rawQuery(
          'SELECT cards.* FROM cards JOIN cards_fts ON cards.id = cards_fts.card_id '
          'WHERE ${ftsWhere.join(' AND ')} ORDER BY bm25(cards_fts) LIMIT ?',
          [...ftsArgs, limit],
        );
        return rows.map(CardModel.fromMap).toList();
      } on DatabaseException {
        // Fall back to direct cards table query below if FTS fails
      }
    }

    if (where.isEmpty) return [];

    try {
      final rows = await db.rawQuery(
        'SELECT cards.* FROM cards WHERE ${where.join(' AND ')} LIMIT ?',
        [...args, limit],
      );
      return rows.map(CardModel.fromMap).toList();
    } on DatabaseException {
      return [];
    }
  }

  /// Levenshtein <= 2 against catalog species, then fetch their cards.
  Future<List<CardModel>> _typoFallback(Database db, ParsedQuery parsed,
      {required int limit}) async {
    final species = await knownSpecies();
    for (final term in parsed.nameTerms) {
      final corrected = TypoCorrector.correct(term, species);
      if (corrected == null) continue;
      final correctedQuery = ParsedQuery(
        nameTerms: [
          for (final t in parsed.nameTerms) t == term ? corrected : t,
        ],
        setCode: parsed.setCode,
        number: parsed.number,
        printedTotal: parsed.printedTotal,
      );
      final results = await _ftsSearch(db, correctedQuery, limit: limit);
      if (results.isNotEmpty) return results;
      final rows = await db.query('cards',
          where: 'clean_name LIKE ?',
          whereArgs: ['$corrected%'],
          limit: limit);
      if (rows.isNotEmpty) return rows.map(CardModel.fromMap).toList();
    }
    return [];
  }

  /// Last-resort substring search (numbers, codes, partial names).
  Future<List<CardModel>> _likeFallback(
      Database db, ParsedQuery parsed, String raw, {required int limit}) async {
    // Match each name term separately so "Mew" also reaches Mewtwo
    // (substring), not just whole-query phrases.
    final where = <String>[];
    final args = <Object?>[];
    for (final term in parsed.nameTerms) {
      where.add('clean_name LIKE ?');
      args.add('%$term%');
    }
    final needle = '%${TextNormalizer.normalize(raw)}%';
    where.addAll(['number LIKE ?', 'set_code LIKE ?']);
    args.addAll([needle, needle]);
    if (parsed.number != null) {
      where.add('normalized_number = ?');
      args.add(parsed.number);
    }
    final rows = await db.rawQuery(
      'SELECT * FROM cards WHERE ${where.join(' OR ')} LIMIT ?',
      [...args, limit],
    );
    return rows.map(CardModel.fromMap).toList();
  }

  Future<List<ExpansionModel>> getAllExpansions() async {
    final db = await database;
    final rows = await db.query('expansions', orderBy: 'release_date DESC');
    if (rows.isEmpty) {
      final setRows = await db.rawQuery('SELECT DISTINCT set_code, set_name, release_date FROM cards');
      return [
        for (final r in setRows)
          ExpansionModel(
            id: r['set_code'] as String? ?? '',
            name: r['set_name'] as String? ?? '',
            releaseDate: r['release_date'] as String?,
          ),
      ];
    }
    return rows.map(ExpansionModel.fromMap).toList();
  }

  Future<List<String>> getDistinctRarities() async {
    final db = await database;
    final rows = await db.rawQuery(
        "SELECT DISTINCT rarity FROM cards WHERE rarity IS NOT NULL AND rarity != '' ORDER BY rarity ASC");
    return [for (final r in rows) r['rarity'] as String? ?? ''].where((s) => s.isNotEmpty).toList();
  }

  Future<List<String>> getDistinctIllustrators() async {
    final db = await database;
    final rows = await db.rawQuery(
        "SELECT DISTINCT illustrator FROM cards WHERE illustrator IS NOT NULL AND illustrator != '' ORDER BY illustrator ASC");
    return [for (final r in rows) r['illustrator'] as String? ?? ''].where((s) => s.isNotEmpty).toList();
  }

  Future<CardModel?> cardById(String id) async {
    final db = await database;
    final rows = await db.query('cards', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : CardModel.fromMap(rows.first);
  }

  // ------------------------------------------------------------------
  // Collection (the user's physical binder)
  // ------------------------------------------------------------------

  Future<void> addCopy(String cardId, CardVariant variant, {double? customValue}) =>
      addCopies(cardId, variant, 1, customValue: customValue);

  Future<void> addCopies(String cardId, CardVariant variant, int count, {double? customValue}) async {
    if (count <= 0) return;
    final db = await database;
    await db.rawInsert(
      'INSERT INTO collection (card_id, variant, count, custom_value) VALUES (?, ?, ?, ?) '
      'ON CONFLICT(card_id, variant) DO UPDATE SET count = count + ?, custom_value = COALESCE(?, custom_value)',
      [cardId, variant.dbKey, count, customValue, count, customValue],
    );
  }

  Future<void> removeCopy(String cardId, CardVariant variant) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE collection SET count = count - 1 '
        'WHERE card_id = ? AND variant = ? AND count > 0',
        [cardId, variant.dbKey],
      );
      await txn.delete('collection',
          where: 'card_id = ? AND variant = ? AND count <= 0',
          whereArgs: [cardId, variant.dbKey]);
    });
  }

  /// `"cardId_variantKey" -> copies` for every owned finish.
  Future<Map<String, int>> collectionCounts() async {
    final db = await database;
    final rows =
        await db.query('collection', where: 'count > 0');
    return {
      for (final r in rows)
        '${r['card_id']}_${r['variant']}': (r['count'] as num?)?.toInt() ?? 0,
    };
  }

  Future<Set<String>> ownedCardIds() async {
    final db = await database;
    final rows = await db.rawQuery(
        'SELECT DISTINCT card_id FROM collection WHERE count > 0');
    return {for (final r in rows) r['card_id'] as String? ?? ''}..remove('');
  }

  /// Every owned (card, variant) pair with its copy count and custom value, newest first —
  /// backs the Collection tab.
  Future<List<(CardModel, CollectionItem)>> ownedItems() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT cards.*, collection.variant AS owned_variant, '
      'collection.count AS owned_count, collection.custom_value FROM collection '
      'JOIN cards ON cards.id = collection.card_id '
      'WHERE collection.count > 0 '
      'ORDER BY cards.release_date DESC, cards.display_name ASC',
    );
    return [
      for (final r in rows)
        (
          CardModel.fromMap(r),
          CollectionItem(
            cardId: r['id'] as String? ?? '',
            variant:
                CardVariant.fromDbKey(r['owned_variant'] as String? ?? 'normal'),
            count: (r['owned_count'] as num?)?.toInt() ?? 0,
            customValue: (r['custom_value'] as num?)?.toDouble(),
          ),
        ),
    ];
  }

  Future<int> totalOwnedCopies() async {
    final db = await database;
    return Sqflite.firstIntValue(
            await db.rawQuery('SELECT COALESCE(SUM(count), 0) FROM collection')) ??
        0;
  }

  /// Total market value sum across all owned items in the collection.
  Future<double> totalPortfolioValue() async {
    final items = await ownedItems();
    double sum = 0.0;
    for (final (card, item) in items) {
      final unitValue = item.customValue ?? card.priceForVariant(item.variant);
      sum += unitValue * item.count;
    }
    return sum;
  }

  /// Insert or update a card fetched from online API into the local catalog.
  Future<void> upsertCard(CardModel card) async {
    final db = await database;
    await db.insert('cards', card.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    if (_ftsOk) {
      await db.insert('cards_fts', {
        'card_id': card.id,
        'name': card.displayName,
        'set_name': card.setName,
        'set_code': card.setCode,
        'number': card.number,
        'artist': card.artist,
        'rarity': card.rarity,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static String _variantColumn(CardVariant variant) => switch (variant) {
        CardVariant.normal => 'has_normal',
        CardVariant.holo => 'has_holo',
        CardVariant.reverse => 'has_reverse',
        CardVariant.firstEdition => 'has_first_edition',
        CardVariant.pokeball => 'has_pokeball',
        CardVariant.masterball => 'has_masterball',
      };

  /// Closes and forgets the cached handle (tests).
  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
  }

  static bool get isDesktop =>
      !kIsWeb &&
      (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
}
