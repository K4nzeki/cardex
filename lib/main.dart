import 'dart:async';

import 'package:cardex/core/card_back_resolver.dart';
import 'package:cardex/database/database_service.dart';
import 'package:cardex/services/image_download_service.dart';
import 'package:cardex/services/offline_image_store.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/widgets/card_back_face.dart';
import 'package:cardex/widgets/locked_card_tile.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import 'core/app_theme.dart';
import 'screens/browse_screen.dart';
import 'screens/collection_screen.dart';
import 'screens/settings_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OfflineImageStore.instance.init();
  await OwnershipService.instance.init();
  // Card-back lookup must be ready before the first Browse build.
  // Loaded once from the expansions list (never per tile); failures
  // leave tiles on the default back and never block startup.
  try {
    final expansions = await DatabaseService.instance.getAllExpansions();
    CardBackResolver.instance.init(expansions);
    await resolveCardBacks(CardBackResolver.instance.usedBackKeys,
        bundle: rootBundle);
  } catch (_) {
    // Tiles fall back to the default back; startup must not crash.
  }
  runApp(const CardexApp());
  // Backfill downloads for owned cards missing local images (and drop
  // any local files for cards no longer owned). Fire-and-forget:
  // failures are logged inside the service, never thrown.
  unawaited(ImageDownloadService.instance.pruneUnownedFiles());
  unawaited(ImageDownloadService.instance.ensureForOwned());
}

/// Cardex — offline physical Pokémon card binder (plan §10: iPhone look).
// ...existing code...

///
/// A native-feeling Cupertino shell: large-title navigation, tab bar and
/// grouped lists, over a local SQLite + FTS5 catalog.
class CardexApp extends StatelessWidget {
  const CardexApp({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoApp(
      title: 'Cardex',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.cupertino,
      home: Builder(
        builder: (context) {
          // One-time precache of the back assets that actually occur
          // in the loaded catalog; missing keys keep placeholders.
          precacheCardBacks(context);
          return const RootTabs();
        },
      ),
    );
  }
}

class RootTabs extends StatefulWidget {
  const RootTabs({super.key});

  @override
  State<RootTabs> createState() => _RootTabsState();
}

class _RootTabsState extends State<RootTabs> {
  int _index = 0;

  static const _pages = [BrowseScreen(), CollectionScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.groupedBackground,
      child: Column(
        children: [
          Expanded(
            child: IndexedStack(index: _index, children: _pages),
          ),
          Container(
            decoration: const BoxDecoration(
              color: AppTheme.barSurface,
              border: Border(
                top: BorderSide(color: AppTheme.separator, width: 0.5),
              ),
            ),
            child: SafeArea(
              top: false,
              child: CupertinoTabBar(
                backgroundColor: AppTheme.barSurface,
                activeColor: AppTheme.systemPurple,
                inactiveColor: AppTheme.tertiaryLabel,
                currentIndex: _index,
                onTap: (i) => setState(() => _index = i),
                items: const [
                  BottomNavigationBarItem(
                    icon: Icon(CupertinoIcons.rectangle_grid_3x2),
                    activeIcon: Icon(CupertinoIcons.rectangle_grid_3x2_fill),
                    label: 'Browse',
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(CupertinoIcons.collections),
                    activeIcon: Icon(CupertinoIcons.collections_solid),
                    label: 'Collection',
                  ),
                  BottomNavigationBarItem(
                    icon: Icon(CupertinoIcons.settings),
                    activeIcon: Icon(CupertinoIcons.settings_solid),
                    label: 'Settings',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
