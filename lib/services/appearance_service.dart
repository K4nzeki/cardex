import 'package:cupertino_ui/cupertino_ui.dart';

import '../database/database_service.dart';

/// User's appearance choice, persisted in the existing SQLite
/// `app_settings` table (no second storage system).
enum AppearanceMode {
  system,
  light,
  dark;

  static AppearanceMode fromSetting(String? v) => switch (v) {
    'light' => AppearanceMode.light,
    'dark' => AppearanceMode.dark,
    _ => AppearanceMode.system,
  };

  String get settingKey => name;
}

/// Single source of truth for appearance. Loaded in `main()` BEFORE
/// `runApp` so the first frame already uses the saved theme (no
/// flash), and listened to by [CardexApp] via `modeListenable`.
class AppearanceService {
  AppearanceService._();

  static final AppearanceService instance = AppearanceService._();

  static const String _key = 'appearance_mode';

  AppearanceMode _mode = AppearanceMode.system;
  bool _loaded = false;

  final ValueNotifier<int> modeListenable = ValueNotifier<int>(0);

  AppearanceMode get mode => _mode;
  bool get isLoaded => _loaded;

  Future<void> init() async {
    try {
      final saved = await DatabaseService.instance.getSetting(_key);
      _mode = AppearanceMode.fromSetting(saved);
    } catch (_) {
      _mode = AppearanceMode.system; // never block startup
    }
    _loaded = true;
    modeListenable.value++;
  }

  Future<void> setMode(AppearanceMode m) async {
    _mode = m;
    modeListenable.value++;
    await DatabaseService.instance.setSetting(_key, m.settingKey);
  }

  /// Effective brightness for [platform] given the saved mode.
  Brightness resolveBrightness(Brightness platform) => switch (_mode) {
    AppearanceMode.light => Brightness.light,
    AppearanceMode.dark => Brightness.dark,
    AppearanceMode.system => platform,
  };

  /// Test seam: set without DB I/O.
  void debugSetMode(AppearanceMode m) {
    _mode = m;
    modeListenable.value++;
  }

  /// Test seam: reset in-memory state.
  void debugReset() {
    _mode = AppearanceMode.system;
    _loaded = false;
  }
}
