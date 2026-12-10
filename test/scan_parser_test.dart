import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/features/scanner/scan_parser.dart';

void main() {
  group('CardTextParser Tests', () {
    test('Parses collector number 025/102 and cleans Pikachu card name', () {
      final lines = [
        'Basic Pokemon',
        'Pikachu 60 HP',
        'Gnaw 10',
        '025/102',
      ];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isTrue);
      expect(result.name, 'Pikachu');
      expect(result.collectorNumber, '025/102');
    });

    test('Parses promo collector number SWSH123 and Stage 1 card name', () {
      final lines = [
        'Stage 1 Pokemon',
        'Charizard 150 HP',
        'SWSH 123',
      ];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isTrue);
      expect(result.name, 'Charizard');
      expect(result.collectorNumber, 'SWSH123');
    });

    test('Returns invalid when both name and collector number are missing', () {
      final lines = [''];
      final result = CardTextParser.parse(lines);

      expect(result.isValid, isFalse);
    });

    test('Cleans prefixes like Basic, Stage 2, HP while keeping VMAX', () {
      expect(CardTextParser.cleanName('Basic Mewtwo VMAX 240 HP'), 'Mewtwo VMAX');
      expect(CardTextParser.cleanName('Stage 2 Gengar 130HP'), 'Gengar');
    });
  });

  group('ScanLockDetector 2 Consecutive Frames Lock Tests', () {
    test('Locks on 2 consecutive identical valid frames', () {
      final detector = ScanLockDetector();
      const validResult = CardTextParserResult(name: 'Pikachu', collectorNumber: '025/102');

      // Frame 1: first detection (no lock yet)
      final locked1 = detector.processFrame(validResult);
      expect(locked1, isFalse);

      // Frame 2: second consecutive identical frame -> LOCK!
      final locked2 = detector.processFrame(validResult);
      expect(locked2, isTrue);
    });

    test('Does not lock if frames differ or are interrupted', () {
      final detector = ScanLockDetector();
      const resultA = CardTextParserResult(name: 'Pikachu', collectorNumber: '025/102');
      const resultB = CardTextParserResult(name: 'Charizard', collectorNumber: '004/102');
      const invalidResult = CardTextParserResult(name: null, collectorNumber: null);

      // Frame 1: result A
      expect(detector.processFrame(resultA), isFalse);

      // Frame 2: invalid frame interrupts consecutive match
      expect(detector.processFrame(invalidResult), isFalse);

      // Frame 3: result A again (starts new count)
      expect(detector.processFrame(resultA), isFalse);

      // Frame 4: result B (different key)
      expect(detector.processFrame(resultB), isFalse);

      // Frame 5: result B again -> LOCK!
      expect(detector.processFrame(resultB), isTrue);
    });

    test('Reset clears state', () {
      final detector = ScanLockDetector();
      const result = CardTextParserResult(name: 'Pikachu', collectorNumber: '025/102');

      detector.processFrame(result);
      detector.reset();

      // Next frame after reset is treated as 1st frame
      expect(detector.processFrame(result), isFalse);
      // Following frame locks
      expect(detector.processFrame(result), isTrue);
    });
  });
}
