import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:cardex/database/database_service.dart';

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

  test('debug mew search', () async {
    final q = 'Mew';
    final cards = await DatabaseService.instance.searchCards(q);
    final ids = cards.map((c) => '${c.id} (${c.displayName}, setCode=${c.setCode}, clean=${c.cleanName})').toList();
    print('Query: $q');
    print('Results (${cards.length}):');
    for (final id in ids) print('  $id');
    print('Index sv3pt5-151: ${cards.map((c)=>c.id).toList().indexOf('sv3pt5-151')}');
    print('Index base1-10: ${cards.map((c)=>c.id).toList().indexOf('base1-10')}');
    expect(cards, isNotEmpty);
  });
}
