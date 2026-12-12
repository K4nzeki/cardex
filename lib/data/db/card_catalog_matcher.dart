import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../features/scanner/card_recognition.dart';
import 'card_catalog_database.dart';

class CardCatalogMatch {
  final Map<String, dynamic> card;
  final double confidence;
  final double visualSimilarity;

  const CardCatalogMatch({
    required this.card,
    required this.confidence,
    required this.visualSimilarity,
  });

  String get id => card['id'] as String;
  String get name => card['name'] as String;
  String get localId => card['localId'] as String;
  String get setName => card['set']?['name'] as String? ?? '';

  factory CardCatalogMatch.fromMap(Map<String, Object?> map) =>
      CardCatalogMatch(
        card: Map<String, dynamic>.from(map['card']! as Map),
        confidence: (map['confidence']! as num).toDouble(),
        visualSimilarity: (map['visualSimilarity']! as num).toDouble(),
      );
}

class CardCatalogMatcher {
  const CardCatalogMatcher();

  Future<List<CardCatalogMatch>> search({
    String? name,
    String? localId,
    CardFingerprint? visual,
    int limit = 10,
  }) async {
    final nameKey = _nameIndexKey(name ?? '');
    final numberKey = _numberIndexKey(localId ?? '');
    final grams = _trigrams(nameKey);
    final database = await CardCatalogDatabase.database;
    final rows = await _candidateRows(
      database,
      nameKey,
      numberKey,
      grams,
      visual != null,
    );
    if (rows.isEmpty) return const [];

    final ranked =
        await compute<Map<String, Object?>, List<Map<String, Object?>>>(
          rankCatalogRows,
          {
            'rows': rows,
            'name': name ?? '',
            'number': localId ?? '',
            'visual': visual?.toMap(),
            'limit': limit,
          },
        );
    return ranked.map(CardCatalogMatch.fromMap).toList(growable: false);
  }

  Future<List<Map<String, Object?>>> _candidateRows(
    Database database,
    String nameKey,
    String numberKey,
    List<String> grams,
    bool hasVisual,
  ) async {
    final clauses = <String>[];
    final arguments = <Object?>[];
    if (nameKey.isNotEmpty) {
      clauses.add('c.name_key = ?');
      arguments.add(nameKey);
      if (grams.isEmpty) {
        clauses.add('c.name_key LIKE ?');
        arguments.add('$nameKey%');
      }
    }
    if (numberKey.isNotEmpty) {
      clauses.add('c.local_id_key = ?');
      arguments.add(numberKey);
      final stripped = numberKey.replaceFirst(RegExp(r'^[a-z]+'), '');
      if (stripped.isNotEmpty && stripped != numberKey) {
        clauses.add('c.local_id_key = ?');
        arguments.add(stripped);
      }
    }
    if (grams.isNotEmpty) {
      final placeholders = List.filled(grams.length, '?').join(',');
      clauses.add(
        'c.id IN (SELECT card_id FROM card_ngrams WHERE gram IN ($placeholders) '
        'GROUP BY card_id ORDER BY count(*) DESC LIMIT 120)',
      );
      arguments.addAll(grams);
    }

    if (clauses.isEmpty && hasVisual) {
      final rows = await database.query('cards', where: 'phash IS NOT NULL');
      return rows
          .map((row) => Map<String, Object?>.from(row))
          .toList(growable: false);
    }
    if (clauses.isEmpty) return const [];

    final orderArgs = <Object?>[
      if (nameKey.isNotEmpty) nameKey,
      if (numberKey.isNotEmpty) numberKey,
    ];
    final order = [
      if (nameKey.isNotEmpty) 'c.name_key = ? DESC',
      if (numberKey.isNotEmpty) 'c.local_id_key = ? DESC',
    ].join(', ');
    final result = await database.rawQuery(
      'SELECT c.* FROM cards c WHERE ${clauses.join(' OR ')}${order.isNotEmpty ? ' ORDER BY $order' : ''} LIMIT 160',
      [...arguments, ...orderArgs],
    );
    if (result.isNotEmpty || (nameKey.isEmpty && !hasVisual)) {
      return result
          .map((row) => Map<String, Object?>.from(row))
          .toList(growable: false);
    }
    final allRows = await database.query(
      'cards',
      where: hasVisual ? 'phash IS NOT NULL' : null,
    );
    return allRows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }
}

List<Map<String, Object?>> rankCatalogRows(Map<String, Object?> input) {
  final rows = input['rows']! as List;
  final scannedName = _canonicalName(input['name']! as String);
  final scannedNumber = _numberIndexKey(input['number']! as String);
  final visual = input['visual'] as Map<String, Object?>?;
  final fingerprint = visual == null ? null : CardFingerprint.fromMap(visual);
  final limit = input['limit']! as int;
  final ranked = <Map<String, Object?>>[];

  for (final rawRow in rows) {
    final row = Map<String, Object?>.from(rawRow as Map);
    final cardName = row['name']! as String;
    final candidateName = _canonicalName(cardName);
    final nameSimilarity = scannedName.isEmpty
        ? 0.0
        : 1 -
              (_editDistance(scannedName, candidateName) /
                  (scannedName.length > candidateName.length
                          ? scannedName.length
                          : candidateName.length)
                      .clamp(1, 100));
    final candidateNumber = _numberIndexKey(row['local_id']! as String);
    final numberSimilarity = scannedNumber.isEmpty
        ? 0.0
        : _numbersMatch(candidateNumber, scannedNumber)
        ? 1.0
        : 0.0;

    var visualSimilarity = 0.0;
    final phash = row['phash'];
    final dhash = row['dhash'];
    final histogram = row['histogram'];
    if (fingerprint != null &&
        phash is Uint8List &&
        dhash is Uint8List &&
        histogram is Uint8List) {
      visualSimilarity =
          1 -
          visualDistance(
            fingerprint,
            CardFingerprint(phash: phash, dhash: dhash, histogram: histogram),
          );
    }

    final hasVisual = fingerprint != null;
    final hasName = scannedName.isNotEmpty;
    final hasNumber = scannedNumber.isNotEmpty;
    final confidence = !hasName
        ? visualSimilarity
        : hasNumber && hasVisual
        ? 0.42 * nameSimilarity +
              0.28 * numberSimilarity +
              0.30 * visualSimilarity
        : hasNumber
        ? 0.6 * nameSimilarity + 0.4 * numberSimilarity
        : hasVisual
        ? 0.7 * nameSimilarity + 0.3 * visualSimilarity
        : nameSimilarity;

    ranked.add({
      'card': {
        'id': row['id'],
        'catalogLocal': true,
        'name': cardName,
        'localId': row['local_id'],
        'image': row['image_url'],
        'rarity': row['rarity'],
        'variants': row['variants'],
        'set': {'name': row['set_name']},
      },
      'confidence': confidence.clamp(0.0, 1.0).toDouble(),
      'visualSimilarity': visualSimilarity,
    });
  }

  ranked.sort(
    (left, right) => (right['confidence']! as double).compareTo(
      left['confidence']! as double,
    ),
  );
  return ranked.take(limit).toList(growable: false);
}

String _nameIndexKey(String value) => _canonicalName(value);

String _canonicalName(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-zA-ZÀ-ÿ0-9]'), '')
    .replaceAll('0', 'o')
    .replaceAll('1', 'i');

String _numberIndexKey(String value) {
  if (value.isEmpty) return '';
  final left = value
      .toUpperCase()
      .split('/')
      .first
      .replaceAll(RegExp(r'[\s-]'), '');
  final match = RegExp(r'^([A-Z]*)0*([0-9]+[A-Z]?)$').firstMatch(left);
  return match == null
      ? left.toLowerCase()
      : '${match.group(1)}${match.group(2)}'.toLowerCase();
}

bool _numbersMatch(String left, String right) {
  if (left == right) return true;
  final leftPrefix = RegExp(r'^[a-z]*').stringMatch(left) ?? '';
  final rightPrefix = RegExp(r'^[a-z]*').stringMatch(right) ?? '';
  return (leftPrefix.isEmpty || rightPrefix.isEmpty) &&
      left.substring(leftPrefix.length) == right.substring(rightPrefix.length);
}

List<String> _trigrams(String value) {
  if (value.length < 3) return const [];
  return {
    for (var index = 0; index <= value.length - 3; index++)
      value.substring(index, index + 3),
  }.toList();
}

int _editDistance(String left, String right) {
  var previous = List<int>.generate(right.length + 1, (index) => index);
  for (var i = 1; i <= left.length; i++) {
    final current = List<int>.filled(right.length + 1, 0)..[0] = i;
    for (var j = 1; j <= right.length; j++) {
      final substitution =
          previous[j - 1] + (left[i - 1] == right[j - 1] ? 0 : 1);
      current[j] = [
        current[j - 1] + 1,
        previous[j] + 1,
        substitution,
      ].reduce((a, b) => a < b ? a : b);
    }
    previous = current;
  }
  return previous[right.length];
}
