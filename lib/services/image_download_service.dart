import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/db/card_catalog_database.dart';
import '../database/database_service.dart';
import 'offline_image_store.dart';
import 'ownership_service.dart';

typedef ImageDownloadUrlResolver = Future<String?> Function(String cardId);
typedef ImageDownloadSleep = Future<void> Function(Duration duration);

/// Automatic image download for owned cards only (dart:io HttpClient,
/// concurrency 3, single-flight sweeps, WebP validation, bounded
/// retries). Never throws to callers.
class ImageDownloadService {
  ImageDownloadService._();

  static final ImageDownloadService instance = ImageDownloadService._();

  /// Test seam: override URL resolution (points at a local HttpServer).
  @visibleForTesting
  static ImageDownloadUrlResolver? debugUrlResolver;

  /// Test seam: override retry sleeps (zero-duration in tests).
  @visibleForTesting
  static ImageDownloadSleep? debugSleep;

  /// Test seam: test hook invoked per attempted download so tests can
  /// assert "download service was invoked for that id".
  @visibleForTesting
  static void Function(String cardId)? debugOnDownloadAttempt;

  static const int _concurrency = 3;
  static const int _maxRetries = 3;
  static const List<Duration> _backoff = [
    Duration(seconds: 2),
    Duration(seconds: 10),
    Duration(seconds: 60),
  ];

  Future<void>? _sweep;
  // Card ids whose download is already queued/in-flight in this process.
  final Set<String> _inFlight = <String>{};

  Future<void> _sleep(Duration d) async {
    final custom = debugSleep;
    if (custom != null) return custom(d);
    await Future<void>.delayed(d);
  }

  /// Downloads [cardId]'s image if owned, missing locally, and not a
  /// placeholder. Fire-and-forget safe: never throws.
  Future<void> ensureForCard(String cardId) async {
    try {
      if (!OwnershipService.instance.isOwned(cardId)) return;
      if (OfflineImageStore.instance.hasFileForCardId(cardId)) return;
      if (!_inFlight.add(cardId)) return;
      try {
        await _downloadWithRetries(cardId);
      } finally {
        _inFlight.remove(cardId);
      }
    } catch (e) {
      debugPrint('ImageDownloadService ensure $cardId failed: $e');
    }
  }

  /// Backfill sweep: every owned card without a local file. Single-
  /// flight: concurrent calls share the running sweep. Never throws.
  Future<void> ensureForOwned() {
    final running = _sweep;
    if (running != null) return running;
    final future = _sweepOwned().whenComplete(() => _sweep = null);
    _sweep = future;
    return future;
  }

  Future<void> _sweepOwned() async {
    try {
      final owned = OwnershipService.instance.ownedIds;
      final ids = owned
          .where(
              (id) => !OfflineImageStore.instance.hasFileForCardId(id))
          .toList();
      await _runPool(ids);
    } catch (e) {
      debugPrint('ImageDownloadService sweep failed: $e');
    }
  }

  /// Called when ownership may have changed: added → download first;
  /// removed (no longer owned) → delete local file.
  Future<void> onOwnershipChanged(String cardId) async {
    try {
      if (OwnershipService.instance.isOwned(cardId)) {
        await ensureForCard(cardId);
      } else {
        await OfflineImageStore.instance.delete(cardId);
      }
    } catch (e) {
      debugPrint('ImageDownloadService ownership $cardId failed: $e');
    }
  }

  /// Deletes local files for cards that are no longer owned (used
  /// after pack import / restore). Never downloads anything.
  Future<void> pruneUnownedFiles() async {
    try {
      final owned = OwnershipService.instance.ownedIds;
      final ownedNames = {
        for (final id in owned) OfflineImageStore.fileNameForCardId(id),
      };
      for (final name in OfflineImageStore.instance.fileNames) {
        if (!ownedNames.contains(name)) {
          final cardId = name.endsWith('.webp')
              ? name.substring(0, name.length - 5)
              : name;
          await OfflineImageStore.instance.delete(cardId);
        }
      }
    } catch (e) {
      debugPrint('ImageDownloadService prune failed: $e');
    }
  }

  Future<void> _runPool(List<String> ids) async {
    var next = 0;
    Future<void> worker() async {
      while (next < ids.length) {
        final id = ids[next++];
        // Re-check ownership at execution time: a card removed while
        // queued must never be downloaded (rule 5).
        if (!OwnershipService.instance.isOwned(id)) continue;
        if (OfflineImageStore.instance.hasFileForCardId(id)) continue;
        if (!_inFlight.add(id)) continue;
        try {
          await _downloadWithRetries(id);
        } finally {
          _inFlight.remove(id);
        }
      }
    }

    final workers = List.generate(
        ids.length < _concurrency ? ids.length : _concurrency,
        (_) => worker());
    await Future.wait(workers);
  }

  Future<void> _downloadWithRetries(String cardId) async {
    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      if (attempt > 0) {
        final step = attempt - 1 < _backoff.length
            ? _backoff[attempt - 1]
            : _backoff.last;
        await _sleep(step);
      }
      // Ownership can be lost during backoff: stop + delete any file.
      if (!OwnershipService.instance.isOwned(cardId)) {
        await OfflineImageStore.instance.delete(cardId);
        return;
      }
      try {
        debugOnDownloadAttempt?.call(cardId);
        final url = await _resolveUrl(cardId);
        if (url == null || url.isEmpty) return;
        final ok = await _downloadOnce(cardId, url);
        if (ok) return;
        debugPrint(
            'ImageDownloadService attempt ${attempt + 1} failed for $cardId');
      } catch (e) {
        debugPrint(
            'ImageDownloadService attempt ${attempt + 1} error $cardId: $e');
      }
    }
  }

  Future<String?> _resolveUrl(String cardId) async {
    final custom = debugUrlResolver;
    if (custom != null) return custom(cardId);
    try {
      final db = await CardCatalogDatabase.instance.database;
      final rows = await db.query('cards',
          columns: ['image_url', 'image_source'],
          where: 'id = ?',
          whereArgs: [cardId],
          limit: 1);
      if (rows.isNotEmpty) {
        final source = rows.first['image_source'] as String? ?? '';
        if (source == 'placeholder') return null;
        final url = rows.first['image_url'] as String? ?? '';
        return url.isNotEmpty ? url : null;
      }
    } catch (e) {
      debugPrint('ImageDownloadService catalog lookup $cardId: $e');
    }
    // Not in catalog (newer than bundled catalog): the collection
    // store has no image column, so there is nothing resolvable.
    // (DatabaseService.cardById covers older helpers; skip if absent.)
    try {
      final card = await DatabaseService.instance.cardById(cardId);
      if (card != null && card.imagePath.isNotEmpty) return card.imagePath;
    } catch (_) {}
    return null;
  }

  /// One HTTP attempt. Returns true only on a validated WebP saved.
  /// Writes `.part` then renames; deletes `.part` on any failure.
  Future<bool> _downloadOnce(String cardId, String urlString) async {
    final uri = Uri.tryParse(urlString);
    if (uri == null || !uri.hasScheme) return false;
    final store = OfflineImageStore.instance;
    final dirPath = store.imagesDirPath;
    if (dirPath.isEmpty) {
      await store.init();
    }
    final outDir = Directory(store.imagesDirPath);
    if (!await outDir.exists()) await outDir.create(recursive: true);
    final name = OfflineImageStore.fileNameForCardId(cardId);
    final part = File('${outDir.path}/$name.part');
    final dest = File('${outDir.path}/$name');

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        return false;
      }
      final sink = part.openWrite();
      var total = 0;
      final head = <int>[];
      try {
        await for (final chunk in response) {
          total += chunk.length;
          if (head.length < 12) {
            head.addAll(chunk.take(12 - head.length));
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total < 2048 || !_isWebP(head)) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        return false;
      }
      await part.rename(dest.path);
      await store.refreshIndex();
      store.bumpRevision();
      return true;
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static bool _isWebP(List<int> head) {
    // RIFF....WEBP
    if (head.length < 12) return false;
    bool eq(int i, String s) => head[i] == s.codeUnitAt(0);
    return eq(0, 'R') &&
        eq(1, 'I') &&
        eq(2, 'F') &&
        eq(3, 'F') &&
        eq(8, 'W') &&
        eq(9, 'E') &&
        eq(10, 'B') &&
        eq(11, 'P');
  }

  /// Test seam: reset single-flight/in-flight state between tests.
  @visibleForTesting
  void debugReset() {
    _sweep = null;
    _inFlight.clear();
  }
}
