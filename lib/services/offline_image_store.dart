import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Index of card images imported from an offline image pack
/// (`getApplicationSupportDirectory()/offline_images/`).
///
/// The local file name for a card is simply the **last path segment**
/// of its catalog `image_url` (`<base>/<safe id>.webp`) — this class
/// deliberately does not re-implement the builder's safe-name rule.
class OfflineImageStore {
  OfflineImageStore._();

  static final OfflineImageStore instance = OfflineImageStore._();

  /// Test seam: when set, [init] uses this directory instead of
  /// `getApplicationSupportDirectory`.
  static Directory? debugDirectory;

  Directory? _dir;
  Set<String> _index = const {};
  bool _initialized = false;

  /// Absolute directory path for Offline images storage (used by importer).
  /// Falls back to target dir from init.
  String get imagesDir => _dir?.path ?? '';

  /// Test access to resolved directory after init.
  Directory? get debugDir => _dir;

  /// Bumped after import/delete so widgets can rebuild with local files.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  int get fileCount => _index.length;

  Future<void> init() async {
    final wanted =
        debugDirectory ??
        Directory(
          p.join(
            (await getApplicationSupportDirectory()).path,
            'offline_images',
          ),
        );
    if (_initialized && _dir?.path == wanted.path) return;
    await wanted.create(recursive: true);
    _dir = wanted;
    _initialized = true;
    await refreshIndex();
  }

  /// Reloads the file-name index with one directory listing.
  Future<void> refreshIndex() async {
    final dir = _dir;
    if (dir == null) return;
    final names = <String>{};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.toLowerCase().endsWith('.webp') && !name.endsWith('.part')) {
          names.add(name);
        }
      }
    }
    _index = names;
  }

  /// File name for a card id: every char outside `[A-Za-z0-9._-]`
  /// replaced by `_`, plus `.webp`. Matches the Python safe-name rule
  /// used when the catalog/pack images were built, and is stable even
  /// for live-fetched URLs ending in `high.webp`.
  static String fileNameForCardId(String cardId) =>
      '${cardId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.webp';

  /// The offline file for [cardId] (by safe file name), or null.
  File? fileForCardId(String cardId) {
    final dir = _dir;
    if (dir == null) return null;
    final name = fileNameForCardId(cardId);
    if (!_index.contains(name)) return null;
    return File(p.join(dir.path, name));
  }

  /// Saves [bytes] for [cardId] atomically (`.part` then rename) and
  /// bumps [revision]. Never throws to the caller on I/O failure paths
  /// guarded by the download service; still best-effort here.
  Future<void> save(String cardId, List<int> bytes) async {
    final dir = _dir;
    if (dir == null) return;
    await dir.create(recursive: true);
    final name = fileNameForCardId(cardId);
    final part = File(p.join(dir.path, '$name.part'));
    final dest = File(p.join(dir.path, name));
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(dest.path);
    _index = {..._index, name};
    revision.value++;
  }

  /// Deletes the local image for [cardId] if present and bumps revision.
  Future<void> delete(String cardId) async {
    final dir = _dir;
    if (dir == null) return;
    final name = fileNameForCardId(cardId);
    final file = File(p.join(dir.path, name));
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    if (_index.contains(name)) {
      _index = {..._index}..remove(name);
      revision.value++;
    }
  }

  bool hasFileForCardId(String cardId) =>
      _index.contains(fileNameForCardId(cardId));

  Set<String> get fileNames => Set.unmodifiable(_index);

  String get imagesDirPath => _dir?.path ?? '';

  /// The offline file for [imageUrl], or null when not imported.
  /// Never throws (null/empty/unparsable URLs return null).
  File? fileForUrl(String? imageUrl) {
    final dir = _dir;
    if (dir == null || imageUrl == null || imageUrl.isEmpty) return null;
    final uri = Uri.tryParse(imageUrl);
    if (uri == null || uri.pathSegments.isEmpty) return null;
    final name = uri.pathSegments.last;
    if (name.isEmpty || !_index.contains(name)) return null;
    return File(p.join(dir.path, name));
  }

  /// Test seam: forgets the cached directory/index so the next [init]
  /// re-resolves (tests point [debugDirectory] at fresh temp dirs).
  Future<void> resetForTest() async {
    _dir = null;
    _index = const {};
    _initialized = false;
  }

  /// Deletes all imported `.webp` files and bumps [revision].
  Future<void> deleteAll() async {
    final dir = _dir;
    if (dir == null) return;
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {
            // Best effort: one undeletable file must not block the rest.
          }
        }
      }
    }
    await refreshIndex();
    revision.value++;
  }

  void bumpRevision() => revision.value++;
}
