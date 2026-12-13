import 'package:cardex/database/database_service.dart';
import 'package:cardex/main.dart';
import 'package:cardex/screens/browse_screen.dart';
import 'package:cardex/widgets/skeleton_card.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    DatabaseService.debugDatabaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    await DatabaseService.instance.close();
    DatabaseService.debugDatabaseFactory = null;
  });

  testWidgets('App boots to Browse tab with seeded catalog grid',
      (tester) async {
    await tester.pumpWidget(const CardexApp());
    // Large-title iOS nav + search field render immediately.
    expect(find.text('Cardex'), findsWidgets);
    expect(find.byType(BrowseScreen), findsOneWidget);
    // Skeleton tiles show while the first page is still loading
    // (lazy loading: no blank spinner, no layout jump).
    await tester.pump();
    expect(find.byType(SkeletonCard), findsWidgets);

    // Real I/O (FFI SQLite) completes only in the real-async zone.
    // Give the browse screen's initial search time to land, then pump.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Cards may still be resolving (network images aside); the catalog
    // query itself is covered by database_search_test.dart. Here we
    // assert the tab shell + search chrome are present and stable.
    expect(find.textContaining('SVI 198', skipOffstage: false), findsWidgets);
    expect(find.text('Browse'), findsOneWidget);
    // Flush any debounce/frame timers so the fake-async binding has no
    // pending timer at teardown.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(const SizedBox());
    // Let the 120ms debounce + any scheduled search settle.
    await tester.pump(const Duration(seconds: 12));
  });
}
