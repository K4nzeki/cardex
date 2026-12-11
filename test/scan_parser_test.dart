import 'dart:typed_data';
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

  group('ScanLockDetector Sliding Window Voting Tests', () {
    test('Locks on 2 out of 3 matching frames', () {
      final detector = ScanLockDetector();
      const r1 = CardTextParserResult(name: 'Ditto VMAX');
      const r2 = CardTextParserResult(name: 'Ditto VMAX');

      expect(detector.processFrame(r1), isFalse);
      expect(detector.processFrame(r2), isTrue);
    });

    test('Reset clears state', () {
      final detector = ScanLockDetector();
      const result = CardTextParserResult(name: 'Ditto VMAX');

      detector.processFrame(result);
      detector.reset();

      expect(detector.processFrame(result), isFalse);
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
      final variance = ImageSharpnessEvaluator.computeLaplacianVariance(dummyBytes, width, height);
      expect(variance, greaterThan(0.0));
    });
  });
}
