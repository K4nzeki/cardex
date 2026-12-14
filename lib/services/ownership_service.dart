import 'dart:async';

import 'package:flutter/foundation.dart';

import '../database/database_service.dart';
import 'image_download_service.dart';

/// Single source of truth for "owned" card ids (count > 0 in the
/// writable collection store). Loaded once at startup with one query
/// and kept in sync by DatabaseService after every successful write.
class OwnershipService {
  OwnershipService._();

  static final OwnershipService instance = OwnershipService._();

  final Set<String> _owned = <String>{};
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  bool _initialized = false;

  bool isOwned(String cardId) => _owned.contains(cardId);

  Set<String> get ownedIds => Set.unmodifiable(_owned);

  int get revisionValue => revision.value;

  Future<void> init() async {
    try {
      final ids = await DatabaseService.instance.ownedCardIds();
      _owned
        ..clear()
        ..addAll(ids);
      _initialized = true;
      revision.value++;
    } catch (_) {
      // Startup must not crash on a store failure; isOwned stays false
      // until a successful init/reload.
    }
  }

  /// Reloads from DatabaseService (used after init in tests / seams).
  Future<void> reload() => init();

  /// Called after a successful DB write that may have added [cardId].
  /// Re-checks with one small query so variant-count semantics stay in
  /// DatabaseService; never throws.
  Future<void> onAdded(String cardId) async {
    await _refresh(cardId, expectedOwned: true);
  }

  /// Called after a successful DB write that may have removed [cardId].
  Future<void> onRemoved(String cardId) async {
    await _refresh(cardId, expectedOwned: false);
  }

  Future<void> _refresh(String cardId,
      {required bool expectedOwned}) async {
    try {
      final still =
          (await DatabaseService.instance.ownedCardIds()).contains(cardId);
      final was = _owned.contains(cardId);
      if (still) {
        _owned.add(cardId);
      } else {
        _owned.remove(cardId);
      }
      if (was != still) {
        revision.value++;
        unawaited(ImageDownloadService.instance.onOwnershipChanged(cardId));
      }
    } catch (_) {
      // Fall back to the caller's expectation rather than breaking the
      // write that already succeeded (rule 1/5).
      final was = _owned.contains(cardId);
      if (expectedOwned) {
        _owned.add(cardId);
      } else {
        _owned.remove(cardId);
      }
      if (was != expectedOwned) {
        revision.value++;
        unawaited(ImageDownloadService.instance.onOwnershipChanged(cardId));
      }
    }
  }

  /// Test seam: synchronous set + revision bump without DB I/O.
  @visibleForTesting
  void debugSetOwned(String cardId, bool owned) {
    final was = _owned.contains(cardId);
    if (owned) {
      _owned.add(cardId);
    } else {
      _owned.remove(cardId);
    }
    if (was != owned) revision.value++;
  }

  /// Test seam: clear cached state.
  @visibleForTesting
  void debugReset() {
    _owned.clear();
    _initialized = false;
  }

  bool get isInitialized => _initialized;
}
