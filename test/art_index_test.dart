import 'dart:typed_data';

import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('layout restriction is applied before top-K selection', () {
    final query = _descriptor();
    final descriptors = [
      for (var i = 0; i < 40; i++) _descriptor(),
      _descriptor(phash: Uint8List.fromList([128, 0, 0, 0, 0, 0, 0, 0])),
    ];
    final layouts = [
      for (var i = 0; i < 40; i++) ArtLayout.standard,
      ArtLayout.vintage,
    ];
    final ids = [for (var i = 0; i < 40; i++) 'standard-$i', 'vintage-target'];
    final index = ArtIndex.fromDescriptors(ids, layouts, descriptors);

    expect(
      index.topK(query, k: 1, layout: ArtLayout.vintage).single.cardId,
      'vintage-target',
    );
    expect(index.topK(query, k: 1).single.cardId, 'standard-0');
  });

  test('bounded top-K preserves deterministic tie ordering', () {
    final index = ArtIndex.fromDescriptors(
      ['z-card', 'a-card', 'm-card'],
      [ArtLayout.standard, ArtLayout.standard, ArtLayout.standard],
      List.generate(3, (_) => _descriptor()),
    );
    final results = index.topK(_descriptor(), k: 2);

    expect(results.map((candidate) => candidate.cardId), ['a-card', 'm-card']);
  });
}

ArtDescriptor _descriptor({Uint8List? phash}) => ArtDescriptor(
  phash: phash ?? Uint8List(8),
  dhash: Uint8List(8),
  color: Uint8List(48),
);
