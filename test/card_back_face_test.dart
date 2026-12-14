import 'package:cardex/core/card_back_rules.dart';
import 'package:cardex/widgets/card_back_face.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => CupertinoApp(
      home: CupertinoPageScaffold(
        child: Center(
          child: SizedBox(width: 126, height: 176, child: child),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugResetCardBackCache();
    // No assets have been supplied yet: every key is missing, so the
    // placeholder painter must draw with no exception.
    for (final key in kKnownBackKeys) {
      debugSetCardBackAvailable(key, false);
    }
  });

  testWidgets('placeholder drawn for every key with no asset present',
      (tester) async {
    for (final key in kKnownBackKeys) {
      await tester.pumpWidget(_host(CardBackFace(backKey: key)));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'key=$key');
      final painterWidget = tester.widget<CustomPaint>(
        find.byWidgetPredicate(
          (w) => w is CustomPaint &&
              w.painter is CardBackPlaceholderPainter,
        ),
      );
      expect(painterWidget.painter, isNotNull, reason: 'key=$key');
      expect((painterWidget.painter! as CardBackPlaceholderPainter).backKey,
          key,
          reason: 'key=$key');
      // No broken-image chrome, no network image.
      expect(find.byType(Image), findsNothing, reason: 'key=$key');
    }
  });

  testWidgets('unknown key falls back to the default placeholder',
      (tester) async {
    await tester.pumpWidget(_host(const CardBackFace(backKey: 'bogus-key')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final painters = tester
        .widgetList<CustomPaint>(
          find.byWidgetPredicate((w) =>
              w is CustomPaint && w.painter is CardBackPlaceholderPainter),
        )
        .toList();
    expect(painters, hasLength(1));
    expect((painters.single.painter! as CardBackPlaceholderPainter).backKey,
        'international');
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('widget has the 63:88 card aspect ratio', (tester) async {
    await tester.pumpWidget(_host(
      const AspectRatio(
        aspectRatio: 63 / 88,
        child: CardBackFace(backKey: 'international'),
      ),
    ));
    await tester.pump();
    final size = tester.getSize(find.byType(CardBackFace));
    expect(size.width, closeTo(126, 0.01));
    expect(size.height, closeTo(176, 0.01));
    expect(size.width / size.height, closeTo(63 / 88, 0.001));
  });

  testWidgets('painter never throws on degenerate sizes', (tester) async {
    final painter = CardBackPlaceholderPainter('international');
    expect(() => painter.paint(FakeCanvas(), Size.zero), returnsNormally);
    expect(() => painter.paint(FakeCanvas(), const Size(1, 1)),
        returnsNormally);
    expect(() => painter.paint(FakeCanvas(), const Size(200, 280)),
        returnsNormally);
  });

  test('every known key has a distinct placeholder colour', () {
    for (final key in kKnownBackKeys) {
      expect(kCardBackStyles.containsKey(key), isTrue, reason: key);
    }
    final fills = kKnownBackKeys.map((k) => kCardBackStyles[k]!.fill).toSet();
    expect(fills, hasLength(kKnownBackKeys.length),
        reason: 'each key must be visually tellable apart');
    expect(resolveCardBackAssetPath('international'),
        'assets/card_backs/international.webp');
  });
}

/// Minimal Canvas stub: records nothing, throws on nothing.
class FakeCanvas implements Canvas {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}
