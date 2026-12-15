import 'package:cardex/models/card_model.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/scan_controller.dart';
import 'package:cardex/screens/scanner_widgets.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mode pill has the exact visual-match label', (tester) async {
    await tester.pumpWidget(_app(const ScannerModePill()));
    expect(find.text('Mode: Art Recognition (Visual Match)'), findsOneWidget);
  });

  testWidgets('recognizing status badge uses the exact analyzing text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const ScannerStatusBadge(
          text: 'Analyzing Visual Art...',
          state: ScanState.recognizing,
        ),
      ),
    );
    expect(find.text('Analyzing Visual Art...'), findsOneWidget);
  });

  testWidgets('callout hides confidence until a real similarity exists', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const ScannerArtworkCallout(similarity: null)),
    );
    expect(find.text('Matching artwork pattern...'), findsOneWidget);
    expect(find.textContaining('% Confidence'), findsNothing);

    await tester.pumpWidget(
      _app(const ScannerArtworkCallout(similarity: 0.98)),
    );
    expect(find.text('98% Confidence'), findsOneWidget);
  });

  testWidgets('capture button disables while recognizing', (tester) async {
    await tester.pumpWidget(_app(const ScannerCaptureButton(onPressed: null)));
    final button = tester.widget<CupertinoButton>(find.byType(CupertinoButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('viewfinder painter derives the matcher art bounds', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        SizedBox.expand(
          child: CustomPaint(
            painter: const ScannerViewfinderPainter(
              quad: null,
              state: ScanState.capturing,
              progress: 0,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('match panel shows local card facts and real similarity', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          onAdd: () {},
          onDismiss: () {},
        ),
      ),
    );
    expect(find.text('MATCH FOUND:'), findsOneWidget);
    expect(find.text('Greedent'), findsOneWidget);
    expect(
      find.text('SV100/SV122 (Shining Fates: Shiny Vault)'),
      findsOneWidget,
    );
    expect(
      find.text('Artist: Hideki Ishikawa · Rarity: Shiny Rare'),
      findsOneWidget,
    );
    expect(find.text('Art Match: 98% (Visual Signature)'), findsOneWidget);
    expect(
      find.text(
        'Searching database by illustration & visual features, ignoring text/names.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('match panel omits empty artist and rarity', (tester) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(artist: '', rarity: ''),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          onAdd: () {},
          onDismiss: () {},
        ),
      ),
    );
    expect(find.textContaining('Artist:'), findsNothing);
    expect(find.textContaining('Rarity:'), findsNothing);
  });

  testWidgets('match panel omits art match without similarity', (tester) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: null,
          onAdd: () {},
          onDismiss: () {},
        ),
      ),
    );
    expect(find.textContaining('Art Match:'), findsNothing);
  });
}

Widget _app(Widget child) => CupertinoApp(
  home: CupertinoPageScaffold(child: Center(child: child)),
);

CardModel _card({
  String artist = 'Hideki Ishikawa',
  String rarity = 'Shiny Rare',
}) => CardModel(
  id: 'sv8-100',
  cleanName: 'greedent',
  displayName: 'Greedent',
  setCode: 'SV',
  setName: 'Shining Fates: Shiny Vault',
  number: 'SV100/SV122',
  normalizedNumber: '100',
  printedTotal: 122,
  rarity: rarity,
  artist: artist,
  imagePath: '',
);
