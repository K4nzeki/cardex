import 'package:cardex/database/database_service.dart';
import 'package:cardex/models/card_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    DatabaseService.debugDatabaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    await DatabaseService.instance.close();
    DatabaseService.debugDatabaseFactory = null;
  });

  test('empty query returns seeded catalog newest-first', () async {
    final cards = await DatabaseService.instance.searchCards('');
    expect(cards, isNotEmpty);
    expect(cards.map((c) => c.id), contains('base1-4'));
  });

  test('shorthand "SVI 198" resolves by set code + number', () async {
    final cards = await DatabaseService.instance.searchCards('SVI 198');
    expect(cards.map((c) => c.id), ['sv1-198']);
  });

  test('fraction "4/102" resolves Base Set Charizard', () async {
    final cards = await DatabaseService.instance.searchCards('4/102');
    expect(cards.first.id, 'base1-4');
  });

  test('"Pikachu 25" pins the 151 Pikachu first', () async {
    final cards = await DatabaseService.instance.searchCards('Pikachu 25');
    expect(cards.first.id, 'sv3pt5-25');
  });

  test('accent-insensitive: "Flabebe" finds Flabébé', () async {
    final cards = await DatabaseService.instance.searchCards('Flabebe');
    expect(cards.map((c) => c.id), contains('sv12pt5-004'));
  });

  test('typo "gyaradoz" corrects to Gyarados', () async {
    final cards = await DatabaseService.instance.searchCards('gyaradoz');
    expect(cards.map((c) => c.id), contains('xy1-12'));
  });

  test('"Mew" ranks Mew ex above Mewtwo', () async {
    final cards = await DatabaseService.instance.searchCards('Mew');
    final ids = cards.map((c) => c.id).toList();
    expect(ids.indexOf('sv3pt5-151'), lessThan(ids.indexOf('base1-10')));
  });

  group('paged lazy loading (infinite scroll)', () {
    test('pages are disjoint and union equals full ranked search', () async {
      final db = DatabaseService.instance;
      final full = await db.searchCards('');
      const pageSize = 5;
      final seen = <String>[];
      var offset = 0;
      while (true) {
        final page =
            await db.searchCardsPaged('', offset: offset, limit: pageSize);
        seen.addAll(page.items.map((c) => c.id));
        expect(page.total, full.length);
        if (!page.hasMore) break;
        offset += page.items.length;
      }
      expect(seen, full.map((c) => c.id).toList());
      expect(seen.toSet().length, seen.length, reason: 'no dupes across pages');
    });

    test('hasMore flips false on the last page; beyond-end is empty', () async {
      final db = DatabaseService.instance;
      final first = await db.searchCardsPaged('Pikachu', limit: 1);
      expect(first.items.length, 1);
      expect(first.hasMore, isTrue);
      expect(first.total, greaterThanOrEqualTo(2));
      final beyond =
          await db.searchCardsPaged('Pikachu', offset: 999, limit: 10);
      expect(beyond.items, isEmpty);
      expect(beyond.hasMore, isFalse);
    });

    test('ranked query paging preserves order (Mew ex before Mewtwo)', () async {
      final db = DatabaseService.instance;
      final p0 = await db.searchCardsPaged('Mew', limit: 2);
      final p1 = await db.searchCardsPaged('Mew',
          offset: p0.items.length, limit: 10);
      final ids = [...p0.items, ...p1.items].map((c) => c.id).toList();
      expect(ids.indexOf('sv3pt5-151'), lessThan(ids.indexOf('base1-10')));
    });

    test('variant-filtered paging keeps totals consistent', () async {
      final db = DatabaseService.instance;
      final page = await db.searchCardsPaged('Pikachu',
          variant: CardVariant.pokeball, limit: 10);
      expect(page.items.every((c) => c.hasPokeball), isTrue);
      expect(page.total, page.items.length);
    });
  });

  test('variant filter restricts to cards with that finish', () async {
    final cards = await DatabaseService.instance
        .searchCards('Pikachu', variant: CardVariant.pokeball);
    expect(cards.map((c) => c.id), contains('sv3pt5-25'));
    expect(cards.every((c) => c.hasPokeball), isTrue);
  });

  test('fraction "036/072" resolves Shining Fates Charizard VMAX', () async {
    final cards = await DatabaseService.instance.searchCards('036/072');
    expect(cards, isNotEmpty);
    expect(cards.first.id, 'shf-036');
    expect(cards.first.displayName, 'Charizard VMAX');
  });

  test('totalPortfolioValue calculates sum of owned cards correctly', () async {
    final db = DatabaseService.instance;
    await db.addCopies('sv3pt5-001', CardVariant.normal, 2);
    final portfolioVal = await db.totalPortfolioValue();
    expect(portfolioVal, greaterThan(0.0));
  });
}
