import 'package:cardex/database/database_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  test('Search by name, set code, collector number, and combinations', () async {
    final db = DatabaseService.instance;

    // Test name search
    final pikachuResults = await db.searchCards('pikachu');
    expect(pikachuResults, isNotEmpty);

    // Test set code search
    final setResults = await db.searchCards('MEW');
    expect(setResults, isNotEmpty);

    // Test collector number search
    final numResults = await db.searchCards('25');
    expect(numResults, isNotEmpty);

    // Test combined search
    final combinedResults = await db.searchCards('pikachu 25');
    expect(combinedResults, isNotEmpty);
  });
}
