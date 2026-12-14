import 'dart:io';
import 'dart:typed_data';

import 'package:cardex/models/card_model.dart';
import 'package:cardex/services/offline_image_store.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cardex/widgets/foil_overlay.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// A valid 2x2 lossy WebP generated with Pillow (decodes in tests).
Uint8List _onePixelWebp() => Uint8List.fromList(const [
  82, 73, 70, 70, 60, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 32, 48, 0, 0, 0, //
  208, 1, 0, 157, 1, 42, 2, 0, 2, 0, 0, 192, 18, 37, 160, 2, 116, 186, 1, //
  248, 0, 3, 176, 0, 254, 244, 136, 135, 254, 126, 101, 242, 138, 190, 8, //
  255, 246, 25, 255, 97, 159, 246, 25, 255, 245, 214, 128, 0, //
]);

CardModel _card(String imagePath) => CardModel(
  id: 'test-card',
  cleanName: 'pikachu',
  displayName: 'Pikachu',
  setCode: 'SVI',
  setName: 'Scarlet & Violet',
  number: '025',
  normalizedNumber: '25',
  rarity: 'Common',
  artist: 'Test',
  imagePath: imagePath,
);

// Minimal BuildContext stub: CardFace.build only passes the context to
// FoilOverlay, which returns its child unchanged for `normal` variant.
// ignore: subtype_of_sealed_class
class _StubContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not stubbed');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('card_face_test');
    OfflineImageStore.debugDirectory = tmp;
    await OfflineImageStore.instance.init();
  });

  tearDown(() async {
    OfflineImageStore.debugDirectory = null;
    await OfflineImageStore.instance.resetForTest();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Widget wrap(Widget child) => CupertinoApp(
    home: CupertinoPageScaffold(
      child: SizedBox(width: 140, height: 196, child: child),
    ),
  );

  test('CardFace builds Image.file provider when store has the file', () async {
    await File(p.join(tmp.path, 'x.webp'))
        .writeAsBytes(_onePixelWebp(), flush: true);
    await OfflineImageStore.instance.refreshIndex();

    // Mounting Image.file in a widget test deadlocks on real-IO decode
    // under fake async (verified repeatedly). Instead build CardFace
    // with a stub context and inspect the returned widget tree's
    // ValueListenableBuilder child without mounting Image.
    final cardFace = CardFace(
      card: _card('https://example.invalid/cards/x.webp'),
      variant: CardVariant.normal,
    );
    final built = cardFace.build(_StubContext());
    // FoilOverlay wraps the ValueListenableBuilder as its child
    // (and returns it directly for `normal` at build time via Stack,
    // but the widget itself always carries it as `child`).
    final builderWidget =
        (built as FoilOverlay).child as ValueListenableBuilder<int>;
    final imageWidget = builderWidget.builder(_StubContext(), 0, null) as Image;
    final provider = imageWidget.image;
    expect(provider, isA<ResizeImage>());
    expect((provider as ResizeImage).imageProvider, isA<FileImage>());
  });

  testWidgets('uses Image.network when offline file is missing', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        CardFace(
          card: _card('https://example.invalid/cards/missing.webp'),
          variant: CardVariant.normal,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // While the network image loads, CardBack is also onstage as the
    // loading placeholder; pick the network-backed Image specifically.
    final image = tester.widget<Image>(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is ResizeImage &&
            (w.image as ResizeImage).imageProvider is NetworkImage,
      ),
    );
    final provider = image.image;
    expect(provider, isA<ResizeImage>());
    expect((provider as ResizeImage).imageProvider, isA<NetworkImage>());
  });
}
