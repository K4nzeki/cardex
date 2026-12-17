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
  test('card rarity and era map to the shared art crop layouts', () {
    final cases = {
      'standard': ('Common', '2024-01-01', ArtLayout.standard),
      'V': ('Rare V', '2020-01-01', ArtLayout.fullArt),
      'VMAX': ('Rare VMAX', '2020-01-01', ArtLayout.fullArt),
      'VSTAR': ('Rare VSTAR', '2022-01-01', ArtLayout.fullArt),
      'full-art Trainer': (
        'Ultra Rare',
        '2024-01-01',
        ArtLayout.fullArt,
      ),
      'Trainer': ('Common', '2024-01-01', ArtLayout.standard),
      'Energy': ('Common', '2024-01-01', ArtLayout.standard),
      'vintage': ('Common', '2000-01-01', ArtLayout.vintage),
    };

    for (final entry in cases.entries) {
      expect(
        ArtLayoutValue.fromCatalog(entry.value.$1, entry.value.$2),
        entry.value.$3,
        reason: entry.key,
      );
    }
  });

  test('clear art winner is high and OCR is never called', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.95), _candidate('b', 0.80)],
      candidates180: const [],
    );
    var ocrCalls = 0;
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: (_) async {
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
    var ocrCalls = 0;
    try {
      final result = await CardRecognizer(fingerprintIndex).recognizeArtwork(
        rectifiedBgr: rectified,
        artIndex: artIndex,
        cardsByIds: (_) async => [_card('winner')],
        ocr: (_) async {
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
      expect(ocrCalls, 0);
    } finally {
      rectified.dispose();
    }
  });

  test(
    'below-floor art candidates remain choices through OCR fallback',
    () async {
      final reference = ArtDescriptor(
        phash: Uint8List(8),
        dhash: Uint8List(8),
        color: Uint8List(48),
      );
      final query = ArtDescriptor(
        phash: Uint8List.fromList(List.filled(8, 255)),
        dhash: Uint8List.fromList(List.filled(8, 255)),
        color: Uint8List.fromList(List.filled(48, 255)),
      );
      final artIndex = ArtIndex.fromDescriptors(
        ['art-candidate'],
        [ArtLayout.standard],
        [reference],
      );
      final fingerprintIndex = FingerprintIndex.fromFingerprints(
        const [],
        const [],
      );
      final rectified = cv.Mat.zeros(352, 252, cv.MatType.CV_8UC3);
      try {
        final result = await CardRecognizer(fingerprintIndex).recognizeArtwork(
          rectifiedBgr: rectified,
          artIndex: artIndex,
          cardsByIds: (_) async => [_card('art-candidate')],
          ocr: (_) async => const ParsedCardText(),
          resolveOcr: (_) async => const [],
          descriptors0: [query, query, query],
          descriptors180: () async => [query, query, query],
        );

        expect(result.decision, ArtDecision.fallback);
        expect(result.result.best, isNull);
        expect(result.result.alternatives.map((card) => card.id), [
          'art-candidate',
        ]);
      } finally {
        rectified.dispose();
      }
    },
  );

  test('tie resolves only with an exact collector number and set', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
      candidates180: const [],
    );
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: (_) async => const ParsedCardText(number: '25', setCode: 'TST'),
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
      ocr: (_) async => const ParsedCardText(),
      resolveOcr: (_) async => const [],
    );
    expect(result.best, isNull);
    expect(result.alternatives.map((c) => c.id), ['a', 'b']);
  });

  test('number without a matching set cannot resolve an art tie', () async {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
      candidates180: const [],
    );
    final result = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: [_card('a'), _card('b')],
      ocr: (_) async => const ParsedCardText(number: '25'),
      resolveOcr: (_) async => [_card('a')],
    );
    expect(result.best, isNull);
  });

  test('isolated winner above the tie band is high below the old margin', () {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('a', 0.92), _candidate('b', 0.88)],
      candidates180: const [],
    );

    expect(evaluation.margin, closeTo(0.04, 0.0001));
    expect(evaluation.decision, ArtDecision.high);
  });

  test(
    'name, number and printed total resolve a tie without set code',
    () async {
      final first = _card('a', printedTotal: 165);
      final second = _card('b', printedTotal: 172);
      final evaluation = ArtMatcher.evaluate(
        candidates0: [_candidate('a', 0.90), _candidate('b', 0.89)],
        candidates180: const [],
      );
      final result = await ArtMatcher.resolve(
        evaluation: evaluation,
        cards: [first, second],
        ocr: (_) async => const ParsedCardText(
          number: '25',
          printedTotal: 165,
          nameGuess: 'pokemon',
        ),
        resolveOcr: (_) async => [first],
      );

      expect(result.best?.id, 'a');
      expect(result.decision, ArtDecision.high);
    },
  );

  test(
    'contradictory OCR cannot promote a below-floor art candidate',
    () async {
      final evaluation = ArtMatcher.evaluate(
        candidates0: [
          _candidate('art-match', 0.85),
          _candidate('runner-up', 0.80),
        ],
        candidates180: const [],
      );
      final result = await ArtMatcher.resolve(
        evaluation: evaluation,
        cards: [_card('art-match'), _card('runner-up')],
        ocr: (_) async => const ParsedCardText(
          number: '99',
          printedTotal: 222,
          nameGuess: 'different card',
        ),
        resolveOcr: (_) async => [_card('unrelated')],
      );

      expect(result.decision, ArtDecision.fallback);
      expect(result.best, isNull);
      expect(result.alternatives.map((card) => card.id), [
        'art-match',
        'runner-up',
      ]);
    },
  );

  test(
    'winning 180-degree art candidate preserves orientation for OCR',
    () async {
      final evaluation = ArtMatcher.evaluate(
        candidates0: [_candidate('a', 0.82), _candidate('b', 0.70)],
        candidates180: [_candidate('a', 0.85), _candidate('b', 0.70)],
      );
      var ocrOrientation = 0;
      await ArtMatcher.resolve(
        evaluation: evaluation,
        cards: [_card('a'), _card('b')],
        ocr: (orientation) async {
          ocrOrientation = orientation;
          return const ParsedCardText();
        },
        resolveOcr: (_) async => const [],
      );

      expect(evaluation.orientation, 180);
      expect(ocrOrientation, 180);
    },
  );

  test('equal orientation scores retain a decisive strong card', () {
    final evaluation = ArtMatcher.evaluate(
      candidates0: [_candidate('winner', 0.96), _candidate('other', 0.70)],
      candidates180: [_candidate('winner', 0.96), _candidate('other', 0.70)],
    );

    expect(evaluation.decision, ArtDecision.high);
    expect(evaluation.best?.cardId, 'winner');
  });

  test(
    'OCR reranks only art candidates and cannot add unrelated cards',
    () async {
      final evaluation = ArtMatcher.evaluate(
        candidates0: [
          _candidate('art-first', 0.91),
          _candidate('ocr-match', 0.90),
        ],
        candidates180: const [],
      );
      final result = await ArtMatcher.resolve(
        evaluation: evaluation,
        cards: [
          _card('art-first', normalizedNumber: '11'),
          _card('ocr-match'),
        ],
        ocr: (_) async => const ParsedCardText(
          number: '25',
          setCode: 'TST',
          nameGuess: 'pokemon',
        ),
        resolveOcr: (_) async => [_card('ocr-match'), _card('unrelated')],
      );

      expect(result.best?.id, 'ocr-match');
      expect(result.alternatives.map((card) => card.id), [
        'ocr-match',
        'art-first',
      ]);
      expect(
        result.alternatives.any((card) => card.id == 'unrelated'),
        isFalse,
      );
    },
  );

  test(
    'unresolved identical artwork remains a choice, not a selection',
    () async {
      final evaluation = ArtMatcher.evaluate(
        candidates0: [
          _candidate('reprint-a', 0.95),
          _candidate('reprint-b', 0.95),
        ],
        candidates180: [
          _candidate('reprint-a', 0.95),
          _candidate('reprint-b', 0.95),
        ],
      );
      final result = await ArtMatcher.resolve(
        evaluation: evaluation,
        cards: [_card('reprint-a'), _card('reprint-b')],
        ocr: (_) async => const ParsedCardText(),
        resolveOcr: (_) async => const [],
      );

      expect(result.best, isNull);
      expect(result.alternatives.map((card) => card.id), [
        'reprint-a',
        'reprint-b',
      ]);
    },
  );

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
  String setCode = 'TST',
  String number = '25',
  String normalizedNumber = '25',
  int printedTotal = 100,
  int? hp,
}) => CardModel(
  id: id,
  cleanName: cleanName,
  displayName: displayName,
  setCode: setCode,
  setName: 'Test Set',
  number: number,
  normalizedNumber: normalizedNumber,
  printedTotal: printedTotal,
  rarity: 'Common',
  artist: '',
  imagePath: '',
  hp: hp,
);
