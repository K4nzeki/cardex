import 'package:cardex/models/card_model.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:cardex/scanner/art_matcher.dart';
import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/card_text_parser.dart';
import 'package:cardex/scanner/scan_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('clear art winner is high and OCR is never called', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.95), _candidate('b', 0.80)],
      candidates180: const [],
    );
    var ocrCalls = 0;
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: () async {
        ocrCalls++;
        return const ParsedCardText();
      },
      resolveOcr: (_) async => const [],
    );
    expect(evaluation.decision, ArtDecision.high);
    expect(result.best?.id, 'a');
    expect(result.ocrRan, isFalse);
    expect(ocrCalls, 0);
  });

  test('tie resolves exactly one card with exact number and total', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
      candidates180: const [],
    );
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: () async => const ParsedCardText(number: '25', printedTotal: 100),
      resolveOcr: (_) async => [_card('a')],
    );
    expect(evaluation.decision, ArtDecision.tie);
    expect(result.best?.id, 'a');
    expect(result.ocrRan, isTrue);
  });

  test('tie with no OCR number remains low with tied cards first', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
      candidates180: const [],
    );
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: () async => const ParsedCardText(),
      resolveOcr: (_) async => const [],
    );
    expect(result.best, isNull);
    expect(result.alternatives.map((c) => c.id), ['a', 'b']);
  });

  test('OCR number with a different printed total is rejected', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
      candidates180: const [],
    );
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: () async => const ParsedCardText(number: '25', printedTotal: 101),
      resolveOcr: (_) async => [_card('a')],
    );
    expect(result.best, isNull);
  });

  test('missing art file falls back without a pre-selected card', () {
    final index = ArtIndex.empty();
    expect(index.isAvailable, isFalse);
    final evaluation = ArtMatcher.evaluate(
      candidates0: const [],
      candidates180: const [],
    );
    expect(evaluation.decision, ArtDecision.fallback);
    expect(evaluation.best, isNull);
  });

  test('failed still gate is rejected', () {
    final detection = DetectionResult(
      quad: const [
        NormPoint(0.2, 0.2),
        NormPoint(0.8, 0.2),
        NormPoint(0.8, 0.8),
        NormPoint(0.2, 0.8),
      ],
      gateSharpness: false,
      gateExposure: true,
      gateGlare: true,
      gateSize: true,
      gateInFrame: true,
      gateShape: true,
      sharpness: 0,
      meanLuma: 150,
      glareFrac: 0,
      areaFrac: 0.3,
      detectMs: 1,
    );
    expect(ArtMatcher.acceptsStill(detection), isFalse);
  });

  test('legacy fingerprint fallback never pre-selects a medium card', () {
    final card = _card('a');
    final result = ScanCombiner.combine(
      ocrCandidates: [card],
      fingerprintTop: const [(index: 0, cardId: 'a', distance: 25)],
      fingerprintCards: [card],
      parsed: const ParsedCardText(number: '25', printedTotal: 100),
    );
    expect(result.confidence, ScanConfidence.medium);
    expect(result.best, isNull);
  });
}

ArtCandidate _candidate(String id, double similarity) => (
  cardId: id,
  layout: ArtLayout.standard,
  similarity: similarity,
  hashDist: 0,
  pHashDist: 0,
  dHashDist: 0,
  colorDist: 0,
);

CardModel _card(String id) => CardModel(
  id: id,
  cleanName: 'pokemon',
  displayName: 'Pokemon',
  setCode: 'TST',
  setName: 'Test Set',
  number: '25',
  normalizedNumber: '25',
  printedTotal: 100,
  rarity: 'Common',
  artist: '',
  imagePath: '',
);
