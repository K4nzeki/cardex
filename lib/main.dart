import 'dart:async';

import 'package:cardex/database/database_service.dart';
import 'package:cardex/services/appearance_service.dart';
import 'package:cardex/services/image_download_service.dart';
import 'package:cardex/services/offline_image_store.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/services/pricing_service.dart';
import 'package:cardex/services/profile_service.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import 'core/app_theme.dart';
import 'screens/browse_screen.dart';
import 'screens/collection_screen.dart';
import 'screens/settings_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OfflineImageStore.instance.init();
  await OwnershipService.instance.init();
  // Load settings before first frame to prevent theme flash (rule 3B).
  await AppearanceService.instance.init();
  await ProfileService.instance.init();
  PricingService.instance.attachCache(DatabaseService.instance.priceCacheStore);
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
    return ListenableBuilder(
      listenable: AppearanceService.instance.modeListenable,
      builder: (context, _) {
        final platformBrightness = MediaQuery.platformBrightnessOf(context);
        final brightness = AppearanceService.instance.resolveBrightness(
          platformBrightness,
        );
        return CupertinoApp(
          title: 'Cardex',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.cupertinoTheme(brightness),
          home: const RootTabs(),
        );
      },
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(const AssetImage('assets/images/card_back.png'), context);
  }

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
