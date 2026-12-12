import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/data/db/card_catalog_matcher.dart';
import 'package:cardex/features/scanner/card_recognition.dart';

void main() {
  test('fingerprints match the catalog builder', () {
    final rgb = Uint8List(32 * 32 * 3);
    for (var y = 0; y < 32; y++) {
      for (var x = 0; x < 32; x++) {
        final value = (x * 13 + y * 17 + (x * y) % 31) % 256;
        final offset = (y * 32 + x) * 3;
        rgb[offset] = value;
        rgb[offset + 1] = value;
        rgb[offset + 2] = value;
      }
    }

    final fingerprint = fingerprintRgb(rgb, 32, 32);

    expect(
      fingerprint.phash,
      Uint8List.fromList([0x93, 0x48, 0x1b, 0x48, 0x1e, 0xbd, 0xe2, 0xbc]),
    );
    expect(
      fingerprint.dhash,
      Uint8List.fromList([0xf7, 0xde, 0xbd, 0xfb, 0xef, 0xde, 0x7d, 0xf7]),
    );
    expect(
      fingerprint.histogram,
      Uint8List.fromList([
        0x1f,
        0x22,
        0x22,
        0x20,
        0x1e,
        0x1f,
        0x1f,
        0x20,
        0x1f,
        0x22,
        0x22,
        0x20,
        0x1e,
        0x1f,
        0x1f,
        0x20,
        0x1f,
        0x22,
        0x22,
        0x20,
        0x1e,
        0x1f,
        0x1f,
        0x20,
      ]),
    );
  });

  test('color fingerprints match the catalog builder', () {
    final rgb = Uint8List(32 * 32 * 3);
    for (var y = 0; y < 32; y++) {
      for (var x = 0; x < 32; x++) {
        final offset = (y * 32 + x) * 3;
        rgb[offset] = (x * 17) % 256;
        rgb[offset + 1] = (y * 23) % 256;
        rgb[offset + 2] = ((x + y) * 11) % 256;
      }
    }

    final fingerprint = fingerprintRgb(rgb, 32, 32);

    expect(
      _hammingDistance(
        fingerprint.phash,
        Uint8List.fromList([0x08, 0xc6, 0x96, 0x36, 0x62, 0x27, 0xed, 0xf8]),
      ),
      lessThanOrEqualTo(2),
    );
    expect(
      fingerprint.dhash,
      Uint8List.fromList([0xeb, 0xe7, 0xef, 0xcf, 0xae, 0x6d, 0xeb, 0xe7]),
    );
    expect(
      fingerprint.histogram,
      Uint8List.fromList([
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x20,
        0x28,
        0x18,
        0x28,
        0x20,
        0x18,
        0x20,
        0x20,
        0x22,
        0x1c,
        0x23,
        0x21,
        0x1f,
        0x1f,
        0x1f,
      ]),
    );
  });

  test('fingerprints are compact and identical artwork has zero distance', () {
    final rgb = Uint8List.fromList(
      List.generate(32 * 32 * 3, (index) => index % 3 == 0 ? 220 : 40),
    );
    final first = fingerprintRgb(rgb, 32, 32);
    final second = fingerprintRgb(Uint8List.fromList(rgb), 32, 32);

    expect(first.phash, hasLength(8));
    expect(first.dhash, hasLength(8));
    expect(first.histogram, hasLength(24));
    expect(visualDistance(first, second), 0);
  });

  test('color histogram separates different card artwork colors', () {
    final red = fingerprintRgb(
      Uint8List.fromList(
        List.generate(24 * 24 * 3, (i) => i % 3 == 0 ? 255 : 0),
      ),
      24,
      24,
    );
    final blue = fingerprintRgb(
      Uint8List.fromList(
        List.generate(24 * 24 * 3, (i) => i % 3 == 2 ? 255 : 0),
      ),
      24,
      24,
    );

    expect(visualDistance(red, blue), greaterThan(0.1));
  });

  test(
    'reranking combines OCR number/name evidence with visual similarity',
    () {
      final targetImage = fingerprintRgb(
        Uint8List.fromList(
          List.generate(24 * 24 * 3, (i) => i % 3 == 0 ? 255 : 0),
        ),
        24,
        24,
      );
      final otherImage = fingerprintRgb(
        Uint8List.fromList(
          List.generate(24 * 24 * 3, (i) => i % 3 == 2 ? 255 : 0),
        ),
        24,
        24,
      );
      final ranked = rankCatalogRows({
        'name': 'Pikac0u',
        'number': '025/102',
        'visual': targetImage.toMap(),
        'limit': 5,
        'rows': [
          _cardRow('set-a-025', fingerprint: otherImage),
          _cardRow('set-b-025', fingerprint: targetImage),
        ],
      });

      expect((ranked.first['card']! as Map)['id'], 'set-b-025');
      expect((ranked.first['card']! as Map)['catalogLocal'], isTrue);
      expect(
        ranked.first['confidence'],
        greaterThan(ranked.last['confidence'] as num),
      );
    },
  );

  test(
    'reranking matches SV/SVP prefixed numbers against prefix-less local_id',
    () {
      final targetImage = fingerprintRgb(
        Uint8List.fromList(
          List.generate(24 * 24 * 3, (i) => i % 3 == 1 ? 255 : 0),
        ),
        24,
        24,
      );
      final ranked = rankCatalogRows({
        'name': 'Sprigatito',
        'number': 'SVP001',
        'visual': targetImage.toMap(),
        'limit': 5,
        'rows': [
          {
            'id': 'svp-001',
            'name': 'Sprigatito',
            'local_id': '001',
            'set_name': 'SVP Black Star Promos',
            'rarity': 'Promo',
            'image_url': 'https://assets.example/svp-001/high.webp',
            ...targetImage.toMap(),
          },
        ],
      });

      expect(ranked, hasLength(1));
      expect((ranked.first['card']! as Map)['id'], 'svp-001');
      expect(ranked.first['confidence'], greaterThan(0.9));
    },
  );
}

Map<String, Object?> _cardRow(
  String id, {
  required CardFingerprint fingerprint,
}) => {
  'id': id,
  'name': 'Pikachu',
  'local_id': '025',
  'set_name': id == 'set-a-025' ? 'Other Set' : 'Target Set',
  'rarity': 'Rare',
  'image_url': 'https://assets.example/$id/high.webp',
  ...fingerprint.toMap(),
};

int _hammingDistance(Uint8List left, Uint8List right) {
  var distance = 0;
  for (var index = 0; index < left.length; index++) {
    var bits = left[index] ^ right[index];
    while (bits != 0) {
      distance++;
      bits &= bits - 1;
    }
  }
  return distance;
}
