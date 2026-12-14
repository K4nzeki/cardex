import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
// On Android the platform SQLite often ships without FTS5 (observed on
// RMX3760: "no such module: fts5"), which made the whole catalog fail to
// load. package:sqlite3 bundles its own SQLite with FTS5 enabled, so on
// Android (and desktop) we open via the FFI factory instead of the
// platform channel. iOS keeps the platform factory (FTS5 is present).
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    if (dart.library.html) 'database_factory_stub.dart' as ffi_factory;

import '../data/db/card_catalog_database.dart';
import '../data/db/card_catalog_matcher.dart';
import '../models/card_model.dart';
import '../services/ownership_service.dart';

/// The app's writable store: the user's binder only.
///
/// Card data itself is NOT stored here. It ships as the bundled
/// read-only catalog (`assets/database/card_catalog.db`, opened by
/// `CardCatalogDatabase`, queried via `CardCatalogMatcher`) — see
/// plan.md "How data and cards MUST be stored". This service keeps the
/// `collection` table (card, variant) -> copies owned, joined against
/// the catalog at read time, and delegates every catalog query
/// (`searchCardsPaged`, `cardById`, `getAllExpansions`, …) to the
/// matcher so screens keep one stable API. Existing installs keep
/// their `collection` rows: the legacy `cards`/`cards_fts` tables in
/// the old `cardex.db` are simply no longer read.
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
    final databasesDir = await getDatabasesPath();
    final path = p.join(databasesDir, 'cardex_user.db');
    final options = OpenDatabaseOptions(
      version: _schemaVersion,
      onCreate: _createSchema,
      onUpgrade: _onUpgrade,
      onOpen: _ensureCollectionTable,
    );
    if (_useFfiFactory) {
      return _ffiFactory().openDatabase(path, options: options);
    }
    return openDatabase(path, options: options);
  }


  Future<void> _createSchema(Database db, int version) async {
    await db.execute(_collectionDdl);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await db.execute(_collectionDdl);
  }

  Future<void> _ensureCollectionTable(Database db) async {
    await db.execute(_collectionDdl);
  }

  static const String _collectionDdl = '''
    CREATE TABLE IF NOT EXISTS collection (
      card_id TEXT NOT NULL,
      variant TEXT NOT NULL,
      count INTEGER NOT NULL DEFAULT 1,
      custom_value REAL,
      PRIMARY KEY (card_id, variant)
    )''';

  /// Catalog search, delegated to `CardCatalogMatcher` over the
  /// bundled read-only catalog. Signature unchanged for screens/tests.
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

  /// Smart search with paging for infinite-scroll lazy loading
  /// (plan.md §2/§4): shorthand parsing, accent-insensitive name
  /// matching, `card_ngrams` typo tolerance, set code/id and
  /// `local_id_key` collector-number matching — ranked
  /// collector-shorthand-first, then sliced `[offset, offset + limit)`.
  /// [CardPage.total] is the full ranked count before slicing.
  Future<CardPage> searchCardsPaged(
    String rawQuery, {
    CardVariant? variant,
    String? rarity,
    int offset = 0,
    int limit = 36,
  }) async {
    await database; // ensure the writable collection store is open
    final page = await CardCatalogMatcher.instance.queryCatalogCards(
      rawQuery,
      variant: variant,
      rarity: rarity,
      offset: offset,
      limit: limit,
    );
    return page;
  }

  Future<List<ExpansionModel>> getAllExpansions() =>
      CardCatalogMatcher.instance.expansions();

  Future<List<String>> getDistinctRarities() async {
    final db = await CardCatalogDatabase.instance.database;
    final rows = await db.rawQuery(
        "SELECT DISTINCT rarity FROM cards WHERE rarity IS NOT NULL AND rarity != '' ORDER BY rarity ASC");
    return [
      for (final r in rows) r['rarity'] as String? ?? ''
    ].where((s) => s.isNotEmpty).toList();
  }

  Future<List<String>> getDistinctIllustrators() async {
    final db = await CardCatalogDatabase.instance.database;
    final rows = await db.rawQuery(
        "SELECT DISTINCT illustrator FROM cards WHERE illustrator IS NOT NULL AND illustrator != '' ORDER BY illustrator ASC");
    return [
      for (final r in rows) r['illustrator'] as String? ?? ''
    ].where((s) => s.isNotEmpty).toList();
  }

  Future<CardModel?> cardById(String id) async {
    final card = await CardCatalogMatcher.instance.cardById(id);
    return card;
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
    try {
      await OwnershipService.instance.onAdded(cardId);
    } catch (_) {
      // Ownership bookkeeping must never break a successful write.
    }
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
    try {
      await OwnershipService.instance.onRemoved(cardId);
    } catch (_) {
      // Ownership bookkeeping must never break a successful write.
    }
  }

  /// `"cardId_variantKey" -> copies` for every owned finish.
  /// (The displayed variant is resolved from these counts via
  /// `CardVariant.savedOrDefaultFor` — the one source of truth shared
  /// by Browse tiles, Collection tiles, and Card details.)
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

  /// Distinct owned cards per expansion (`exp = owned distinct`), for
  /// set-level "owned / total" display. Computed from the owned set +
  /// catalog `expansion_id`, never from per-card UI data.
  Future<Map<String, int>> ownedCountsByExpansion() async {
    final owned = await ownedCardIds();
    if (owned.isEmpty) return const {};
    final catDb = await CardCatalogDatabase.instance.database;
    final out = <String, int>{};
    for (final id in owned) {
      final rows = await catDb.query('cards',
          columns: ['expansion_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) continue;
      final exp = rows.first['expansion_id'] as String? ?? '';
      if (exp.isEmpty) continue;
      out[exp] = (out[exp] ?? 0) + 1;
    }
    return out;
  }

  /// Cards in [expansionId] whose ids are in [ids], matched via the
  /// catalog (used to bound Browse grids to owned/search contexts
  /// without changing matcher SQL).
  Future<List<CardModel>> cardsByIdsInExpansion(
      String expansionId, Set<String> ids) async {
    if (ids.isEmpty) return const [];
    final catDb = await CardCatalogDatabase.instance.database;
    final rows = await catDb.query('cards',
        where: 'expansion_id = ?', whereArgs: [expansionId]);
    return [
      for (final r in rows)
        if (ids.contains(r['id'] as String? ?? '')) CardModel.fromCatalogMap(r),
    ];
  }

  /// Every owned (card, variant) pair with its copy count and custom
  /// value, newest first — backs the Collection tab. Cards are read
  /// from the bundled catalog; rows whose card no longer exists in the
  /// catalog are skipped.
  Future<List<(CardModel, CollectionItem)>> ownedItems() async {
    final db = await database;
    final rows = await db.query('collection',
        where: 'count > 0', orderBy: 'card_id ASC');
    final catalog = CardCatalogDatabase.instance.database;
    final items = <(CardModel, CollectionItem)>[];
    for (final r in rows) {
      final cardId = r['card_id'] as String? ?? '';
      if (cardId.isEmpty) continue;
      final catDb = await catalog;
      final catRows = await catDb
          .query('cards', where: 'id = ?', whereArgs: [cardId], limit: 1);
      if (catRows.isEmpty) continue;
      final card = CardModel.fromCatalogMap(catRows.first);
      var printedTotal = card.printedTotal;
      if (printedTotal == null && card.expansionId.isNotEmpty) {
        final expRows = await catDb.query('expansions',
            columns: ['card_count_official'],
            where: 'id = ?',
            whereArgs: [card.expansionId],
            limit: 1);
        if (expRows.isNotEmpty) {
          printedTotal =
              (expRows.first['card_count_official'] as num?)?.toInt();
        }
      }
      items.add((
        printedTotal == card.printedTotal
            ? card
            : CardModel(
                id: card.id,
                cleanName: card.cleanName,
                displayName: card.displayName,
                setCode: card.setCode,
                setName: card.setName,
                number: card.number,
                normalizedNumber: card.normalizedNumber,
                printedTotal: printedTotal,
                rarity: card.rarity,
                artist: card.artist,
                releaseDate: card.releaseDate,
                imagePath: card.imagePath,
                category: card.category,
                subTypes: card.subTypes,
                types: card.types,
                hp: card.hp,
                expansionId: card.expansionId,
                illustrator: card.illustrator,
                hasNormal: card.hasNormal,
                hasHolo: card.hasHolo,
                hasReverse: card.hasReverse,
                hasFirstEdition: card.hasFirstEdition,
                priceStandard: card.priceStandard,
                priceReverseHolo: card.priceReverseHolo,
              ),
        CollectionItem(
          cardId: cardId,
          variant:
              CardVariant.fromDbKey(r['variant'] as String? ?? 'normal'),
          count: (r['count'] as num?)?.toInt() ?? 0,
          customValue: (r['custom_value'] as num?)?.toDouble(),
        ),
      ));
    }
    items.sort((a, b) {
      final byDate = b.$1.releaseDate.compareTo(a.$1.releaseDate);
      if (byDate != 0) return byDate;
      return a.$1.displayName.compareTo(b.$1.displayName);
    });
    return items;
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

  /// The catalog is bundled and read-only; online-sync upserts are a
  /// no-op now that data ships in `assets/database/card_catalog.db`
  /// (rebuild it with `tools/build_card_catalog.py`). Kept so existing
  /// callers (`PokemonApiService`) compile unchanged.
  Future<void> upsertCard(CardModel card) async {}

  /// Closes and forgets the cached handles (tests).
  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
    await CardCatalogDatabase.instance.close();
  }

  static bool get isDesktop =>
      !kIsWeb &&
      (Platform.isLinux || Platform.isMacOS || Platform.isWindows);
}
