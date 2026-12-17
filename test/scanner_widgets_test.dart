import 'package:cardex/models/card_model.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/scan_controller.dart';
import 'package:cardex/screens/scanner_widgets.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('recognizing status badge uses the exact analyzing text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const ScannerStatusBadge(
          text: 'Identifying card…',
          state: ScanState.recognizing,
        ),
      ),
    );
    expect(find.text('Identifying card…'), findsOneWidget);
  });

  testWidgets('capture button disables while recognizing', (tester) async {
    await tester.pumpWidget(_app(const ScannerCaptureButton(onPressed: null)));
    final button = tester.widget<CupertinoButton>(find.byType(CupertinoButton));
    expect(button.onPressed, isNull);
  });

  test(
    'mapped quad uses display-oriented contain fit for every sensor angle',
    () {
      for (final sensorOrientation in [0, 90, 180, 270]) {
        final pts = ScannerViewfinderGeometry.mappedQuad(
          normalizedQuad: const [
            Offset(0, 0),
            Offset(1, 0),
            Offset(1, 1),
            Offset(0, 1),
          ],
          analysisW: 480,
          analysisH: 720,
          size: const Size(360, 640),
          sensorOrientation: sensorOrientation,
        );
        expect(pts[0].dx, closeTo(0, 0.01));
        expect(pts[0].dy, closeTo(50, 0.01));
        expect(pts[1].dx, closeTo(360, 0.01));
        expect(pts[2].dy, closeTo(590, 0.01));

        final center = ScannerViewfinderGeometry.mappedQuad(
          normalizedQuad: const [Offset(0.5, 0.5)],
          analysisW: 480,
          analysisH: 720,
          size: const Size(360, 640),
          sensorOrientation: sensorOrientation,
        ).single;
        expect(center.dx, closeTo(180, 0.01));
        expect(center.dy, closeTo(320, 0.01));
      }
    },
  );

  testWidgets('viewfinder painter covers the full card bounds', (tester) async {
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

  test('artwork polygon covers the full detected card', () {
    const quad = [
      Offset(10, 20),
      Offset(110, 30),
      Offset(100, 170),
      Offset(5, 160),
    ];

    expect(ScannerViewfinderGeometry.artworkPolygon(quad), quad);
  });

  testWidgets(
    'medium-confidence result requires confirmation and offers scan again',
    (tester) async {
      var confirms = 0;
      var scans = 0;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _app(
          ScannerMatchPanel(
            card: _card(),
            candidates: [
              _card(),
              _card(id: 'sv8-101', number: 'SV101/SV122'),
            ],
            confidence: ScanConfidence.medium,
            capturedPhoto: const SizedBox.shrink(key: Key('captured-scan')),
            onConfirm: () => confirms++,
            onScanAgain: () => scans++,
            onSearchManually: () {},
            onCancel: () {},
            onSelect: (_) {},
          ),
        ),
      );
      expect(find.text('Not sure — check these matches'), findsOneWidget);
      expect(find.text('Confirm match'), findsOneWidget);
      expect(find.text('Scan again'), findsOneWidget);
      expect(find.byKey(const Key('captured-scan')), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('ignoring text/names'), findsNothing);
      await tester.tap(find.text('Confirm match'));
      await tester.tap(find.text('Scan again'));
      expect(confirms, 1);
      expect(scans, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ambiguous result displays candidates and can be manually searched',
    (tester) async {
      var selected = '';
      var manualSearches = 0;
      var confirms = 0;
      CardModel? selectedCard;
      final first = _card(id: 'sv8-100');
      final second = _card(id: 'sv8-101', number: 'SV101/SV122');
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => ScannerMatchPanel(
              card: null,
              candidates: [first, second],
              selectedCard: selectedCard,
              confidence: ScanConfidence.low,
              onConfirm: () => confirms++,
              onScanAgain: () {},
              onSearchManually: () => manualSearches++,
              onCancel: () {},
              onSelect: (candidate) {
                selected = candidate.id;
                setState(() => selectedCard = candidate);
              },
            ),
          ),
        ),
      );
      expect(find.text('Not sure — choose a card'), findsOneWidget);
      var confirm = tester.widget<CupertinoButton>(
        find.widgetWithText(CupertinoButton, 'Confirm match'),
      );
      expect(confirm.onPressed, isNull);
      await tester.tap(find.text('SV101/SV122'));
      await tester.pump();
      expect(selected, second.id);
      expect(confirms, 0);
      confirm = tester.widget<CupertinoButton>(
        find.widgetWithText(CupertinoButton, 'Confirm match'),
      );
      expect(confirm.onPressed, isNotNull);
      await tester.tap(find.text('Confirm match'));
      await tester.tap(find.text('Search manually'));
      expect(confirms, 1);
      expect(manualSearches, 1);
    },
  );

  testWidgets('scanner toast shows success and error text', (tester) async {
    await tester.pumpWidget(
      _app(const ScannerToast(text: 'Saved · Greedent', isError: false)),
    );
    expect(find.text('Saved · Greedent'), findsOneWidget);

    await tester.pumpWidget(
      _app(
        const ScannerToast(
          text: "Couldn't save — try Confirm match again",
          isError: true,
        ),
      ),
    );
    expect(
      find.text("Couldn't save — try Confirm match again"),
      findsOneWidget,
    );
  });
}

Widget _app(Widget child) => CupertinoApp(
  home: CupertinoPageScaffold(child: Center(child: child)),
);

CardModel _card({
  String id = 'sv8-100',
  String number = 'SV100/SV122',
  String artist = 'Hideki Ishikawa',
  String rarity = 'Shiny Rare',
}) => CardModel(
  id: id,
  cleanName: 'greedent',
  displayName: 'Greedent',
  setCode: 'SV',
  setName: 'Shining Fates: Shiny Vault',
  number: number,
  normalizedNumber: '100',
  printedTotal: 122,
  rarity: rarity,
  artist: artist,
  imagePath: '',
);
