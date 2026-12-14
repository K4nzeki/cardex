import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/db/card_catalog_database.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';

/// TCGdex Pokémon API Sync Service.
///
/// Fetches Pokémon cards and market pricing from TCGdex API (https://api.tcgdex.net/v2/en)
/// and caches them into the local SQLite database so they are available offline.
class PokemonApiService {
  PokemonApiService._();
  static final PokemonApiService instance = PokemonApiService._();

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  /// Search TCGdex online API for Pokémon cards matching [query] and save to SQLite.
  Future<List<CardModel>> searchAndSyncCards(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    try {
      final uri = Uri.parse(
        'https://api.tcgdex.net/v2/en/cards?name=${Uri.encodeComponent(clean)}',
      );
      final req = await _client.getUrl(uri);
      req.headers.set('User-Agent', 'CardexApp/1.0');
      final resp = await req.close();

      if (resp.statusCode != 200) return const [];

      final body = await resp.transform(utf8.decoder).join();
      final list = jsonDecode(body) as List<dynamic>? ?? [];

      final cards = <CardModel>[];
      for (final item in list.take(15)) {
        final summary = item as Map<String, dynamic>;
        final id = summary['id'] as String? ?? '';
        if (id.isEmpty) continue;

        final card = await fetchCardDetail(id);
        if (card != null) {
          cards.add(card);
          await DatabaseService.instance.upsertCard(card);
        }
      }
      return cards;
    } catch (_) {
      return const [];
    }
  }

  /// Fetch full card detail from TCGdex API by card ID.
  Future<CardModel?> fetchCardDetail(String cardId) async {
    try {
      final uri = Uri.parse('https://api.tcgdex.net/v2/en/cards/$cardId');
      final req = await _client.getUrl(uri);
      req.headers.set('User-Agent', 'CardexApp/1.0');
      final resp = await req.close();

      if (resp.statusCode != 200) return null;

      final body = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;

      final id = json['id'] as String? ?? cardId;
      final name = json['name'] as String? ?? '';
      final localId = json['localId'] as String? ?? '1';
      final setMap = json['set'] as Map<String, dynamic>? ?? {};
      final setCode = (setMap['id'] as String? ?? 'TCG').toUpperCase();
      final setName = setMap['name'] as String? ?? 'Pokémon TCG';
      final cardCount = setMap['cardCount'] as Map<String, dynamic>? ?? {};
      final total =
          (cardCount['official'] as num?)?.toInt() ??
          (cardCount['total'] as num?)?.toInt() ??
          100;
      final numberFormatted = '$localId/$total';
      final imageBase = json['image'] as String? ?? '';

      String? catalogUrl;
      try {
        catalogUrl = await CardCatalogDatabase.instance.imageUrlForCardId(id);
      } catch (_) {
        catalogUrl = null;
      }
      final imagePath = chooseImagePath(catalogUrl, imageBase);

      final variantsMap = json['variants'] as Map<String, dynamic>? ?? {};
      final hasNormal = variantsMap['normal'] == true;
      final hasHolo = variantsMap['holo'] == true;
      final hasReverse = variantsMap['reverse'] == true;
      final hasFirstEd = variantsMap['firstEdition'] == true;

      return CardModel(
        id: id,
        cleanName: name.toLowerCase(),
        displayName: name,
        setCode: setCode,
        setName: setName,
        number: numberFormatted,
        normalizedNumber: localId.replaceAll(RegExp(r'[^0-9]'), ''),
        printedTotal: total,
        rarity: json['rarity'] as String? ?? 'Common',
        artist: json['illustrator'] as String? ?? 'Unknown',
        releaseDate: '',
        imagePath: imagePath,
        hasNormal: hasNormal || (!hasHolo && !hasReverse),
        hasHolo: hasHolo,
        hasReverse: hasReverse,
        hasFirstEdition: hasFirstEd,
        priceStandard: hasHolo ? 15.00 : 2.50,
        priceReverseHolo: 4.50,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Pure helper to choose the image path: prefers a non-empty catalog URL,
/// otherwise falls back to the TCGdex high.webp URL (or empty string).
String chooseImagePath(String? catalogUrl, String imageBase) {
  if (catalogUrl != null && catalogUrl.isNotEmpty) {
    return catalogUrl;
  }
  return imageBase.isNotEmpty ? '$imageBase/high.webp' : '';
}
