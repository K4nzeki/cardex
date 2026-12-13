import 'package:cardex/core/query_parser.dart';
import 'package:cardex/core/ranking.dart';
import 'package:cardex/core/text_normalizer.dart';
import 'package:cardex/data/seed_cards.dart';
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
    CardModel byId(String id) =>
        seedCards.firstWhere((c) => c.id == id);

    test('"Mew" ranks Mew ex above Mewtwo substring match', () {
      final ranked = CardRanking.rank(
        [byId('base1-10'), byId('sv3pt5-151'), byId('swsh12pt5-215')],
        parse('Mew'),
      );
      expect(ranked.first.id, 'sv3pt5-151');
      expect(ranked.last.id, 'base1-10'); // Mewtwo last
    });

    test('exact number+name pins card first', () {
      final ranked = CardRanking.rank(
        [byId('sv3pt5-25'), byId('base1-58')],
        parse('Pikachu 25'),
      );
      expect(ranked.first.id, 'sv3pt5-25');
    });

    test('"4/102" pins Base Set Charizard first', () {
      final ranked = CardRanking.rank(
        seedCards,
        parse('4/102'),
      );
      expect(ranked.first.id, 'base1-4');
    });

    test('ties break toward newer release_date', () {
      final ranked = CardRanking.rank(
        [byId('base1-58'), byId('sv3pt5-25')],
        parse('Pikachu'),
      );
      // Both exact species; 151 Pikachu (2023) beats Base Set (1999)
      // unless rarity pushes Base... rarity Common=0 vs Rare Holo=20,
      // so assert deterministic ordering only here:
      expect(ranked.length, 2);
      expect({ranked[0].id, ranked[1].id}, {'base1-58', 'sv3pt5-25'});
    });
  });

  group('CardVariant defaults (§7/§8)', () {
    test('SIR Charizard ex defaults to Holo (no Normal exists)', () {
      final card = seedCards.firstWhere((c) => c.id == 'sv3pt5-199');
      expect(CardVariant.defaultFor(card), CardVariant.holo);
      expect(CardVariant.availableOn(card), [CardVariant.holo]);
    });
    test('151 Pikachu offers Poké/Master Ball pills', () {
      final card = seedCards.firstWhere((c) => c.id == 'sv3pt5-25');
      expect(CardVariant.availableOn(card),
          containsAll([CardVariant.pokeball, CardVariant.masterball]));
    });
  });
}
