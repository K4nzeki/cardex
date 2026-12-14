import 'package:flutter_test/flutter_test.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:cardex/core/app_theme.dart';

void main() {
  group('AppTheme surfaces + brand', () {
    test('background, alt background and brand are the spec values', () {
      final bg = AppTheme.background as CupertinoDynamicColor;
      expect(bg.color, const Color(0xFFF8F7F3));
      final bgAlt = AppTheme.backgroundAlt as CupertinoDynamicColor;
      expect(bgAlt.color, const Color(0xFFF5F4F0));
      expect(AppTheme.brandIndigo, const Color(0xFF4138C2));
    });

    testWidgets('dark theme resolves to dark background', (tester) async {
      late BuildContext captured;
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.cupertinoDark,
          home: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();
      final resolved = CupertinoDynamicColor.resolve(
        AppTheme.background,
        captured,
      );
      expect(resolved, isNot(const Color(0xFFF8F7F3)));
      final theme = CupertinoTheme.of(captured);
      expect(theme.brightness, Brightness.dark);
    });
  });

  group('AppTheme.typeStyle exact palette', () {
    void check(String type, Color tint, Color accent) {
      final style = AppTheme.typeStyle(type);
      expect(style.tint, tint, reason: '$type tint');
      expect(style.accent, accent, reason: '$type accent');
    }

    test('Lightning / Electric', () {
      check('Lightning', const Color(0xFFFDF4C8), const Color(0xFFD89B1E));
      check('electric', const Color(0xFFFDF4C8), const Color(0xFFD89B1E));
    });

    test('Grass', () {
      check('grass', const Color(0xFFE1EEDB), const Color(0xFF4F8A4B));
    });

    test('Fire', () {
      check('Fire', const Color(0xFFF8E3D5), const Color(0xFFD66031));
    });

    test('Water', () {
      check('water', const Color(0xFFDFE9FB), const Color(0xFF3F72AF));
    });

    test('Psychic', () {
      check('Psychic', const Color(0xFFEDE4F8), const Color(0xFF7E4EAC));
    });

    test('Darkness / Dark alias', () {
      check('Darkness', const Color(0xFFE2E4E9), const Color(0xFF3C4252));
      check('dark', const Color(0xFFE2E4E9), const Color(0xFF3C4252));
    });

    test('Metal / Steel alias', () {
      check('Metal', const Color(0xFFE5EAEF), const Color(0xFF526475));
      check('steel', const Color(0xFFE5EAEF), const Color(0xFF526475));
    });

    test('Colorless / Normal alias', () {
      check('Colorless', const Color(0xFFECEAE4), const Color(0xFF68645B));
      check('normal', const Color(0xFFECEAE4), const Color(0xFF68645B));
    });

    test('remaining types', () {
      check('Fighting', const Color(0xFFF6DFD7), const Color(0xFFB84A27));
      check('Dragon', const Color(0xFFF5EBD6), const Color(0xFFA87928));
      check('Fairy', const Color(0xFFFCE4EC), const Color(0xFFC24B74));
      check('Bug', const Color(0xFFECF2D8), const Color(0xFF6C8228));
      check('Poison', const Color(0xFFF1E3F5), const Color(0xFF864399));
      check('Ground', const Color(0xFFF5E8D5), const Color(0xFFA66D29));
      check('Rock', const Color(0xFFEDE5DC), const Color(0xFF7A6248));
      check('Ghost', const Color(0xFFE5E3F6), const Color(0xFF5950A6));
      check('Ice', const Color(0xFFDFF3F6), const Color(0xFF2E8B9A));
      check('Flying', const Color(0xFFE6ECFA), const Color(0xFF4E6BB5));
    });

    test('null and unknown fall back to Colorless', () {
      final nullStyle = AppTheme.typeStyle(null);
      expect(nullStyle.tint, const Color(0xFFECEAE4));
      expect(nullStyle.accent, const Color(0xFF68645B));

      final unknown = AppTheme.typeStyle('???');
      expect(unknown.tint, const Color(0xFFECEAE4));
      expect(unknown.accent, const Color(0xFF68645B));
    });

    test('named constants match typeStyle', () {
      expect(AppTheme.lightningTint, const Color(0xFFFDF4C8));
      expect(AppTheme.lightningAccent, const Color(0xFFD89B1E));
      expect(AppTheme.grassTint, const Color(0xFFE1EEDB));
      expect(AppTheme.fireAccent, const Color(0xFFD66031));
      expect(AppTheme.waterTint, const Color(0xFFDFE9FB));
      expect(AppTheme.colorlessTint, const Color(0xFFECEAE4));
      expect(AppTheme.colorlessAccent, const Color(0xFF68645B));
    });
  });
}
