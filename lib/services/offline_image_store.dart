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
