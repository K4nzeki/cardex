import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:cardex/services/offline_image_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('offline_store_test');
    OfflineImageStore.debugDirectory = tmp;
  });

  tearDown(() async {
    OfflineImageStore.debugDirectory = null;
    await OfflineImageStore.instance.resetForTest();
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  test('fileForUrl maps URL last segment to an imported file', () async {
    await File(p.join(tmp.path, 'base1-1.webp')).writeAsBytes([1, 2, 3]);
    final store = OfflineImageStore.instance;
    await store.init();
    await store.refreshIndex();

    final file = store.fileForUrl('https://pub-example.r2.dev/base1-1.webp');
    expect(file, isNotNull);
    expect(p.basename(file!.path), 'base1-1.webp');
  });

  test('fileForUrl returns null for missing file', () async {
    final store = OfflineImageStore.instance;
    await store.init();
    await store.refreshIndex();
    expect(store.fileForUrl('https://pub-example.r2.dev/missing.webp'), isNull);
  });

  test('fileForUrl returns null for null or empty URL', () async {
    final store = OfflineImageStore.instance;
    await store.init();
    expect(store.fileForUrl(null), isNull);
    expect(store.fileForUrl(''), isNull);
  });

  test('refreshIndex picks up files added after init', () async {
    final store = OfflineImageStore.instance;
    await store.init();
    await store.refreshIndex();
    expect(store.fileCount, 0);

    await File(p.join(tmp.path, 'sv01-025.webp')).writeAsBytes([9]);
    await store.refreshIndex();

    expect(store.fileCount, 1);
    expect(
      store.fileForUrl('https://x.example/cards/sv01-025.webp'),
      isNotNull,
    );
  });
}
