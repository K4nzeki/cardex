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

    final db = await openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );

    await seedDemoCardsIfEmptyWithDb(db);
    await seedDemoWishlistIfEmptyWithDb(db);
    return db;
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
        hp INTEGER,
        category TEXT NOT NULL DEFAULT 'pokemon',
        sub_types TEXT,
        rarity TEXT,
        expansion_id TEXT,
        illustrator TEXT,
        UNIQUE(card_id, variant)
      )
    ''');

    await db.execute('''
      CREATE TABLE wishlist (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        card_id TEXT NOT NULL,
        name TEXT NOT NULL,
        set_name TEXT,
        collector_number TEXT,
        price_usd REAL,
        image_url TEXT,
        added_at INTEGER NOT NULL,
        UNIQUE(card_id)
      )
    ''');

    await db.execute('CREATE INDEX idx_scanned_at ON cards(scanned_at);');
    await db.execute('CREATE INDEX idx_price_usd ON cards(price_usd);');
    await db.execute('CREATE INDEX idx_dex_id ON cards(dex_id);');
    await db.execute('CREATE INDEX idx_wishlist_added ON wishlist(added_at);');
    await db.execute('CREATE INDEX idx_category ON cards(category);');
    await db.execute('CREATE INDEX idx_rarity ON cards(rarity);');
    await db.execute('CREATE INDEX idx_expansion_id ON cards(expansion_id);');
    await db.execute('CREATE INDEX idx_illustrator ON cards(illustrator);');
    await db.execute('CREATE INDEX idx_hp ON cards(hp);');
  }


  Future<void> seedDemoCardsIfEmptyWithDb(Database db) async {
    try {
      final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM cards')) ?? 0;
      if (count == 0) {
        final demoCards = [
          {
            'card_id': 'swsh3.5-VMAX',
            'name': 'Charizard VMAX (Rainbow)',
            'set_name': 'Champion\'s Path',
            'collector_number': '074/073',
            'dex_id': 6,
            'variant': 'Holofoil',
            'local_image_path': 'https://images.tcgdex.net/en/swsh/swsh3.5/VMAX/high.webp',
            'price_usd': 245.50,
            'quantity': 1,
            'scanned_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 5,
          },
          {
            'card_id': 'sv3.5-173',
            'name': 'Pikachu (151 Illustration)',
            'set_name': 'Scarlet & Violet: 151',
            'collector_number': '173/165',
            'dex_id': 25,
            'variant': 'Secret Rare',
            'local_image_path': 'https://images.tcgdex.net/en/sv/sv3.5/173/high.webp',
            'price_usd': 115.00,
            'quantity': 2,
            'scanned_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 4,
          },
          {
            'card_id': 'swsh7-215',
            'name': 'Umbreon VMAX (Alt Art)',
            'set_name': 'Evolving Skies',
            'collector_number': '215/203',
            'dex_id': 197,
            'variant': 'Alternate Art',
            'local_image_path': 'https://images.tcgdex.net/en/swsh/swsh7/215/high.webp',
            'price_usd': 680.00,
            'quantity': 1,
            'scanned_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 3,
          },
          {
            'card_id': 'swsh7-218',
            'name': 'Rayquaza VMAX',
            'set_name': 'Evolving Skies',
            'collector_number': '218/203',
            'dex_id': 384,
            'variant': 'Secret Rare',
            'local_image_path': 'https://images.tcgdex.net/en/swsh/swsh7/218/high.webp',
            'price_usd': 310.00,
            'quantity': 1,
            'scanned_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 2,
          },
          {
            'card_id': 'swsh12.5-GG44',
            'name': 'Mewtwo VSTAR',
            'set_name': 'Crown Zenith',
            'collector_number': 'GG44/GG70',
            'dex_id': 150,
            'variant': 'Galarian Gallery',
            'local_image_path': 'https://images.tcgdex.net/en/swsh/swsh12.5/GG44/high.webp',
            'price_usd': 72.50,
            'quantity': 1,
            'scanned_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 1,
          },
          {
            'card_id': 'swsh12-186',
            'name': 'Lugia V (Alternate Art)',
            'set_name': 'Silver Tempest',
            'collector_number': '186/195',
            'dex_id': 249,
            'variant': 'Alternate Art',
            'local_image_path': 'https://images.tcgdex.net/en/swsh/swsh12/186/high.webp',
            'price_usd': 145.00,
            'quantity': 1,
            'scanned_at': DateTime.now().millisecondsSinceEpoch,
          },
        ];

        for (final cardMap in demoCards) {
          try {
            await db.insert('cards', cardMap, conflictAlgorithm: ConflictAlgorithm.ignore);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> seedDemoWishlistIfEmptyWithDb(Database db) async {
    try {
      final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM wishlist')) ?? 0;
      if (count == 0) {
        final demoWishlist = [
          {
            'card_id': 'swsh12-186-wish',
            'name': 'Lugia V (Alternate Art)',
            'set_name': 'Silver Tempest',
            'collector_number': '186/195',
            'price_usd': 145.00,
            'image_url': 'https://images.tcgdex.net/en/swsh/swsh12/186/high.webp',
            'added_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 2,
          },
          {
            'card_id': 'swsh7-194-wish',
            'name': 'Rayquaza V (Alternate Art)',
            'set_name': 'Evolving Skies',
            'collector_number': '194/203',
            'price_usd': 120.00,
            'image_url': 'https://images.tcgdex.net/en/swsh/swsh7/194/high.webp',
            'added_at': DateTime.now().millisecondsSinceEpoch - 86400000 * 1,
          },
          {
            'card_id': 'swsh8-269-wish',
            'name': 'Mew VMAX (Alternate Art)',
            'set_name': 'Fusion Strike',
            'collector_number': '269/264',
            'price_usd': 95.00,
            'image_url': 'https://images.tcgdex.net/en/swsh/swsh8/269/high.webp',
            'added_at': DateTime.now().millisecondsSinceEpoch,
          },
        ];

        for (final item in demoWishlist) {
          try {
            await db.insert('wishlist', item, conflictAlgorithm: ConflictAlgorithm.ignore);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE cards ADD COLUMN dex_id INTEGER;');
      await db.execute('CREATE INDEX idx_dex_id ON cards(dex_id);');
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS wishlist (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          card_id TEXT NOT NULL,
          name TEXT NOT NULL,
          set_name TEXT,
          collector_number TEXT,
          price_usd REAL,
          image_url TEXT,
          added_at INTEGER NOT NULL,
          UNIQUE(card_id)
        )
      ''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_wishlist_added ON wishlist(added_at);');
    }
    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE cards ADD COLUMN hp INTEGER;');
        await db.execute("ALTER TABLE cards ADD COLUMN category TEXT NOT NULL DEFAULT 'pokemon';");
        await db.execute('ALTER TABLE cards ADD COLUMN sub_types TEXT;');
        await db.execute('ALTER TABLE cards ADD COLUMN rarity TEXT;');
        await db.execute('ALTER TABLE cards ADD COLUMN expansion_id TEXT;');
        await db.execute('ALTER TABLE cards ADD COLUMN illustrator TEXT;');
        await db.execute('CREATE INDEX idx_category ON cards(category);');
        await db.execute('CREATE INDEX idx_rarity ON cards(rarity);');
        await db.execute('CREATE INDEX idx_expansion_id ON cards(expansion_id);');
        await db.execute('CREATE INDEX idx_illustrator ON cards(illustrator);');
        await db.execute('CREATE INDEX idx_hp ON cards(hp);');
      } catch (_) {}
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

  Future<List<Map<String, dynamic>>> getWishlistCards() async {
    final db = await database;
    return await db.query('wishlist', orderBy: 'added_at DESC');
  }

  Future<int> insertWishlistCard(Map<String, dynamic> card) async {
    final db = await database;
    return await db.insert('wishlist', card, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteWishlistCard(int id) async {
    final db = await database;
    await db.delete('wishlist', where: 'id = ?', whereArgs: [id]);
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
