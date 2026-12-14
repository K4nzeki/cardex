import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/services/image_pack_importer.dart';
import 'package:cardex/services/offline_image_store.dart';
import 'package:cardex/services/ownership_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory sourceDir;
  late Directory targetDir;
  late File zipFile;

  setUp(() async {
    OwnershipService.instance.debugSetOwned('a', true);
    OwnershipService.instance.debugSetOwned('b', true);
    OwnershipService.instance.debugSetOwned('c', true);

    // Create temp source dir with tiny dummy webp files
    sourceDir = await Directory.systemTemp.createTemp('pack_source_');
    targetDir = await Directory.systemTemp.createTemp('pack_target_');

    // Configure offline store to use targetDir
    OfflineImageStore.debugDirectory = targetDir;

    // 3 valid webp files - tiny dummy bytes
    final validNames = ['a.webp', 'b.webp', 'c.webp'];
    for (final name in validNames) {
      await File('${sourceDir.path}/$name')
          .writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]); // dummy header
    }

    // Build zip
    final encoder = ZipFileEncoder()..create('${sourceDir.path}/pack.zip');
    for (final name in validNames) {
      await encoder.addFile(File('${sourceDir.path}/$name'), name);
    }

    // Manual ZIP injection for malicious entries: Use raw archive creation.
    // We close the encoder first, then recreate with malicious content by writing a custom zip.
    encoder.close();

    // Create a malicious zip using Archive & ZipEncoder
    final archive = Archive();
    for (final name in validNames) {
      final bytes = await File('${sourceDir.path}/$name').readAsBytes();
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    archive.addFile(ArchiveFile('../evil.webp', 3, [1, 2, 3]));
    archive.addFile(ArchiveFile('a/b.webp', 3, [1, 2, 3]));
    archive.addFile(ArchiveFile('notes.txt', 4, utf8.encode('text')));
    archive.addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')));

    final zipBytes = ZipEncoder().encode(archive);
    zipFile = File('${sourceDir.path}/pack.zip');
    await zipFile.writeAsBytes(zipBytes);
  });

  tearDown(() async {
    OfflineImageStore.debugDirectory = null;
    await OfflineImageStore.instance.resetForTest();
    if (await sourceDir.exists()) await sourceDir.delete(recursive: true);
    if (await targetDir.exists()) await targetDir.delete(recursive: true);
  });

  test('importFromZip imports valid webp, rejects unsafe, second run skips', () async {
    final store = OfflineImageStore.instance;
    await store.init();

    // First import
    final result = await ImagePackImporter.instance.importFromZip(zipFile);
    expect(result.error, isNull);
    expect(result.imported, 3);
    expect(result.rejected, 3);

    // Verify exactly 3 files written
    final files = await targetDir.list().toList();
    expect(files.length, 3);
    expect(await File('${targetDir.path}/a.webp').exists(), isTrue);
    expect(await File('${targetDir.path}/b.webp').exists(), isTrue);
    expect(await File('${targetDir.path}/c.webp').exists(), isTrue);

    // Ensure nothing outside target: sourceDir should not have evil.webp leaked
    expect(await File('${targetDir.parent.path}/evil.webp').exists(), isFalse);
    expect(await File('${sourceDir.parent.path}/evil.webp').exists(), isFalse);

    // Second import should skip all 3
    final result2 = await ImagePackImporter.instance.importFromZip(zipFile);
    expect(result2.imported, 0);
    expect(result2.skipped, 3);
  });

  test('importFromZip skips unowned files and counts skippedNotOwned', () async {
    OwnershipService.instance.debugReset();
    OwnershipService.instance.debugSetOwned('a', true); // only 'a' owned

    final store = OfflineImageStore.instance;
    await store.init();

    final result = await ImagePackImporter.instance.importFromZip(zipFile);
    expect(result.error, isNull);
    expect(result.imported, 1);
    expect(result.skippedNotOwned, 2);
    expect(await File('${targetDir.path}/a.webp').exists(), isTrue);
    expect(await File('${targetDir.path}/b.webp').exists(), isFalse);
    expect(await File('${targetDir.path}/c.webp').exists(), isFalse);
  });
}
