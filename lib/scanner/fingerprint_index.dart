import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'fingerprint.dart';

/// In-memory index of every fingerprinted catalog card (JOB 3).
///
/// Packed hashes live in four [Uint32List]s and histograms in one
/// flat [Uint8List] (64 bytes per card), so [topK] does popcounts on
/// typed arrays with zero per-card allocation. 22,888 cards → the
/// full scan is a few hundred thousand integer ops.
class FingerprintIndex {
  final List<String> ids;
  final Uint32List phashHi;
  final Uint32List phashLo;
  final Uint32List dhashHi;
  final Uint32List dhashLo;
  final Uint8List histograms; // 64 bytes per card, row-major

  FingerprintIndex._(
    this.ids,
    this.phashHi,
    this.phashLo,
    this.dhashHi,
    this.dhashLo,
    this.histograms,
  );

  int get length => ids.length;

  /// Loads all fingerprinted cards from the catalog [db].
  /// Row values are validated (64/64/128 chars); malformed rows are
  /// skipped rather than crashing the scanner.
  static Future<FingerprintIndex> load(Database db) async {
    final rows = await db.rawQuery(
      'SELECT id, phash, dhash, histogram FROM cards '
      'WHERE phash IS NOT NULL AND dhash IS NOT NULL AND histogram IS NOT NULL',
    );
    final ids = <String>[];
    final ph = <int>[];
    final pl = <int>[];
    final dh = <int>[];
    final dl = <int>[];
    final hist = <int>[];
    for (final r in rows) {
      final phash = r['phash'] as String?;
      final dhash = r['dhash'] as String?;
      final histHex = r['histogram'] as String?;
      final id = r['id'] as String?;
      if (phash == null || dhash == null || histHex == null || id == null) {
        continue;
      }
      if (phash.length != 64 || dhash.length != 64 || histHex.length != 128) {
        continue;
      }
      final fp = Fingerprint.parse(phash, dhash, histHex);
      ids.add(id);
      ph.add(fp.hashes[0]);
      pl.add(fp.hashes[1]);
      dh.add(fp.hashes[2]);
      dl.add(fp.hashes[3]);
      hist.addAll(fp.histogram64);
    }
    return FingerprintIndex._(
      ids,
      Uint32List.fromList(ph),
      Uint32List.fromList(pl),
      Uint32List.fromList(dh),
      Uint32List.fromList(dl),
      Uint8List.fromList(hist),
    );
  }

  /// Test/scan seam: build an index from parsed fingerprints.
  factory FingerprintIndex.fromFingerprints(
    List<String> ids,
    List<Fingerprint> fps,
  ) {
    final n = ids.length;
    final ph = Uint32List(n);
    final pl = Uint32List(n);
    final dh = Uint32List(n);
    final dl = Uint32List(n);
    final hist = Uint8List(n * 64);
    for (var i = 0; i < n; i++) {
      ph[i] = fps[i].hashes[0];
      pl[i] = fps[i].hashes[1];
      dh[i] = fps[i].hashes[2];
      dl[i] = fps[i].hashes[3];
      hist.setRange(i * 64, i * 64 + 64, fps[i].histogram64);
    }
    return FingerprintIndex._(ids, ph, pl, dh, dl, hist);
  }

  static int _popcount32(int v) {
    var x = v & 0xFFFFFFFF;
    x = x - ((x >> 1) & 0x55555555);
    x = (x & 0x33333333) + ((x >> 2) & 0x33333333);
    x = (x + (x >> 4)) & 0x0F0F0F0F;
    x = x + (x >> 8);
    x = x + (x >> 16);
    return x & 0x3F;
  }

  /// Top-[k] nearest cards to [q] by `hamming(phash)+hamming(dhash)`
  /// (0..128), tie-broken by histogram L1 distance. Sorted ascending
  /// (best first). No allocation per card: keeps a small fixed-size
  /// worst-first candidate list of at most [k] entries.
  List<(int index, int score)> topK(Fingerprint q, {int k = 10}) {
    if (length == 0 || k <= 0) return const [];
    final qPh = q.hashes[0];
    final qPl = q.hashes[1];
    final qDh = q.hashes[2];
    final qDl = q.hashes[3];
    final qHist = q.histogram64;

    // Bounded candidate list kept sorted ascending by (score, histDist).
    final bestIndex = <int>[];
    final bestScore = <int>[];
    final bestHist = <int>[];

    for (var i = 0; i < length; i++) {
      final score =
          _popcount32(phashHi[i] ^ qPh) +
          _popcount32(phashLo[i] ^ qPl) +
          _popcount32(dhashHi[i] ^ qDh) +
          _popcount32(dhashLo[i] ^ qDl);

      // Cheap reject: worse than current k-th best on score alone.
      if (bestScore.length == k && score > bestScore.last) continue;

      var histSum = 0;
      final base = i * 64;
      for (var b = 0; b < 64; b++) {
        histSum += (histograms[base + b] - qHist[b]).abs();
      }

      // Insertion position (list stays <= k, so linear scan is fine).
      var pos = bestScore.length;
      for (var j = 0; j < bestScore.length; j++) {
        if (score < bestScore[j] ||
            (score == bestScore[j] && histSum < bestHist[j])) {
          pos = j;
          break;
        }
      }
      if (pos >= k) continue;
      bestIndex.insert(pos, i);
      bestScore.insert(pos, score);
      bestHist.insert(pos, histSum);
      if (bestIndex.length > k) {
        bestIndex.removeLast();
        bestScore.removeLast();
        bestHist.removeLast();
      }
    }
    return [
      for (var j = 0; j < bestIndex.length; j++) (bestIndex[j], bestScore[j]),
    ];
  }

  /// Fingerprint distance fields for [index] (for recognizer margins).
  Fingerprint fingerprintAt(int index) {
    final base = index * 64;
    return Fingerprint([
      phashHi[index],
      phashLo[index],
      dhashHi[index],
      dhashLo[index],
    ], histograms.sublist(base, base + 64));
  }

  /// Hamming distance (phash+dhash) between two index entries.
  int distanceBetween(int a, int b) =>
      _popcount32(phashHi[a] ^ phashHi[b]) +
      _popcount32(phashLo[a] ^ phashLo[b]) +
      _popcount32(dhashHi[a] ^ dhashHi[b]) +
      _popcount32(dhashLo[a] ^ dhashLo[b]);

  /// Histogram L1 distance (0..1) between two index entries.
  double histogramDistanceBetween(int a, int b) {
    var sum = 0;
    final baseA = a * 64;
    final baseB = b * 64;
    for (var i = 0; i < 64; i++) {
      sum += (histograms[baseA + i] - histograms[baseB + i]).abs();
    }
    return sum / (64 * 255);
  }
}
