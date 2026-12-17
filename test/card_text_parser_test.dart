import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/scanner/card_candidate_resolver.dart';
import 'package:cardex/scanner/card_text_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  group('collector number patterns', () {
    final cases = <String, (String?, int?)>{
      '025/165': ('25', 165),
      '25 / 165': ('25', 165),
      '151/165 ★': ('151', 165),
      'SV110/SV122': ('110', 122),
      'TG05/TG30': ('5', 30),
      'GG12/GG70': ('12', 70),
      'H12/H32': ('12', 32),
      'SWSH123': ('123', null),
      'SVP 045': ('45', null),
      '001/078': ('1', 78),
      // OCR mistakes
      'O25/165': ('25', 165),
      '025/I65': ('25', 165),
      'l51/165': ('151', 165),
      '25 / I65': ('25', 165),
      'SVIIO/SVI22': ('110', 122),
      ' 025 / 165 ': ('25', 165),
      '025/ 165': ('25', 165),
      '025 /165': ('25', 165),
    };

    test('all ${cases.length} number cases parse', () {
      for (final entry in cases.entries) {
        final parsed = CardTextParser.parse(bottomText: entry.key, topText: '');
        expect(
          parsed.number,
          entry.value.$1,
          reason: 'number for "${entry.key}" -> $parsed',
        );
        expect(
          parsed.printedTotal,
          entry.value.$2,
          reason: 'total for "${entry.key}" -> $parsed',
        );
      }
    });

    test('multiline bottom text still finds the fraction', () {
      final parsed = CardTextParser.parse(
        bottomText: 'Illus. Ken Sugimori\n025/165\n©2023 Pokémon',
        topText: 'Pikachu',
      );
      expect(parsed.number, '25');
      expect(parsed.printedTotal, 165);
    });

    test('set code extracted near number', () {
      final parsed = CardTextParser.parse(
        bottomText: 'SVI 025/165',
        topText: 'Pikachu',
      );
      expect(parsed.setCode, 'SVI');
      expect(parsed.number, '25');
    });

    test('unrelated uppercase token is not treated as a set code', () {
      final parsed = CardTextParser.parse(
        bottomText: 'KEN SUGIMORI ILLUSTRATION\n025/165',
        topText: 'Pikachu',
      );
      expect(parsed.number, '25');
      expect(parsed.setCode, isNull);
    });

    test('lettered prefix becomes set code', () {
      final parsed = CardTextParser.parse(
        bottomText: 'SV110/SV122',
        topText: 'Lapras V',
      );
      expect(parsed.number, '110');
      expect(parsed.setCode, 'SV');
    });
  });

  group('name guess', () {
    test('longest letters-only line wins, stage words stripped', () {
      final parsed = CardTextParser.parse(
        bottomText: '025/165',
        topText: 'BASIC\nPikachu\n90 HP',
      );
      expect(parsed.nameGuess, 'pikachu');
    });

    test('stage 1 stripped', () {
      final parsed = CardTextParser.parse(
        bottomText: '025/165',
        topText: 'Stage 1\nCharizard ex',
      );
      expect(parsed.nameGuess, 'charizard ex');
    });
  });

  test('resolver finds Pikachu 025/165 in real catalog', () async {
    final db = await CardCatalogDatabase.instance.database;
    final parsed = CardTextParser.parse(
      bottomText: '025/165',
      topText: 'Pikachu',
    );
    final results = await CardCandidateResolver.resolveOn(db, parsed);
    expect(results, isNotEmpty);
    expect(results.length, lessThanOrEqualTo(25));
    expect(
      results.any((c) => c.displayName.toLowerCase().contains('pikachu')),
      isTrue,
    );
  });

  test('resolver with set code narrows results', () async {
    final db = await CardCatalogDatabase.instance.database;
    // SVI (sv01) has 198 cards; #025 there is Toedscool, not Pikachu.
    final parsed = const ParsedCardText(
      number: '25',
      printedTotal: 198,
      setCode: 'SVI',
      nameGuess: 'toedscool',
    );
    final results = await CardCandidateResolver.resolveOn(db, parsed);
    expect(results, isNotEmpty);
    expect(results.length, lessThanOrEqualTo(25));
    expect(results.first.expansionId.toLowerCase(), 'sv01');
    expect(results.first.id, 'sv01-025');
  });

  test('name, number and printed total outrank a spurious set code', () async {
    final db = await CardCatalogDatabase.instance.database;
    final results = await CardCandidateResolver.resolveOn(
      db,
      const ParsedCardText(
        number: '25',
        printedTotal: 198,
        setCode: 'BAD',
        nameGuess: 'toedscool',
      ),
    );

    expect(results.any((card) => card.id == 'sv01-025'), isTrue);
  });

  test('empty parse resolves to nothing', () async {
    final db = await CardCatalogDatabase.instance.database;
    final results = await CardCandidateResolver.resolveOn(
      db,
      const ParsedCardText(),
    );
    expect(results, isEmpty);
  });
}
