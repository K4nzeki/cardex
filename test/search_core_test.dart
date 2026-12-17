import 'package:cardex/core/query_parser.dart';
import 'package:cardex/core/ranking.dart';
import 'package:cardex/core/text_normalizer.dart';
import 'package:cardex/models/card_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _codes = {'SVI', 'OBF', 'MEW', 'BS'};

ParsedQuery parse(String q) => QueryParser.parse(q, knownSetCodes: _codes);

void main() {
  group('TextNormalizer', () {
    test('folds diacritics so Flabebe matches Flabébé', () {
      expect(TextNormalizer.normalize('Flabébé'), 'flabebe');
      expect(TextNormalizer.normalize('Pokémon'), 'pokemon');
    });
    test('strips leading zeros', () {
      expect(TextNormalizer.stripLeadingZeros('036'), '36');
      expect(TextNormalizer.stripLeadingZeros('025'), '25');
      expect(TextNormalizer.stripLeadingZeros('0'), '0');
    });
  });

  group('QueryParser shorthand (plan §1/§4)', () {
    test('"SVI 198" -> set + number', () {
      final q = parse('SVI 198');
      expect(q.setCode, 'SVI');
      expect(q.number, '198');
      expect(q.nameTerms, isEmpty);
    });
    test('"OBF 125/197" -> set + number + printed total', () {
      final q = parse('OBF 125/197');
      expect(q.setCode, 'OBF');
      expect(q.number, '125');
      expect(q.printedTotal, 197);
    });
    test('"036/072" -> fraction only, zeros normalized', () {
      final q = parse('036/072');
      expect(q.number, '36');
      expect(q.printedTotal, 72);
      expect(q.setCode, isNull);
    });
    test('"Pikachu 25" -> name + number', () {
      final q = parse('Pikachu 25');
      expect(q.nameTerms, ['pikachu']);
      expect(q.number, '25');
    });
    test('bare name stays a name term', () {
      final q = parse('chariz ex');
      expect(q.nameTerms, ['chariz', 'ex']);
      expect(q.setCode, isNull);
    });
    test('glued code+number "BS58" parses', () {
      final q = parse('BS58');
      expect(q.setCode, 'BS');
      expect(q.number, '58');
    });
    test('ftsMatch uses prefix stars', () {
      expect(parse('Pikachu').ftsMatch, 'pikachu*');
      expect(parse('chariz ex').ftsMatch, 'chariz* ex*');
    });
  });

  group('Levenshtein + typo correction (§4)', () {
    test('gyarados typo corrected within 2 edits', () {
      expect(levenshtein('gyaradoz', 'gyarados'), 1);
      expect(TypoCorrector.correct('gyaradoz', ['gyarados', 'pikachu']),
          'gyarados');
      expect(TypoCorrector.correct('zzzzzz', ['gyarados']), isNull);
    });
  });

  group('Ranking (§3)', () {
    // Real catalog values (23,919-card DB), built inline — no seed file.
    CardModel card({
      required String id,
      required String name,
      String rarity = 'Common',
      String releaseDate = '1999-01-09',
      bool hasHolo = false,
      bool hasReverse = false,
      bool hasFirstEdition = false,
    }) =>
        CardModel(
          id: id,
          cleanName: name.toLowerCase(),
          displayName: name,
          setCode: 'BS',
          setName: 'Base Set',
          number: '4',
          normalizedNumber: '4',
          rarity: rarity,
          artist: 'Test',
          releaseDate: releaseDate,
          imagePath: '',
          hasNormal: !hasHolo,
          hasHolo: hasHolo,
          hasReverse: hasReverse,
          hasFirstEdition: hasFirstEdition,
        );

    test('"Mew" ranks Mew ex above Mewtwo substring match', () {
      final ranked = CardRanking.rank(
        [
          card(id: 'base1-10', name: 'Mewtwo', rarity: 'Rare', hasHolo: true),
          card(
              id: 'sv03.5-151',
              name: 'Mew ex',
              rarity: 'Double rare',
              releaseDate: '2023-09-22',
              hasHolo: true),
        ],
        parse('Mew'),
      );
      expect(ranked.first.id, 'sv03.5-151');
      expect(ranked.last.id, 'base1-10'); // Mewtwo last
    });

    test('exact number+name pins card first', () {
      const pikachu25 = CardModel(
        id: 'sv03.5-025',
        cleanName: 'pikachu',
        displayName: 'Pikachu',
        setCode: 'MEW',
        setName: '151',
        number: '025',
        normalizedNumber: '25',
        printedTotal: 165,
        rarity: 'Common',
        artist: 'Test',
        releaseDate: '2023-09-22',
        imagePath: '',
        hasNormal: true,
        hasReverse: true,
      );
      const pikachu58 = CardModel(
        id: 'base1-58',
        cleanName: 'pikachu',
        displayName: 'Pikachu',
        setCode: 'BS',
        setName: 'Base Set',
        number: '58',
        normalizedNumber: '58',
        printedTotal: 102,
        rarity: 'Common',
        artist: 'Test',
        releaseDate: '1999-01-09',
        imagePath: '',
        hasNormal: true,
      );
      final ranked = CardRanking.rank(
        [pikachu58, pikachu25],
        parse('Pikachu 25'),
      );
      expect(ranked.first.id, 'sv03.5-025');
    });
  });

  group('CardVariant defaults', () {
    test(
      'SIR Charizard ex defaults to Normal despite missing Normal printing',
      () {
        const card = CardModel(
          id: 'sv03.5-199',
          cleanName: 'charizard ex',
          displayName: 'Charizard ex',
          setCode: 'MEW',
          setName: '151',
          number: '199',
          normalizedNumber: '199',
          printedTotal: 165,
          rarity: 'Special illustration rare',
          artist: 'Test',
          releaseDate: '2023-09-22',
          imagePath: '',
          hasNormal: false,
          hasHolo: true,
        );
        expect(CardVariant.defaultFor(card), CardVariant.normal);
        expect(CardVariant.availableOn(card), [
          CardVariant.normal,
          CardVariant.holo,
        ]);
        expect(CardVariant.normal.normalize(card), CardVariant.normal);
      },
    );
    test('151 Pikachu reverse pill', () {
      const card = CardModel(
        id: 'sv03.5-025',
        cleanName: 'pikachu',
        displayName: 'Pikachu',
        setCode: 'MEW',
        setName: '151',
        number: '025',
        normalizedNumber: '25',
        printedTotal: 165,
        rarity: 'Common',
        artist: 'Test',
        releaseDate: '2023-09-22',
        imagePath: '',
        hasNormal: true,
        hasReverse: true,
      );
      expect(CardVariant.availableOn(card),
          containsAll([CardVariant.normal, CardVariant.reverse]));
    });
  });
}
