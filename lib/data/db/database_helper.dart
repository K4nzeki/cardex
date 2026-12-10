import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../api/tcgdex_client.dart';
import '../../models/card_item.model.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('cardex.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    const dbName = 'cardex.db';
    final path = join(dbPath, dbName);

    return await openDatabase(
      path,
      version: 2,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE cards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        card_id TEXT NOT NULL,
        name TEXT NOT NULL,
        set_name TEXT,
        collector_number TEXT,
        dex_id INTEGER,
        variant TEXT NOT NULL,
        local_image_path TEXT NOT NULL,
        price_usd REAL,
        quantity INTEGER DEFAULT 1,
        scanned_at INTEGER NOT NULL,
        UNIQUE(card_id, variant)
      )
    ''');

    await db.execute('CREATE INDEX idx_scanned_at ON cards(scanned_at);');
    await db.execute('CREATE INDEX idx_price_usd ON cards(price_usd);');
    await db.execute('CREATE INDEX idx_dex_id ON cards(dex_id);');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE cards ADD COLUMN dex_id INTEGER;');
      await db.execute('CREATE INDEX idx_dex_id ON cards(dex_id);');
    }
  }

  Future<int> insertOrUpdateCard(CardItem card) async {
    final db = await database;
    final existing = await getCardByVariant(card.cardId, card.variant);
    if (existing != null && existing.id != null) {
      final newQuantity = existing.quantity + card.quantity;
      await db.update(
        'cards',
        {'quantity': newQuantity},
        where: 'id = ?',
        whereArgs: [existing.id],
      );
      return existing.id!;
    } else {
      return await db.insert('cards', card.toMap());
    }
  }

  Future<List<CardItem>> getCards(String orderBy) async {
    final db = await database;
    String orderQuery;

    switch (orderBy) {
      case 'dex_asc':
        orderQuery = 'dex_id IS NULL, dex_id ASC, name ASC';
        break;
      case 'dex_desc':
        orderQuery = 'dex_id IS NULL, dex_id DESC, name ASC';
        break;
      case 'oldest':
        orderQuery = 'scanned_at ASC';
        break;
      case 'highest_value':
        orderQuery = 'price_usd IS NULL, price_usd DESC, name ASC';
        break;
      case 'newest':
      default:
        orderQuery = 'scanned_at DESC';
        break;
    }

    final result = await db.query('cards', orderBy: orderQuery);
    return result.map((json) => CardItem.fromMap(json)).toList();
  }

  Future<void> deleteCard(int id) async {
    final db = await database;
    await db.delete('cards', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateQuantity(int id, int quantity) async {
    final db = await database;
    await db.update('cards', {'quantity': quantity}, where: 'id = ?', whereArgs: [id]);
  }

  Future<CardItem?> getCardByVariant(String cardId, String variant) async {
    final db = await database;
    final result = await db.query(
      'cards',
      where: 'card_id = ? AND variant = ?',
      whereArgs: [cardId, variant],
    );
    if (result.isNotEmpty) {
      return CardItem.fromMap(result.first);
    }
    return null;
  }

  Future<void> backfillDexIds(TCGdexClient tcgClient) async {
    try {
      final db = await database;
      final unmapped = await db.query('cards', where: 'dex_id IS NULL');
      for (final row in unmapped) {
        final id = row['id'] as int;
        final cardId = row['card_id'] as String;
        final detail = await tcgClient.getCardDetail(cardId);
        if (detail != null && detail['dexId'] is List && (detail['dexId'] as List).isNotEmpty) {
          final firstDex = (detail['dexId'] as List).first;
          if (firstDex is int) {
            await db.update('cards', {'dex_id': firstDex}, where: 'id = ?', whereArgs: [id]);
          }
        }
      }
    } catch (_) {
      // Fail silently offline
    }
  }
}
