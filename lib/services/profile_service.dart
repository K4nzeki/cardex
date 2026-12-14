import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../database/database_service.dart';

/// Local-only profile (no account, no server), persisted in the
/// existing SQLite `app_settings` table. The avatar image itself is
/// copied into the app's own storage directory.
class ProfileService {
  ProfileService._();

  static final ProfileService instance = ProfileService._();

  static const String kNameKey = 'profile_display_name';
  static const String kAvatarKey = 'profile_avatar_path';
  static const String kDefaultVariantKey = 'profile_default_variant';
  static const String kCurrencyKey = 'profile_currency';

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  String _displayName = '';
  String? _avatarPath;
  String? _defaultVariant;
  String _currency = 'USD';

  String get displayName => _displayName;
  String? get avatarPath => _avatarPath;
  String? get defaultVariant => _defaultVariant;
  String get currency => _currency;

  Future<void> init() async {
    try {
      final db = DatabaseService.instance;
      _displayName = await db.getSetting(kNameKey) ?? '';
      _avatarPath = await db.getSetting(kAvatarKey);
      _defaultVariant = await db.getSetting(kDefaultVariantKey);
      _currency = await db.getSetting(kCurrencyKey) ?? 'USD';
    } catch (_) {
      // Keep defaults; profile must never block startup.
    }
    revision.value++;
  }

  Future<void> setDisplayName(String name) async {
    _displayName = name.trim();
    revision.value++;
    await DatabaseService.instance.setSetting(
      kNameKey,
      _displayName.isEmpty ? null : _displayName,
    );
  }

  Future<void> setDefaultVariant(String? dbKey) async {
    _defaultVariant = dbKey;
    revision.value++;
    await DatabaseService.instance.setSetting(kDefaultVariantKey, dbKey);
  }

  Future<void> setCurrency(String currency) async {
    _currency = currency;
    revision.value++;
    await DatabaseService.instance.setSetting(kCurrencyKey, currency);
  }

  Future<void> setAvatarFromSource(String sourcePath) async {
    final dir = await getApplicationSupportDirectory();
    final dest = File('${dir.path}/profile_avatar.jpg');
    await File(sourcePath).copy(dest.path);
    _avatarPath = dest.path;
    revision.value++;
    await DatabaseService.instance.setSetting(kAvatarKey, dest.path);
  }

  Future<void> clearAvatar() async {
    _avatarPath = null;
    revision.value++;
    await DatabaseService.instance.setSetting(kAvatarKey, null);
  }

  /// Test seam: synchronous in-memory set.
  void debugSet({
    String? displayName,
    String? avatarPath,
    String? defaultVariant,
    String? currency,
  }) {
    if (displayName != null) _displayName = displayName;
    if (avatarPath != null) _avatarPath = avatarPath;
    if (defaultVariant != null) _defaultVariant = defaultVariant;
    if (currency != null) _currency = currency;
    revision.value++;
  }

  /// Test seam: reset in-memory state.
  void debugReset() {
    _displayName = '';
    _avatarPath = null;
    _defaultVariant = null;
    _currency = 'USD';
  }
}
