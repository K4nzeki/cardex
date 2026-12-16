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

  test('mapped quad uses contain fit without extra rotation', () {
    // Regression: cover + sensor rotation shifted the box by half a
    // card ("only right half scanned"). CameraPreview letterboxes,
    // so corners must land inside the box at their normalized spots.
    final pts = ScannerViewfinderGeometry.mappedQuad(
      normalizedQuad: const [
        Offset(0, 0),
        Offset(1, 0),
        Offset(1, 1),
        Offset(0, 1),
      ],
      analysisW: 720,
      analysisH: 480,
      size: const Size(360, 640),
      sensorOrientation: 270,
    );
    expect(pts[0].dx, closeTo(0, 0.01));
    expect(pts[1].dx, closeTo(360, 0.01));
    expect(pts[2].dy, greaterThan(pts[0].dy));
    final center = ScannerViewfinderGeometry.mappedQuad(
      normalizedQuad: const [Offset(0.5, 0.5)],
      analysisW: 720,
      analysisH: 480,
      size: const Size(360, 640),
      sensorOrientation: 270,
    ).single;
    expect(center.dx, closeTo(180, 0.01));
    expect(center.dy, closeTo(320, 0.01));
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
          onScanNext: () {},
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
          onScanNext: () {},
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
          onScanNext: () {},
        ),
      ),
    );
    expect(find.textContaining('Art Match:'), findsNothing);
  });

  testWidgets('match panel shows market value and captured scan', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          marketUsd: 12.5,
          capturedPhoto: const SizedBox.shrink(key: Key('captured-scan')),
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(find.text('Market value: \$12.50'), findsOneWidget);
    expect(find.byKey(const Key('captured-scan')), findsOneWidget);
    expect(find.text('Your scan'), findsOneWidget);
    expect(find.text('Matched'), findsOneWidget);
  });

  testWidgets('match panel omits Your scan label when capturedPhoto is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          capturedPhoto: null,
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(find.text('Your scan'), findsNothing);
    expect(find.text('Matched'), findsOneWidget);
  });

  testWidgets('match panel handles loading and missing market value', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          priceLoading: true,
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(find.text('Market value: loading…'), findsOneWidget);
    final loadingButtons = tester
        .widgetList<CupertinoButton>(find.byType(CupertinoButton))
        .toList();
    expect(loadingButtons.every((button) => button.onPressed != null), isTrue);

    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          priceLoading: false,
          marketUsd: null,
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(find.text('Market value: not available'), findsOneWidget);
  });

  testWidgets('match panel disables actions while saving', (tester) async {
    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          saving: true,
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(find.text('Saving…'), findsOneWidget);
    final buttons = tester
        .widgetList<CupertinoButton>(find.byType(CupertinoButton))
        .toList();
    expect(buttons.every((button) => button.onPressed == null), isTrue);
  });

  testWidgets('match panel does not overflow at 360x640', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        ScannerMatchPanel(
          card: _card(),
          confidence: ScanConfidence.high,
          similarity: 0.98,
          marketUsd: 12.5,
          capturedPhoto: const SizedBox.shrink(),
          onAdd: () {},
          onScanNext: () {},
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('scanner toast shows success and error text', (tester) async {
    await tester.pumpWidget(
      _app(
        const ScannerToast(
          text: 'Saved · Greedent',
          isError: false,
        ),
      ),
    );
    expect(find.text('Saved · Greedent'), findsOneWidget);

    await tester.pumpWidget(
      _app(
        const ScannerToast(
          text: "Couldn't save — tap Scan next to retry",
          isError: true,
        ),
      ),
    );
    expect(find.text("Couldn't save — tap Scan next to retry"), findsOneWidget);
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
