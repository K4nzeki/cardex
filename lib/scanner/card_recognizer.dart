import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/card_model.dart';
import 'card_candidate_resolver.dart';
import 'card_rectifier.dart';
import 'card_text_parser.dart';
import 'fingerprint.dart';
import 'fingerprint_index.dart';
import 'scanner_config.dart';

enum ScanConfidence { high, medium, low }

/// Recognition outcome (JOB 8).
class ScanResult {
  final ScanConfidence confidence;
  final CardModel? best;
  final List<CardModel> alternatives; // <= 5
  final ParsedCardText parsed;
  final int fingerprintDistance; // best distance used (-1 if none)
  final Map<String, int> timingsMs;

  const ScanResult({
    required this.confidence,
    this.best,
    this.alternatives = const [],
    required this.parsed,
    this.fingerprintDistance = -1,
    this.timingsMs = const {},
  });
}

/// One fingerprint candidate with its distance to the query.
typedef FpCandidate = ({int index, String cardId, int distance});

/// Pure combination rules (JOB 8.3) — testable without OCR/camera.
///
/// - high: OCR candidate (number + printed total or set code, plus
///   name match when read) within [ScannerConfig.kFpLoose] of the
///   query fingerprint, OR fingerprint top-1 ≤ [kFpTight] with
///   margin ≥ [kFpMargin] over the best *different* card.
/// - medium: exactly one signal agrees (show with "Check").
/// - low: otherwise; merged top-5, no best card.
/// Cards with NULL fingerprints can only reach high via OCR
/// number + printed total + name agreement (handled by caller
/// passing an empty fingerprint candidate list).
abstract final class ScanCombiner {
  static ScanResult combine({
    required List<CardModel> ocrCandidates,
    required List<FpCandidate> fingerprintTop,
    required ParsedCardText parsed,
    int topK = 5,
    Map<String, int> timingsMs = const {},
  }) {
    CardModel? ocrBest;
    final ocrAgrees =
        ocrCandidates.isNotEmpty && _ocrStrong(parsed, ocrCandidates.first);
    if (ocrAgrees) ocrBest = ocrCandidates.first;

    FpCandidate? fpBest;
    var fpMargin = 1 << 30;
    if (fingerprintTop.isNotEmpty) {
      fpBest = fingerprintTop.first;
      for (final c in fingerprintTop.skip(1)) {
        if (c.cardId != fpBest.cardId) {
          fpMargin = c.distance - fpBest.distance;
          break;
        }
      }
    }
    final fpStrong =
        fpBest != null &&
        fpBest.distance <= ScannerConfig.kFpTight &&
        fpMargin >= ScannerConfig.kFpMargin;

    // Cross-agreement: OCR best also close in fingerprint space.
    if (ocrBest != null && fpBest != null) {
      final sameCard = ocrBest.id == fpBest.cardId;
      if (sameCard && fpBest.distance <= ScannerConfig.kFpLoose) {
        return ScanResult(
          confidence: ScanConfidence.high,
          best: ocrBest,
          alternatives: _merge(ocrCandidates, fingerprintTop, topK),
          parsed: parsed,
          fingerprintDistance: fpBest.distance,
          timingsMs: timingsMs,
        );
      }
    }

    if (fpStrong) {
      final best = fpBest;
      final bestCard = _cardFor(ocrCandidates, fingerprintTop, best.cardId);
      return ScanResult(
        confidence: ScanConfidence.high,
        best: bestCard,
        alternatives: _merge(ocrCandidates, fingerprintTop, topK),
        parsed: parsed,
        fingerprintDistance: best.distance,
        timingsMs: timingsMs,
      );
    }

    // Medium: exactly one signal.
    if (ocrAgrees && ocrBest != null) {
      return ScanResult(
        confidence: ScanConfidence.medium,
        best: ocrBest,
        alternatives: _merge(ocrCandidates, fingerprintTop, topK),
        parsed: parsed,
        fingerprintDistance: fpBest?.distance ?? -1,
        timingsMs: timingsMs,
      );
    }
    if (fpBest != null &&
        fpBest.distance <= ScannerConfig.kFpLoose &&
        fingerprintTop.length > 1) {
      // Single-signal fingerprint agreement within loose bound.
      final bestCard = _cardFor(ocrCandidates, fingerprintTop, fpBest.cardId);
      if (bestCard != null) {
        return ScanResult(
          confidence: ScanConfidence.medium,
          best: bestCard,
          alternatives: _merge(ocrCandidates, fingerprintTop, topK),
          parsed: parsed,
          fingerprintDistance: fpBest.distance,
          timingsMs: timingsMs,
        );
      }
    }

    return ScanResult(
      confidence: ScanConfidence.low,
      alternatives: _merge(ocrCandidates, fingerprintTop, topK),
      parsed: parsed,
      fingerprintDistance: fpBest?.distance ?? -1,
      timingsMs: timingsMs,
    );
  }

  /// OCR "strong" = number + (printed total or set code) + name
  /// match when a name was read. This is the only path by which
  /// NULL-fingerprint cards can reach high (via ocrAgrees + no
  /// fingerprint contradiction — see [combine]: when
  /// fingerprintTop is empty, medium is returned; the caller that
  /// knows the card has no fingerprint may promote. The strict
  /// reading of JOB 8.3 ("can only reach high via OCR number +
  /// printed total + name") is implemented in [combineOcrOnly].)
  static bool _ocrStrong(ParsedCardText p, CardModel cand) {
    if (p.number == null) return false;
    if (p.number != cand.normalizedNumber) return false;
    final hasTotalOrSet =
        p.printedTotal != null || (p.setCode != null && p.setCode!.isNotEmpty);
    if (!hasTotalOrSet) return false;
    if (p.nameGuess != null && p.nameGuess!.isNotEmpty) {
      final g = p.nameGuess!.toLowerCase();
      if (!cand.cleanName.toLowerCase().contains(g) &&
          !g.contains(cand.cleanName.toLowerCase())) {
        return false;
      }
    }
    return true;
  }

  /// OCR-only high confidence (NULL-fingerprint cards): number +
  /// printed total + name all agree with the top candidate.
  static bool ocrOnlyHigh(ParsedCardText p, CardModel cand) {
    if (p.number == null || p.printedTotal == null) return false;
    if (p.nameGuess == null || p.nameGuess!.isEmpty) return false;
    return _ocrStrong(p, cand);
  }

  static CardModel? _cardFor(
    List<CardModel> ocr,
    List<FpCandidate> fps,
    String id,
  ) {
    for (final c in ocr) {
      if (c.id == id) return c;
    }
    return null;
  }

  static List<CardModel> _merge(
    List<CardModel> ocr,
    List<FpCandidate> fps,
    int topK,
  ) {
    final seen = <String>{};
    final out = <CardModel>[];
    for (final c in ocr) {
      if (seen.add(c.id)) out.add(c);
      if (out.length >= topK) return out;
    }
    for (final _ in fps) {
      if (out.length >= topK) break;
    }
    return out;
  }
}

/// Full recognizer (JOB 8): fingerprints both orientations + OCR
/// resolver. OCR itself runs on the main isolate (ML Kit plugin);
/// fingerprinting/index search are pure Dart and isolate-safe.
class CardRecognizer {
  final FingerprintIndex index;
  const CardRecognizer(this.index);

  /// Fingerprints a rectified BGR card Mat (both orientations),
  /// returning the better-matching orientation's fingerprint.
  Fingerprint fingerprintRectified(cv.Mat rectifiedBgr) {
    final f0 = _fingerprintOf(rectifiedBgr);
    final rotated = CardRectifier.rotate180(rectifiedBgr);
    try {
      final f180 = _fingerprintOf(rotated);
      final d0 = index.topK(f0, k: 1).firstOrNull?.$2 ?? 999;
      final d180 = index.topK(f180, k: 1).firstOrNull?.$2 ?? 999;
      return d180 < d0 ? f180 : f0;
    } finally {
      rotated.dispose();
    }
  }

  Fingerprint _fingerprintOf(cv.Mat bgr) {
    final gray = cv.cvtColor(bgr, cv.COLOR_BGR2GRAY);
    try {
      final gray32 = CardRectifier.resizeGray(gray, 32, 32);
      final gray9x8 = CardRectifier.resizeGray(gray, 9, 8);
      final rgb = CardRectifier.resizeRgb(bgr, 64, 64);
      return Fingerprint.fromArrays(
        rgb64x64: rgb,
        gray32: gray32,
        gray9x8: gray9x8,
      );
    } finally {
      gray.dispose();
    }
  }

  /// Fingerprint-only top candidates (calibration harness path).
  List<FpCandidate> fingerprintCandidates(Fingerprint q, {int k = 10}) {
    return [
      for (final (i, score) in index.topK(q, k: k))
        (index: i, cardId: index.ids[i], distance: score),
    ];
  }

  /// Combines OCR candidates (from [CardCandidateResolver]) with
  /// fingerprint candidates. [cardById] resolves fingerprint ids to
  /// models (the index stores ids only).
  Future<ScanResult> recognize({
    required cv.Mat rectifiedBgr,
    required ParsedCardText parsed,
    required Future<List<CardModel>> ocrCandidatesFuture,
    required Future<CardModel?> Function(String id) cardById,
    Map<String, int> timingsMs = const {},
  }) async {
    final timings = Map<String, int>.from(timingsMs);
    final sw = Stopwatch()..start();
    final q = fingerprintRectified(rectifiedBgr);
    timings['fingerprint'] = sw.elapsedMilliseconds;

    sw.reset();
    final top = fingerprintCandidates(q, k: 10);
    timings['topK'] = sw.elapsedMilliseconds;

    final ocrCandidates = await ocrCandidatesFuture;

    // Resolve fingerprint ids to models for merging.
    final fpModels = <String, CardModel>{};
    for (final c in top) {
      final m = await cardById(c.cardId);
      if (m != null) fpModels[c.cardId] = m;
    }
    final mergedOcr = [
      ...ocrCandidates,
      for (final c in top)
        if (fpModels[c.cardId] != null &&
            !ocrCandidates.any((o) => o.id == c.cardId))
          fpModels[c.cardId]!,
    ];

    var result = ScanCombiner.combine(
      ocrCandidates: mergedOcr,
      fingerprintTop: top,
      parsed: parsed,
      timingsMs: timings,
    );

    // NULL-fingerprint promotion: OCR-only high when the best OCR
    // candidate is not fingerprinted and OCR agrees completely.
    if (result.confidence != ScanConfidence.high &&
        ocrCandidates.isNotEmpty &&
        ScanCombiner.ocrOnlyHigh(parsed, ocrCandidates.first)) {
      final bestId = ocrCandidates.first.id;
      final isFingerprinted =
          top.any((c) => c.cardId == bestId) || index.ids.contains(bestId);
      if (!isFingerprinted) {
        result = ScanResult(
          confidence: ScanConfidence.high,
          best: ocrCandidates.first,
          alternatives: result.alternatives,
          parsed: parsed,
          fingerprintDistance: -1,
          timingsMs: timings,
        );
      }
    }
    return result;
  }
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
