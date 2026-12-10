import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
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
      version: 1,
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
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Versioned migration stub
  }

  Future<int> insertOrUpdateCard(CardItem card) async {
    final db = await database;
    try {
      return await db.insert('cards', card.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (e) {
      // Handle unique constraint increment if needed or replace
      rethrow;
    }
  }

  Future<List<CardItem>> getCards(String orderBy) async {
    final db = await database;
    String orderQuery = 'scanned_at DESC';
    if (orderBy == 'oldest') {
      orderQuery = 'scanned_at ASC';
    } else if (orderBy == 'highest_value') {
      orderQuery = 'price_usd DESC NULLS LAST';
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
}
