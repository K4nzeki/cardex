import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;

import 'offline_image_store.dart';
import 'ownership_service.dart';

class ImportResult {
  final int imported;
  final int skipped;
  final int rejected;
  final int skippedNotOwned;
  final String? error;

  const ImportResult({
    this.imported = 0,
    this.skipped = 0,
    this.rejected = 0,
    this.skippedNotOwned = 0,
    this.error,
  });

  bool get isSuccess => error == null;
}

class CancelToken {
  bool isCanceled = false;
  void cancel() => isCanceled = true;
}

class ImagePackImporter {
  ImagePackImporter._();
  static final ImagePackImporter instance = ImagePackImporter._();

  /// Import `.webp` files from a zip file on disk with strict security,
  /// streaming extract, and atomic `.part` renames.
  Future<ImportResult> importFromZip(
    File zipFile, {
    void Function(int done, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    if (!await zipFile.exists()) {
      return const ImportResult(error: 'Zip file does not exist.');
    }

    int imported = 0;
    int skipped = 0;
    int rejected = 0;
    int skippedNotOwned = 0;
    // Owned file names (safe-name by card id). A pack must never be
    // able to store images for unowned cards (rule 5).
    final ownedFileNames = {
      for (final id in OwnershipService.instance.ownedIds)
        OfflineImageStore.fileNameForCardId(id),
    };

    try {
      final input = InputFileStream(zipFile.path);
      final Archive archive;
      try {
        archive = ZipDecoder().decodeStream(input);
      } finally {
        input.close();
      }

      int manifestCount = 0;
      for (final file in archive) {
        if (file.name == 'manifest.json') {
          try {
            final bytes = file.readBytes();
            if (bytes != null) {
              final data =
                  jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>?;
              if (data != null && data['file_count'] is int) {
                manifestCount = data['file_count'] as int;
              }
            }
          } catch (_) {}
        }
      }

      final webpFiles = archive
          .where((f) => f.isFile && f.name.endsWith('.webp'))
          .toList();
      final total = manifestCount > 0 ? manifestCount : webpFiles.length;

      final targetDir = Directory(OfflineImageStore.instance.imagesDir);
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      int done = 0;
      for (final file in archive) {
        if (cancel?.isCanceled == true) {
          return ImportResult(
            imported: imported,
            skipped: skipped,
            rejected: rejected,
            skippedNotOwned: skippedNotOwned,
            error: 'Cancelled',
          );
        }

        if (file.name == 'manifest.json') {
          continue;
        }

        final name = file.name;
        if (name.contains('/') ||
            name.contains(r'\') ||
            name.contains('..') ||
            !name.toLowerCase().endsWith('.webp')) {
          rejected++;
          continue;
        }

        if (!file.isFile) {
          rejected++;
          continue;
        }

        if (!ownedFileNames.contains(name)) {
          skippedNotOwned++;
          done++;
          onProgress?.call(done, total);
          continue;
        }

        final finalPath = '${targetDir.path}/$name';
        final finalFile = File(finalPath);
        if (await finalFile.exists()) {
          skipped++;
          done++;
          onProgress?.call(done, total);
          continue;
        }

        final partPath = '$finalPath.part';
        final partFile = File(partPath);
        try {
          final out = OutputFileStream(partPath);
          file.writeContent(out);
          out.close();
          await partFile.rename(finalPath);
          imported++;
        } catch (_) {
          try {
            if (await partFile.exists()) await partFile.delete();
          } catch (_) {}
          rejected++;
        }

        done++;
        onProgress?.call(done, total);
      }

      await OfflineImageStore.instance.refreshIndex();
      OfflineImageStore.instance.bumpRevision();
      return ImportResult(
        imported: imported,
        skipped: skipped,
        rejected: rejected,
        skippedNotOwned: skippedNotOwned,
      );
    } catch (e) {
      return ImportResult(
        imported: imported,
        skipped: skipped,
        rejected: rejected,
        skippedNotOwned: skippedNotOwned,
        error: e.toString(),
      );
    }
  }

  /// Download pack zip with streamed request, progress reporting, and redirect support.
  Future<File> downloadPack(
    Uri url, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', url);
      final response = await client.send(request);

      if (response.statusCode >= 400) {
        throw HttpException(
          'Failed to download pack: HTTP ${response.statusCode}',
        );
      }

      final contentLength = response.contentLength ?? -1;
      final tempDir = Directory.systemTemp;
      final tempFile = File(
        '${tempDir.path}/cardex_pack_${DateTime.now().millisecondsSinceEpoch}.zip',
      );

      final sink = tempFile.openWrite();
      int received = 0;

      try {
        await for (final chunk in response.stream) {
          if (cancel?.isCanceled == true) {
            await sink.close();
            try {
              if (await tempFile.exists()) await tempFile.delete();
            } catch (_) {}
            throw Exception('Download cancelled');
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, contentLength);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return tempFile;
    } finally {
      client.close();
    }
  }

  /// Download, import, then delete the temporary downloaded zip.
  Future<ImportResult> downloadAndImport(
    Uri url, {
    void Function(int done, int total)? onProgress,
    void Function(int received, int total)? onDownloadProgress,
    CancelToken? cancel,
  }) async {
    File? tempZip;
    try {
      tempZip = await downloadPack(
        url,
        onProgress: onDownloadProgress,
        cancel: cancel,
      );
      final result = await importFromZip(
        tempZip,
        onProgress: onProgress,
        cancel: cancel,
      );
      return result;
    } catch (e) {
      return ImportResult(error: e.toString());
    } finally {
      if (tempZip != null) {
        try {
          if (await tempZip.exists()) await tempZip.delete();
        } catch (_) {}
      }
    }
  }
}
