import 'dart:typed_data';

import 'package:cardex/models/card_model.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:cardex/scanner/art_matcher.dart';
import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/card_text_parser.dart';
import 'package:cardex/scanner/fingerprint.dart';
import 'package:cardex/scanner/fingerprint_index.dart';
import 'package:cardex/scanner/scan_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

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

  test('decisive upright art match skips the 180-degree search', () async {
    final descriptor = ArtDescriptor(
      phash: Uint8List(8),
      dhash: Uint8List(8),
      color: Uint8List(48),
    );
    final artIndex = ArtIndex.fromDescriptors(
      ['winner'],
      [ArtLayout.standard],
      [descriptor],
    );
    final fingerprintIndex = FingerprintIndex.fromFingerprints(
      ['winner'],
      [Fingerprint(List.filled(4, 0), Uint8List(64))],
    );
    final rectified = cv.Mat.zeros(352, 252, cv.MatType.CV_8UC3);
    var orientation180Calls = 0;
    var legacyWarpCalls = 0;
    var ocrCalls = 0;
    try {
      final result = await CardRecognizer(fingerprintIndex).recognizeArtwork(
        rectifiedBgr: rectified,
        legacyRectifiedBgr: rectified,
        artIndex: artIndex,
        legacyRectifiedBgrProvider: () async {
          legacyWarpCalls++;
          return cv.Mat.zeros(352, 252, cv.MatType.CV_8UC3);
        },
        cardsByIds: (_) async => [_card('winner')],
        ocr: () async {
          ocrCalls++;
          return const ParsedCardText();
        },
        resolveOcr: (_) async => const [],
        descriptors0: [descriptor, descriptor, descriptor],
        descriptors180: () async {
          orientation180Calls++;
          return [descriptor, descriptor, descriptor];
        },
      );

      expect(result.result.best?.id, 'winner');
      expect(result.result.confidence, ScanConfidence.high);
      expect(orientation180Calls, 0);
      expect(legacyWarpCalls, 0);
      expect(ocrCalls, 0);
    } finally {
      rectified.dispose();
    }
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

  test(
    'exact OCR can resolve a fingerprinted card rejected by fingerprints',
    () {
      final result = ScanCombiner.exactOcrResult(
        parsed: const ParsedCardText(
          number: '79',
          printedTotal: 122,
          nameGuess: 'galarian linoone',
        ),
        ocrCandidates: [
          _card(
            'swsh4.5sv-SV079',
            cleanName: 'galarian linoone',
            displayName: 'Galarian Linoone',
            number: 'SV079',
            normalizedNumber: '79',
            printedTotal: 122,
          ),
        ],
        fingerprintCards: [_card('other')],
        fingerprintTop: const [
          (index: 0, cardId: 'swsh4.5sv-SV079', distance: 32),
        ],
        timingsMs: const {},
      );
      expect(result?.confidence, ScanConfidence.high);
      expect(result?.best?.id, 'swsh4.5sv-SV079');
    },
  );

  test('exact OCR is rejected when fingerprints strongly contradict it', () {
    final result = ScanCombiner.exactOcrResult(
      parsed: const ParsedCardText(
        number: '79',
        printedTotal: 122,
        nameGuess: 'galarian linoone',
      ),
      ocrCandidates: [
        _card(
          'swsh4.5sv-SV079',
          cleanName: 'galarian linoone',
          displayName: 'Galarian Linoone',
          number: 'SV079',
          normalizedNumber: '79',
          printedTotal: 122,
        ),
      ],
      fingerprintCards: const [],
      fingerprintTop: const [
        (index: 0, cardId: 'swsh4.5sv-SV079', distance: 47),
      ],
    );
    expect(result, isNull);
  });

  test('partial OCR resolves a misread printed total', () {
    // Live case: OCR read 11/22 + SVI + gossifleur; no 11/22 exists, but
    // name+number still uniquely identify sv01-011-style candidates in
    // the resolver list. Here the candidate list is pre-filtered, so the
    // scorer must win on name+number alone (6) + HP (2) = threshold.
    final card = _card(
      'sv01-011',
      cleanName: 'gossifleur',
      displayName: 'Gossifleur',
      number: '011',
      normalizedNumber: '11',
      printedTotal: 198,
      hp: 60,
    );
    final result = ScanCombiner.partialOcrResult(
      parsed: const ParsedCardText(
        number: '11',
        printedTotal: 22,
        setCode: 'SVI',
        nameGuess: 'gossifleur',
        hp: 60,
      ),
      ocrCandidates: [card, _card('other')],
      fingerprintCards: const [],
      fingerprintTop: const [(index: 0, cardId: 'sv01-011', distance: 20)],
    );
    expect(result?.confidence, ScanConfidence.high);
    expect(result?.best?.id, 'sv01-011');
  });

  test('partial OCR stays low when scores tie', () {
    final a = _card('a', cleanName: 'pikachu', normalizedNumber: '25');
    final b = _card('b', cleanName: 'pikachu', normalizedNumber: '25');
    final result = ScanCombiner.partialOcrResult(
      parsed: const ParsedCardText(nameGuess: 'pikachu', number: '25'),
      ocrCandidates: [a, b],
      fingerprintCards: const [],
    );
    expect(result, isNull);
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

CardModel _card(
  String id, {
  String cleanName = 'pokemon',
  String displayName = 'Pokemon',
  String number = '25',
  String normalizedNumber = '25',
  int printedTotal = 100,
  int? hp,
}) => CardModel(
  id: id,
  cleanName: cleanName,
  displayName: displayName,
  setCode: 'TST',
  setName: 'Test Set',
  number: number,
  normalizedNumber: normalizedNumber,
  printedTotal: printedTotal,
  rarity: 'Common',
  artist: '',
  imagePath: '',
  hp: hp,
);
