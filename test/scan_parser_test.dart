import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:cardex/features/scanner/scan_parser.dart';
import 'package:cardex/features/scanner/ocr/ocr_codec.dart';

void main() {
  visionGuardTests();
  narrowByDetailsTests();
  garbledNameTests();
  neuralOcrCodecTests();
  foilGlareTests();
  group('CardTextParser Tests', () {
    test('Parses collector number 025/102 and cleans Pikachu card name', () {
      final lines = ['Basic Pokemon', 'Pikachu 60 HP', 'Gnaw 10', '025/102'];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isTrue);
      expect(result.name, 'Pikachu');
      expect(result.collectorNumber, '025/102');
    });

    test('Parses promo collector number SWSH123 and Stage 1 card name', () {
      final lines = ['Stage 1 Pokemon', 'Charizard 150 HP', 'SWSH 123'];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isTrue);
      expect(result.name, 'Charizard');
      expect(result.collectorNumber, 'SWSH123');
    });

    test('Corrects OCR confusions in SV collector numbers', () {
      final result = CardTextParser.parse(['Pikachu', 'Dsvi17/SV122']);
      expect(result.collectorNumber, 'SV117/SV122');
      expect(
        CardTextParser.sanitizeCollectorNumber('D sVI17/SV122'),
        'SV117/SV122',
      );
    });

    test('Corrects OCR confusions with regulation marks, letter o vs 0, and spaced numbers', () {
      expect(CardTextParser.sanitizeCollectorNumber('MW o09/163'), '009/163');
      expect(CardTextParser.sanitizeCollectorNumber('M o09/163'), '009/163');
      expect(CardTextParser.sanitizeCollectorNumber('MM o09/1 63'), '009/163');
      expect(CardTextParser.sanitizeCollectorNumber('E 009/163'), '009/163');
      expect(
        CardTextParser.sanitizeCollectorNumber('I MEG  en 001/132'),
        '001/132',
      );
      expect(CardTextParser.sanitizeCollectorNumber('D 038/072'), '038/072');
      expect(CardTextParser.sanitizeCollectorNumber('E009/163'), '009/163');

      final result = CardTextParser.parse(['Oddish', 'MW o09/163']);
      expect(result.collectorNumber, '009/163');
      expect(result.name, 'Oddish');
    });

    test('Returns invalid when both name and collector number are missing', () {
      final lines = [''];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isFalse);
    });

    test('Cleans prefixes like Basic, Stage 2, HP while keeping VMAX', () {
      expect(
        CardTextParser.cleanName('Basic Mewtwo VMAX 240 HP'),
        'Mewtwo VMAX',
      );
      expect(CardTextParser.cleanName('Stage 2 Gengar 130HP'), 'Gengar');
    });

    test('Strictly excludes STAGE + number/letter', () {
      expect(CardTextParser.cleanName('STAGE 1 Charizard'), 'Charizard');
      expect(CardTextParser.cleanName('STAGE1 Charizard'), 'Charizard');
      expect(CardTextParser.cleanName('STAGE A Charizard'), 'Charizard');
      expect(CardTextParser.cleanName('STAGE 2 Pidgeot'), 'Pidgeot');
    });
  });

  test('Collector number survives symbol noise before it', () {
    expect(CardTextParser.sanitizeCollectorNumber('E 6 009/163 ◆'), '009/163');
    expect(CardTextParser.sanitizeCollectorNumber('E 009/163'), '009/163');
    expect(
      CardTextParser.sanitizeCollectorNumber('I MEG  en 001/132'),
      '001/132',
    );
    expect(CardTextParser.sanitizeCollectorNumber('D 038/072'), '038/072');
  });

  test('Carnivine card: top line wins, dex line ignored', () {
    final r = CardTextParser.parse([
      'BASIC Carnivine HP 110',
      'Big Bite 30',
      'NO.455 Bug Catcher Pokémon HT:1.4m WT:27.0kg',
      '009/163',
    ]);
    expect(r.name, 'Carnivine');
    expect(r.collectorNumber, '009/163');
  });

  group('ScanLockDetector Stability Tests', () {
    test('Locks after the same card appears in two of three frames', () {
      final detector = ScanLockDetector();
      const r1 = CardTextParserResult(name: 'Ditto VMAX');

      expect(detector.processFrame(r1), isFalse);
      expect(detector.processFrame(r1), isTrue);
    });

    test('Locks on a stable name when collector number OCR varies', () {
      final detector = ScanLockDetector();
      const frames = [
        CardTextParserResult(name: 'Ditto VMAX', collectorNumber: '025/102'),
        CardTextParserResult(name: 'Ditto VMAX'),
        CardTextParserResult(name: 'Ditto VMAX', collectorNumber: '025'),
      ];

      expect(detector.processFrame(frames[0]), isFalse);
      expect(detector.processFrame(frames[1]), isTrue);
    });

    test('Locks on a stable number when glare garbles the name each frame', () {
      final detector = ScanLockDetector();
      const frames = [
        CardTextParserResult(name: 'Arnivine', collectorNumber: '009/163'),
        CardTextParserResult(name: 'Carnivine', collectorNumber: '009/163'),
      ];

      expect(detector.processFrame(frames[0]), isFalse);
      expect(detector.processFrame(frames[1]), isTrue);
    });

    test('Does not lock on one valid frame or invalid frames', () {
      final detector = ScanLockDetector();
      const valid = CardTextParserResult(name: 'Ditto VMAX');
      const invalid = CardTextParserResult(name: null);

      expect(detector.processFrame(valid), isFalse);
      expect(detector.processFrame(invalid), isFalse);
      expect(detector.processFrame(invalid), isFalse);
    });
  });

  group('damaged VMAX with glued HP', () {
    test('"Charizard VaX330" + separate VMAX line becomes one clean name, HP and number kept', () {
      final r = CardTextParser.parse([
        'Charizard VaX330',
        'VMAX',
        'D SV107/122',
      ]);
      expect(r.name, 'Charizard VMAX');
      expect(r.collectorNumber, 'SV107/122');
    });

    test('Reads the card as printed on one line', () {
      final r = CardTextParser.parse(['Charizard Vmax HP330', 'D SV107/122']);
      expect(r.name, 'Charizard VMAX');
      expect(r.collectorNumber, 'SV107/122');
    });

    test('No second VMAX when the name already has one', () {
      expect(
        CardTextParser.parse(['Charizard VMAX', 'VMAX']).name,
        'Charizard VMAX',
      );
    });

    test('repairOcrName fixes VaX and glued HP, leaves real names alone', () {
      expect(repairOcrName('Charizard VaX330'), 'Charizard VMAX');
      expect(repairOcrName('Charizard VMAX'), 'Charizard VMAX');
      expect(repairOcrName('Porygon2'), 'Porygon2');
    });
  });

  group('ScanLockDetector consensus', () {
    test(
      'Keeps the number read in earlier frames when the newest frame lost it',
      () {
        final detector = ScanLockDetector();
        detector.processFrame(
          const CardTextParserResult(
            name: 'Ditto VMAX',
            collectorNumber: 'SV087/122',
          ),
        );
        detector.processFrame(
          const CardTextParserResult(
            name: 'Ditto VMAX',
            collectorNumber: 'SV087',
          ),
        );
        detector.processFrame(const CardTextParserResult(name: 'Ditto VMAX'));

        final c = detector.consensus!;
        expect(c.name, 'Ditto VMAX');
        expect(c.collectorNumber, 'SV087/122');
      },
    );

    test('A single misread number loses the vote', () {
      final detector = ScanLockDetector();
      detector.processFrame(
        const CardTextParserResult(name: 'Pikachu', collectorNumber: 'SV067'),
      );
      detector.processFrame(
        const CardTextParserResult(name: 'Pikachu', collectorNumber: 'SV087'),
      );
      detector.processFrame(
        const CardTextParserResult(name: 'Pikachu', collectorNumber: 'SV087'),
      );

      expect(detector.consensus!.collectorNumber, 'SV087');
    });

    test('Ignores frames of a different card and has no consensus without a valid frame', () {
      final detector = ScanLockDetector();
      expect(detector.consensus, isNull);
      detector.processFrame(
        const CardTextParserResult(name: 'Mew', collectorNumber: 'GG04/GG70'),
      );
      detector.processFrame(
        const CardTextParserResult(name: 'Ditto', collectorNumber: '025/102'),
      );

      expect(detector.consensus!.collectorNumber, '025/102');
      detector.processFrame(const CardTextParserResult(name: null));
      expect(detector.consensus, isNull);
    });
  });

  group('ImageSharpnessEvaluator & BoundingBoxOverlapHelper Tests', () {
    test('Computes IoU correctly for overlapping boxes', () {
      final boxA = [0.0, 0.0, 100.0, 100.0];
      final boxB = [50.0, 50.0, 150.0, 150.0];
      final iou = BoundingBoxOverlapHelper.computeIoU(boxA, boxB);
      expect(iou, greaterThan(0.0));
      expect(iou, lessThan(1.0));
    });

    test('Computes Laplacian variance sharpness on dummy bytes', () {
      final width = 64;
      final height = 64;
      final dummyBytes = Uint8List(width * height);
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          if (x > 10 && x < 50 && y > 10 && y < 50) {
            dummyBytes[y * width + x] = 255;
          } else {
            dummyBytes[y * width + x] = 0;
          }
        }
      }
      final variance = ImageSharpnessEvaluator.computeLaplacianVariance(
        dummyBytes,
        width,
        height,
      );
      expect(variance, greaterThan(0.0));
    });
  });

  group('Card Candidate & Normalization Tests', () {
    test('normalizeCardNumber normalizes prefix and numbers properly', () {
      expect(normalizeCardNumber('SV087/SV122'), 'SV87');
      expect(normalizeCardNumber('SV087'), 'SV87');
      expect(normalizeCardNumber('085'), '85');
      expect(normalizeCardNumber('GG44'), 'GG44');
    });

    test('CardCandidate.fromMap falls back to id prefix/suffix if localId is missing', () {
      final map = {'id': 'swsh4.5-SV087', 'name': 'Galarian Perrserker'};
      final candidate = CardCandidate.fromMap(map);
      expect(candidate.localId, 'SV087');
    });

    test(
      'findBestCardMatch prefers SV087 over 085 when scanned SV087/SV122',
      () {
        final c1 = CardCandidate.fromMap({
          'id': 'swsh12.5-085',
          'name': 'Galarian Perrserker',
          'localId': '085',
        });
        final c2 = CardCandidate.fromMap({
          'id': 'swsh4.5-SV087',
          'name': 'Galarian Perrserker',
          'localId': 'SV087',
        });

        final best = findBestCardMatch(
          [c1, c2],
          scannedNumber: 'SV087/SV122',
          scannedHp: null,
          scannedAbilitiesOrAttacks: [],
        );

        expect(best, isNotNull);
        expect(best!.id, 'swsh4.5-SV087');
      },
    );

    test(
      'Selects a unique exact-name result when other scan details are missing',
      () {
        final candidate = CardCandidate.fromMap({
          'id': 'set-pikachu-1',
          'name': 'Pikachu',
          'localId': '1',
        });

        final best = findBestCardMatch(
          [candidate],
          scannedName: 'Pikachu',
          scannedNumber: null,
          scannedHp: null,
          scannedAbilitiesOrAttacks: [],
        );

        expect(best?.id, 'set-pikachu-1');
      },
    );

    test(
      'Does not return a different card number based on matching attacks',
      () {
        final candidate = CardCandidate.fromMap({
          'id': 'swsh12.5-085',
          'name': 'Galarian Perrserker',
          'localId': '085',
          'attacks': [
            {'name': 'Metal Claw'},
          ],
        });

        final best = findBestCardMatch(
          [candidate],
          scannedName: 'Galarian Perrserker',
          scannedNumber: 'SV087/SV122',
          scannedHp: null,
          scannedAbilitiesOrAttacks: ['Metal Claw'],
        );

        expect(best, isNull);
      },
    );

    test('Does not choose between equally plausible same-name variants', () {
      final candidates = [
        CardCandidate.fromMap({
          'id': 'set-a-1',
          'name': 'Pikachu',
          'localId': '1',
          'attacks': [
            {'name': 'Thunderbolt'},
          ],
        }),
        CardCandidate.fromMap({
          'id': 'set-b-1',
          'name': 'Pikachu',
          'localId': '1',
          'attacks': [
            {'name': 'Thunderbolt'},
          ],
        }),
      ];

      final best = findBestCardMatch(
        candidates,
        scannedName: 'Pikachu',
        scannedNumber: null,
        scannedHp: null,
        scannedAbilitiesOrAttacks: ['Thunderbolt'],
      );

      expect(best, isNull);
    });

    test(
      'Rejects partial-name results when collector numbers happen to match',
      () {
        final candidate = CardCandidate.fromMap({
          'id': 'set-25',
          'name': 'Flying Pikachu VMAX',
          'localId': '025',
        });

        final best = findBestCardMatch(
          [candidate],
          scannedName: 'Pikachu',
          scannedNumber: '025/102',
          scannedHp: null,
          scannedAbilitiesOrAttacks: [],
        );

        expect(best, isNull);
      },
    );
  });

  group('Fuzzy name matching', () {
    test(
      'editDistance and namesMatch tolerate one typo, not a suffix swap',
      () {
        expect(editDistance('charzard', 'charizard'), 1);
        expect(namesMatch('Charzard', 'Charizard'), isTrue);
        expect(namesMatch('Charizard', 'Charizard ex'), isFalse);
      },
    );

    test('nameVariants strips regional prefix and toggles ex', () {
      expect(nameVariants('Alolan Vulpix'), [
        'Alolan Vulpix',
        'Vulpix',
        'Vulpix ex',
      ]);
      expect(nameVariants('Charizard ex'), ['Charizard ex', 'Charizard']);
    });

    test('findBestCardMatch accepts a typo name only with exact number', () {
      final cards = [
        CardCandidate.fromMap({
          'id': 'sv03-004',
          'name': 'Charizard',
          'localId': '004',
        }),
      ];
      expect(
        findBestCardMatch(
          cards,
          scannedName: 'Charzard',
          scannedNumber: '004/197',
          scannedHp: null,
          scannedAbilitiesOrAttacks: const [],
        ),
        isNotNull,
      );
      expect(
        findBestCardMatch(
          cards,
          scannedName: 'Charzard',
          scannedNumber: null,
          scannedHp: null,
          scannedAbilitiesOrAttacks: const [],
        ),
        isNull,
      );
    });
  });
}

void visionGuardTests() {
  group('visionReadIsTrusted', () {
    const ocrEternatus = CardTextParserResult(name: 'Eternatus VMAX');
    const none = CardTextParserResult();

    test('rejects a vision name that contradicts the OCR name', () {
      const vision = CardTextParserResult(name: 'Centiskorch VMAX');
      expect(
        visionReadIsTrusted(
          ocr: ocrEternatus,
          vision: vision,
          lines: const ['Eternatus VMAX'],
          repeatedRead: true,
        ),
        isFalse,
      );
    });

    test('accepts a vision read that agrees with OCR', () {
      const vision = CardTextParserResult(
        name: 'Eternatus VMAX',
        collectorNumber: 'SV122/SV122',
      );
      expect(
        visionReadIsTrusted(
          ocr: ocrEternatus,
          vision: vision,
          lines: const [],
          repeatedRead: false,
        ),
        isTrue,
      );
    });

    test('with no OCR name, a lone unsupported vision read is rejected', () {
      const vision = CardTextParserResult(name: 'Centiskorch VMAX');
      expect(
        visionReadIsTrusted(
          ocr: none,
          vision: vision,
          lines: const ['Eternatus', 'VMAX', '330 HP'],
          repeatedRead: false,
        ),
        isFalse,
      );
    });

    test('with no OCR name, OCR text mentioning the word (even with a typo) supports it', () {
      const vision = CardTextParserResult(name: 'Centiskorch VMAX');
      expect(
        visionReadIsTrusted(
          ocr: none,
          vision: vision,
          lines: const ['Centiskorch', '1O0 HP'],
          repeatedRead: false,
        ),
        isTrue,
      );
      expect(
        visionReadIsTrusted(
          ocr: none,
          vision: vision,
          lines: const ['Centlskorch'],
          repeatedRead: false,
        ),
        isTrue,
      );
    });

    test('with no OCR name, a second matching vision read is accepted', () {
      const vision = CardTextParserResult(name: 'Centiskorch VMAX');
      expect(
        visionReadIsTrusted(
          ocr: none,
          vision: vision,
          lines: const [],
          repeatedRead: true,
        ),
        isTrue,
      );
    });
  });
}

void narrowByDetailsTests() {
  group('narrowByDetails', () {
    CardCandidate card(String id, int hp, List<String> attacks) =>
        CardCandidate(
          id: id,
          name: 'Morpeko V',
          hp: hp,
          attacks: attacks,
          rawData: {'id': id},
        );

    test('keeps the only card whose attack and HP match the scan', () {
      final a = card('swsh1-79', 180, ['Max Discharge']);
      final b = card('swsh4.5-37', 200, ['Spinning Attack']);
      final result = narrowByDetails(
        [a, b],
        scannedHp: 180,
        scannedMoves: ['Max Discharge'],
      );
      expect(result, [a]);
    });

    test('returns all candidates when nothing matches', () {
      final a = card('x-1', 180, ['A']);
      final b = card('x-2', 200, ['B']);
      expect(
        narrowByDetails([a, b], scannedHp: null, scannedMoves: ['Zzz']).length,
        2,
      );
    });
  });
}

void garbledNameTests() {
  group('garbled OCR names', () {
    test('repairs junk prefix, W-for-V and glued suffix', () {
      expect(
        CardTextParser.cleanName('NAY CentiskorchWMAX'),
        'Centiskorch VMAX',
      );
      expect(repairOcrName('Eternatus WMAX'), 'Eternatus VMAX');
      expect(repairOcrName('Mewtwo VMAX'), 'Mewtwo VMAX');
      expect(repairOcrName('M Charizard ex'), 'M Charizard ex');
    });

    test('a garbled OCR name no longer blocks a vision read that the OCR text supports', () {
      const ocr = CardTextParserResult(name: 'NAY CentiskorchWMAX');
      const vision = CardTextParserResult(name: 'Centiskorch VMAX');
      expect(
        visionReadIsTrusted(
          ocr: ocr,
          vision: vision,
          lines: const ['NAY CentiskorchWMAX', '320 HP'],
          repeatedRead: false,
        ),
        isTrue,
      );
    });
  });
}

void neuralOcrCodecTests() {
  group('neural OCR codec', () {
    test('isSuspiciousName flags damaged names and spares clean ones', () {
      expect(isSuspiciousName(null), isTrue);
      expect(isSuspiciousName('NAY CentiskorchWMAX'), isTrue);
      expect(isSuspiciousName('CentiskorchVMAX'), isTrue);
      expect(isSuspiciousName('Ditto V'), isTrue);
      expect(isSuspiciousName('Ch4rizard'), isTrue);
      expect(isSuspiciousName('Mewtwo VMAX'), isFalse);
      expect(isSuspiciousName("Farfetch'd"), isFalse);
      expect(isSuspiciousName('Porygon2'), isFalse);
      expect(isSuspiciousName('Iron Valiant ex'), isFalse);
    });

    test('ctcGreedyDecode collapses repeats and blanks', () {
      final charset = ppocrCharset(
        'a\nb\nc',
      ); // 0 blank, 1 a, 2 b, 3 c, 4 space
      List<double> hot(int i) => [
        for (var k = 0; k < 5; k++) k == i ? 0.9 : 0.025,
      ];
      final read = ctcGreedyDecode([
        hot(1),
        hot(1),
        hot(0),
        hot(1),
        hot(2),
        hot(2),
        hot(3),
      ], charset)!;
      expect(read.text, 'aabc');
      expect(read.confidence, closeTo(0.9, 1e-9));
      expect(ctcGreedyDecode([hot(0), hot(0)], charset), isNull);
    });

    test('decodePieces handles sentencepiece and byte-level vocabularies', () {
      expect(
        decodePieces(['<s>', '▁Centi', 'skorch', '▁V', 'MAX', '</s>']),
        'Centiskorch VMAX',
      );
      expect(
        decodePieces(['Cent', 'isk', 'orch', 'ĠV', 'MAX']),
        'Centiskorch VMAX',
      );
    });

    test('pickBestTitleRead repairs text and prefers agreement', () {
      final best = pickBestTitleRead(const [
        TitleRead('NAY CentiskorchWMAX', 0.55, 'paddle'),
        TitleRead('Centiskorch VMAX', 0.7, 'trocr'),
      ])!;
      expect(best.text, 'Centiskorch VMAX');
      expect(
        pickBestTitleRead(const [TitleRead('Zzz', 0.2, 'paddle')]),
        isNull,
      );
    });
  });
}

void foilGlareTests() {
  group('letter collector numbers', () {
    test('promo and set-prefixed numbers survive', () {
      expect(CardTextParser.sanitizeCollectorNumber('SWSH123'), 'SWSH123');
      expect(CardTextParser.sanitizeCollectorNumber('SWSH 123'), 'SWSH123');
      expect(CardTextParser.sanitizeCollectorNumber('SVP001'), 'SVP001');
      expect(CardTextParser.sanitizeCollectorNumber('G SVP 001'), 'SVP001');
      expect(
        CardTextParser.sanitizeCollectorNumber('SV087/SV122'),
        'SV087/SV122',
      );
      expect(CardTextParser.sanitizeCollectorNumber('GG04/GG70'), 'GG04/GG70');
      expect(CardTextParser.sanitizeCollectorNumber('TG12/TG30'), 'TG12/TG30');
      expect(CardTextParser.sanitizeCollectorNumber('SM01'), 'SM01');
      expect(CardTextParser.sanitizeCollectorNumber('XY-45'), 'XY45');
    });

    test('glare misreads of 0/1 inside the number are repaired', () {
      expect(CardTextParser.sanitizeCollectorNumber('GG04/GG7O'), 'GG04/GG70');
      expect(CardTextParser.sanitizeCollectorNumber('TG1O/TG3O'), 'TG10/TG30');
      expect(CardTextParser.sanitizeCollectorNumber('SVP00l'), 'SVP001');
    });

    test('attack lines are not mistaken for collector numbers', () {
      final r = CardTextParser.parse([
        'Pikachu V',
        'Gnaw 10',
        'Spark 30',
        'SWSH123',
      ]);
      expect(r.collectorNumber, 'SWSH123');
    });

    test('normalizeCardNumber keeps prefixes and ignores spaces', () {
      expect(normalizeCardNumber('SWSH 123'), 'SWSH123');
      expect(normalizeCardNumber('SVP001'), 'SVP1');
      expect(normalizeCardNumber('TG12/TG30'), 'TG12');
      expect(normalizeCardNumber('GG04/GG70'), 'GG4');
    });

    test(
      'SVP print matches a prefix-less TCGdex localId, exact prefix still wins',
      () {
        final promo = CardCandidate.fromMap({
          'id': 'svp-001',
          'name': 'Pikachu',
          'localId': '001',
        });
        expect(
          findBestCardMatch(
            [promo],
            scannedName: 'Pikachu',
            scannedNumber: 'SVP001',
            scannedHp: null,
            scannedAbilitiesOrAttacks: [],
          ),
          isNotNull,
        );
        final other = CardCandidate.fromMap({
          'id': 'x-svp001',
          'name': 'Pikachu',
          'localId': 'SVP001',
        });
        final best = findBestCardMatch(
          [promo, other],
          scannedName: 'Pikachu',
          scannedNumber: 'SVP001',
          scannedHp: null,
          scannedAbilitiesOrAttacks: [],
        );
        expect(best?.id, 'x-svp001');
        expect(cardNumbersMatch('SV87', '85'), isFalse);
      },
    );
  });

  group('glare-damaged suffix names', () {
    test('VMAX / VSTAR / V-UNION variants', () {
      expect(repairOcrName('Mewtwovmax'), 'Mewtwo VMAX');
      expect(repairOcrName('Pikachu V MAX'), 'Pikachu VMAX');
      expect(repairOcrName('GiratinaVSTAR'), 'Giratina VSTAR');
      expect(repairOcrName('Giratina Vstar'), 'Giratina VSTAR');
      expect(repairOcrName('Mewtwo-VMAX'), 'Mewtwo VMAX');
      expect(repairOcrName('ZacianV-UNION'), 'Zacian V-UNION');
      expect(repairOcrName('Zacian V UNION'), 'Zacian V-UNION');
    });

    test('ex / GX / BREAK / MEGA variants', () {
      expect(repairOcrName('Charizardex'), 'Charizard ex');
      expect(repairOcrName('Charizard Ex'), 'Charizard ex');
      expect(repairOcrName('PikachuGX'), 'Pikachu GX');
      expect(repairOcrName('Charizard gx'), 'Charizard GX');
      expect(repairOcrName('GreninjaBREAK'), 'Greninja BREAK');
      expect(repairOcrName('NAY MEGA Charizard X ex'), 'Mega Charizard X ex');
    });

    test('clean names and hyphenated old suffixes are untouched', () {
      for (final n in [
        'Mewtwo-EX',
        'Charizard-GX',
        'Iron Valiant ex',
        'Mr. Mime',
        "Farfetch'd",
        'Porygon2',
        'Vileplume',
        'Mewtwo V',
      ]) {
        expect(repairOcrName(n), n);
      }
    });

    test('cleanName drops glare specks around a foil name', () {
      expect(CardTextParser.cleanName('- Pikachu VMAX .'), 'Pikachu VMAX');
      expect(CardTextParser.cleanName('Mewtwo V|MAX 320 HP'), 'Mewtwo VMAX');
      expect(CardTextParser.cleanName('*Charizardex|'), 'Charizard ex');
    });

    test('nameVariants strips the V-UNION suffix and regional prefix', () {
      expect(nameVariants('Zacian V-UNION'), contains('Zacian'));
      final galarianVariants = nameVariants('Galarian Moltres VMAX');
      expect(
        galarianVariants,
        containsAll([
          'Galarian Moltres VMAX',
          'Moltres VMAX',
          'Galarian Moltres',
          'Moltres',
        ]),
      );
    });

    test('multi-line Galarian / regional prefix and VMAX name parsing', () {
      final multiLine1 = CardTextParser.parse([
        'BASIC POKEMON',
        'Galarian',
        'Moltres VMAX 330 HP',
        '177/198',
      ]);
      expect(multiLine1.name, 'Galarian Moltres VMAX');
      expect(multiLine1.collectorNumber, '177/198');

      final multiLine2 = CardTextParser.parse([
        'Galarian',
        'Sirfetch\'d',
        'VMAX',
        '175/192',
      ]);
      expect(multiLine2.name, 'Galarian Sirfetch\'d VMAX');

      expect(isRegionalPrefixOnly('Galarian'), isTrue);
      expect(isRegionalPrefixOnly('Alolan'), isTrue);
      expect(isRegionalPrefixOnly('Moltres'), isFalse);
      expect(isSuspiciousName('Galarian'), isTrue);
    });
  });

  group('enhanceForOcr', () {
    test('stretches a washed-out crop and leaves a flat one alone', () {
      final washed = img.Image(width: 20, height: 20);
      for (final p in washed) {
        final v = p.x < 10 ? 200 : 235;
        p
          ..r = v
          ..g = v
          ..b = v;
      }
      final out = enhanceForOcr(washed);
      expect(out.getPixel(0, 0).r, lessThan(60));
      expect(out.getPixel(15, 0).r, greaterThan(200));

      final flat = img.Image(width: 8, height: 8)
        ..clear(img.ColorRgb8(128, 128, 128));
      expect(identical(enhanceForOcr(flat), flat), isTrue);
    });
  });
}
