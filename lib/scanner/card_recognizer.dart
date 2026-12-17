import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/card_model.dart';
import 'art_cropper.dart';
import 'art_descriptor.dart';
import 'art_index.dart';
import 'art_matcher.dart';
import 'card_candidate_resolver.dart';
import 'card_rectifier.dart';
import 'card_text_parser.dart';
import 'fingerprint.dart';
import 'fingerprint_index.dart';
import 'scanner_config.dart';

enum ScanConfidence { high, medium, low }

class ArtRecognitionResult {
  final ScanResult result;
  final ArtDecision decision;
  final List<ArtCandidate> candidates;
  final int orientation;
  final double similarity0;
  final double similarity180;
  final ArtDescriptor? descriptor;
  final bool ocrRan;
  final ParsedCardText? parsed;

  const ArtRecognitionResult({
    required this.result,
    required this.decision,
    required this.candidates,
    required this.orientation,
    required this.similarity0,
    required this.similarity180,
    this.descriptor,
    this.ocrRan = false,
    this.parsed,
  });

  double? get topSimilarity =>
      candidates.isEmpty ? null : candidates.first.similarity;
}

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
    List<CardModel> fingerprintCards = const [],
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
          alternatives: _merge(
            ocrCandidates,
            fingerprintCards,
            fingerprintTop,
            topK,
          ),
          parsed: parsed,
          fingerprintDistance: fpBest.distance,
          timingsMs: timingsMs,
        );
      }
    }

    if (fpStrong) {
      final best = fpBest;
      final bestCard = _cardFor(
        ocrCandidates,
        fingerprintCards,
        fingerprintTop,
        best.cardId,
      );
      return ScanResult(
        confidence: ScanConfidence.high,
        best: bestCard,
        alternatives: _merge(
          ocrCandidates,
          fingerprintCards,
          fingerprintTop,
          topK,
        ),
        parsed: parsed,
        fingerprintDistance: best.distance,
        timingsMs: timingsMs,
      );
    }

    // Medium: OCR can only support a candidate already present in the
    // fingerprint/art top-K. It never pre-selects a single answer.
    if (ocrAgrees &&
        ocrBest != null &&
        fingerprintTop.any((c) => c.cardId == ocrBest!.id)) {
      return ScanResult(
        confidence: ScanConfidence.medium,
        best: null,
        alternatives: _merge(
          ocrCandidates,
          fingerprintCards,
          fingerprintTop,
          topK,
        ),
        parsed: parsed,
        fingerprintDistance: fpBest?.distance ?? -1,
        timingsMs: timingsMs,
      );
    }
    return ScanResult(
      confidence: ScanConfidence.low,
      alternatives: _merge(
        ocrCandidates,
        fingerprintCards,
        fingerprintTop,
        topK,
      ),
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
    if (p.printedTotal == null ||
        cand.printedTotal == null ||
        p.printedTotal != cand.printedTotal) {
      return false;
    }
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

  static bool ocrMatchesCandidate(ParsedCardText p, CardModel cand) =>
      _ocrStrong(p, cand);

  /// Returns a high-confidence result when exactly one OCR candidate
  /// matches number, printed total, and name (when read). This is a
  /// deterministic catalog lookup, so it may resolve a card even when
  /// the legacy whole-card fingerprint is weak.
  static ScanResult? exactOcrResult({
    required ParsedCardText parsed,
    required List<CardModel> ocrCandidates,
    required List<CardModel> fingerprintCards,
    List<FpCandidate> fingerprintTop = const [],
    Map<String, int> timingsMs = const {},
  }) {
    if (parsed.number == null ||
        parsed.printedTotal == null ||
        parsed.nameGuess == null ||
        parsed.nameGuess!.isEmpty) {
      return null;
    }
    final exact = [
      for (final card in ocrCandidates)
        if (ocrOnlyHigh(parsed, card)) card,
    ];
    if (exact.length != 1) return null;
    final best = exact.single;
    final distance = fingerprintTop
        .where((candidate) => candidate.cardId == best.id)
        .map((candidate) => candidate.distance)
        .firstOrNull;
    if (distance != null && distance > ScannerConfig.kFpExactOcrContradiction) {
      return null;
    }
    return ScanResult(
      confidence: ScanConfidence.high,
      best: best,
      alternatives: _merge(ocrCandidates, fingerprintCards, const [], 5),
      parsed: parsed,
      fingerprintDistance: distance ?? -1,
      timingsMs: timingsMs,
    );
  }

  /// Partial-OCR score for [cand]: name/number/set/HP agreement.
  /// Tolerates a misread printed total (e.g. `11/198` read as `11/22`)
  /// when name and number agree, or name and set agree.
  static int ocrScore(ParsedCardText p, CardModel cand) {
    var score = 0;
    final nameHit =
        p.nameGuess != null &&
        p.nameGuess!.isNotEmpty &&
        (cand.cleanName.toLowerCase().contains(p.nameGuess!.toLowerCase()) ||
            p.nameGuess!.toLowerCase().contains(cand.cleanName.toLowerCase()));
    final numberHit = p.number != null && p.number == cand.normalizedNumber;
    final setHit =
        (p.printedTotal != null &&
            cand.printedTotal != null &&
            p.printedTotal == cand.printedTotal) ||
        (p.setCode != null &&
            p.setCode!.isNotEmpty &&
            cand.setCode.toLowerCase() == p.setCode!.toLowerCase());
    final hpHit = p.hp != null && cand.hp != null && p.hp == cand.hp;
    if (nameHit && numberHit) score += ScannerConfig.kOcrBoostNameNumber;
    if (nameHit && setHit) score += ScannerConfig.kOcrBoostNameSet;
    if (numberHit && setHit) score += ScannerConfig.kOcrBoostNumberSet;
    if (hpHit) score += ScannerConfig.kOcrBoostHp;
    return score;
  }

  /// High-confidence partial-OCR result: unique best scorer at/above
  /// [ScannerConfig.kOcrBoostThreshold] with no strong fingerprint
  /// contradiction. Returns null otherwise (caller keeps list/low).
  static ScanResult? partialOcrResult({
    required ParsedCardText parsed,
    required List<CardModel> ocrCandidates,
    required List<CardModel> fingerprintCards,
    List<FpCandidate> fingerprintTop = const [],
    Map<String, int> timingsMs = const {},
  }) {
    if (ocrCandidates.isEmpty) return null;
    CardModel? bestCard;
    var bestScore = 0;
    var tied = false;
    for (final card in ocrCandidates) {
      final score = ocrScore(parsed, card);
      if (score > bestScore) {
        bestScore = score;
        bestCard = card;
        tied = false;
      } else if (score == bestScore && score > 0) {
        tied = true;
      }
    }
    if (bestCard == null ||
        tied ||
        bestScore < ScannerConfig.kOcrBoostThreshold) {
      return null;
    }
    final distance = fingerprintTop
        .where((c) => c.cardId == bestCard!.id)
        .map((c) => c.distance)
        .firstOrNull;
    if (distance != null && distance > ScannerConfig.kFpExactOcrContradiction) {
      return null;
    }
    return ScanResult(
      confidence: ScanConfidence.high,
      best: bestCard,
      alternatives: _merge(ocrCandidates, fingerprintCards, const [], 5),
      parsed: parsed,
      fingerprintDistance: distance ?? -1,
      timingsMs: timingsMs,
    );
  }

  static CardModel? _cardFor(
    List<CardModel> ocr,
    List<CardModel> fingerprintCards,
    List<FpCandidate> fps,
    String id,
  ) {
    for (final c in ocr) {
      if (c.id == id) return c;
    }
    for (final c in fingerprintCards) {
      if (c.id == id) return c;
    }
    return null;
  }

  static List<CardModel> _merge(
    List<CardModel> ocr,
    List<CardModel> fingerprintCards,
    List<FpCandidate> fps,
    int topK,
  ) {
    final seen = <String>{};
    final out = <CardModel>[];
    for (final c in fingerprintCards) {
      if (seen.add(c.id)) out.add(c);
      if (out.length >= topK) return out;
    }
    for (final c in ocr) {
      if (seen.add(c.id)) out.add(c);
      if (out.length >= topK) return out;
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
    final fingerprintCards = [
      for (final c in top)
        if (fpModels[c.cardId] != null) fpModels[c.cardId]!,
    ];
    var result = ScanCombiner.combine(
      ocrCandidates: ocrCandidates,
      fingerprintTop: top,
      fingerprintCards: fingerprintCards,
      parsed: parsed,
      timingsMs: timings,
    );

    if (result.confidence != ScanConfidence.high) {
      final exact = ScanCombiner.exactOcrResult(
        parsed: parsed,
        ocrCandidates: ocrCandidates,
        fingerprintCards: fingerprintCards,
        fingerprintTop: top,
        timingsMs: timings,
      );
      if (exact != null) {
        result = exact;
      } else {
        final partial = ScanCombiner.partialOcrResult(
          parsed: parsed,
          ocrCandidates: ocrCandidates,
          fingerprintCards: fingerprintCards,
          fingerprintTop: top,
          timingsMs: timings,
        );
        if (partial != null) result = partial;
      }
    }
    return result;
  }

  Future<ArtRecognitionResult> recognizeArtwork({
    required cv.Mat rectifiedBgr,
    required cv.Mat legacyRectifiedBgr,
    required ArtIndex artIndex,
    required Future<List<CardModel>> Function(Iterable<String> ids) cardsByIds,
    required Future<ParsedCardText> Function() ocr,
    required Future<List<CardModel>> Function(ParsedCardText parsed) resolveOcr,
    Future<cv.Mat> Function()? legacyRectifiedBgrProvider,
    List<ArtDescriptor>? descriptors0,
    Future<List<ArtDescriptor>> Function()? descriptors180,
    Map<String, int> timingsMs = const {},
  }) async {
    final timings = Map<String, int>.from(timingsMs);
    if (!artIndex.isAvailable) {
      final fallback = await _legacyFallbackUsingProvider(
        legacyRectifiedBgr,
        legacyRectifiedBgrProvider,
        ocr,
        resolveOcr,
        cardsByIds,
        timings,
      );
      return ArtRecognitionResult(
        result: fallback,
        decision: ArtDecision.fallback,
        candidates: const [],
        orientation: 0,
        similarity0: 0,
        similarity180: 0,
      );
    }

    final sw = Stopwatch()..start();
    final candidates0 = descriptors0 == null
        ? await _artCandidates(rectifiedBgr, artIndex)
        : _artCandidatesFromDescriptors(descriptors0, artIndex);
    timings['art0'] = sw.elapsedMilliseconds;
    final uprightEvaluation = ArtMatcher.evaluate(
      candidates0: candidates0,
      candidates180: const [],
    );
    List<ArtCandidate> candidates180 = const [];
    if (uprightEvaluation.decision != ArtDecision.high) {
      sw.reset();
      if (descriptors180 != null) {
        candidates180 = _artCandidatesFromDescriptors(
          await descriptors180(),
          artIndex,
        );
      } else {
        final rotated = CardRectifier.rotate180(rectifiedBgr);
        try {
          candidates180 = await _artCandidates(rotated, artIndex);
        } finally {
          rotated.dispose();
        }
      }
      timings['art180'] = sw.elapsedMilliseconds;
    }

    final evaluation = ArtMatcher.evaluate(
      candidates0: candidates0,
      candidates180: candidates180,
    );
    final candidates = evaluation.candidates;
    final orientation = evaluation.orientation;
    final similarity0 = evaluation.similarity0;
    final similarity180 = evaluation.similarity180;
    final best = candidates.firstOrNull;
    if (best == null) {
      return ArtRecognitionResult(
        result: ScanResult(
          confidence: ScanConfidence.low,
          parsed: const ParsedCardText(),
          timingsMs: timings,
        ),
        decision: ArtDecision.fallback,
        candidates: const [],
        orientation: orientation,
        similarity0: similarity0,
        similarity180: similarity180,
      );
    }

    if (evaluation.decision == ArtDecision.fallback &&
        best.similarity >= ScannerConfig.kArtMinSimilarity) {
      final cards = await cardsByIds(candidates.take(5).map((c) => c.cardId));
      return ArtRecognitionResult(
        result: ScanResult(
          confidence: ScanConfidence.low,
          alternatives: cards.take(5).toList(),
          parsed: const ParsedCardText(),
          timingsMs: timings,
        ),
        decision: ArtDecision.fallback,
        candidates: candidates,
        orientation: orientation,
        similarity0: similarity0,
        similarity180: similarity180,
      );
    }

    final cards = await cardsByIds(
      candidates
          .take(evaluation.decision == ArtDecision.high ? 5 : 30)
          .map((c) => c.cardId),
    );
    final cardById = {for (final card in cards) card.id: card};
    final bestCard = cardById[best.cardId];
    if (bestCard == null) {
      return ArtRecognitionResult(
        result: ScanResult(
          confidence: ScanConfidence.low,
          alternatives: cards.take(5).toList(),
          parsed: const ParsedCardText(),
          timingsMs: timings,
        ),
        decision: ArtDecision.fallback,
        candidates: candidates,
        orientation: orientation,
        similarity0: similarity0,
        similarity180: similarity180,
      );
    }

    sw.reset();
    final resolution = await ArtMatcher.resolve(
      evaluation: evaluation,
      cards: cards,
      ocr: ocr,
      resolveOcr: resolveOcr,
    );
    if (resolution.ocrRan) timings['ocr'] = sw.elapsedMilliseconds;
    if (resolution.decision == ArtDecision.high) {
      return ArtRecognitionResult(
        result: ScanResult(
          confidence: ScanConfidence.high,
          best: resolution.best,
          alternatives: resolution.alternatives,
          parsed: resolution.parsed,
          timingsMs: timings,
        ),
        decision: ArtDecision.high,
        candidates: candidates,
        orientation: orientation,
        similarity0: similarity0,
        similarity180: similarity180,
      );
    }

    if (resolution.decision == ArtDecision.tie) {
      return ArtRecognitionResult(
        result: ScanResult(
          confidence: resolution.best == null
              ? ScanConfidence.low
              : ScanConfidence.high,
          best: resolution.best,
          alternatives: resolution.alternatives,
          parsed: resolution.parsed,
          timingsMs: timings,
        ),
        decision: ArtDecision.tie,
        candidates: candidates,
        orientation: orientation,
        similarity0: similarity0,
        similarity180: similarity180,
        ocrRan: resolution.ocrRan,
        parsed: resolution.parsed,
      );
    }

    final fallback = await _legacyFallbackUsingProvider(
      legacyRectifiedBgr,
      legacyRectifiedBgrProvider,
      ocr,
      resolveOcr,
      cardsByIds,
      timings,
    );
    return ArtRecognitionResult(
      result: fallback,
      decision: ArtDecision.fallback,
      candidates: candidates,
      orientation: orientation,
      similarity0: similarity0,
      similarity180: similarity180,
    );
  }

  Future<List<ArtCandidate>> _artCandidates(
    cv.Mat rectifiedBgr,
    ArtIndex artIndex,
  ) async {
    final byId = <String, ArtCandidate>{};
    for (final layout in ArtLayout.values) {
      final crop = ArtCropper.cropArt(rectifiedBgr, layout);
      try {
        final descriptor = ArtDescriptor.fromCrop(crop);
        for (final candidate in artIndex.topK(
          descriptor,
          k: ScannerConfig.kArtTopK,
          layout: layout,
        )) {
          final previous = byId[candidate.cardId];
          if (previous == null || candidate.similarity > previous.similarity) {
            byId[candidate.cardId] = candidate;
          }
        }
      } finally {
        crop.dispose();
      }
    }
    final candidates = byId.values.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));
    return candidates.take(ScannerConfig.kArtTopK).toList();
  }

  List<ArtCandidate> _artCandidatesFromDescriptors(
    List<ArtDescriptor> descriptors,
    ArtIndex artIndex,
  ) {
    if (descriptors.length != ArtLayout.values.length) {
      throw ArgumentError.value(
        descriptors.length,
        'descriptors.length',
        'must match the number of art layouts',
      );
    }
    final byId = <String, ArtCandidate>{};
    for (var i = 0; i < ArtLayout.values.length; i++) {
      final layout = ArtLayout.values[i];
      for (final candidate in artIndex.topK(
        descriptors[i],
        k: ScannerConfig.kArtTopK,
        layout: layout,
      )) {
        final previous = byId[candidate.cardId];
        if (previous == null || candidate.similarity > previous.similarity) {
          byId[candidate.cardId] = candidate;
        }
      }
    }
    final candidates = byId.values.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));
    return candidates.take(ScannerConfig.kArtTopK).toList();
  }

  Future<ScanResult> _legacyFallbackUsingProvider(
    cv.Mat fallbackRectifiedBgr,
    Future<cv.Mat> Function()? provider,
    Future<ParsedCardText> Function() ocr,
    Future<List<CardModel>> Function(ParsedCardText parsed) resolveOcr,
    Future<List<CardModel>> Function(Iterable<String> ids) cardsByIds,
    Map<String, int> timings,
  ) async {
    final rectified = provider == null
        ? fallbackRectifiedBgr
        : await provider();
    try {
      return await _legacyFallback(
        rectified,
        ocr,
        resolveOcr,
        cardsByIds,
        timings,
      );
    } finally {
      if (!identical(rectified, fallbackRectifiedBgr)) rectified.dispose();
    }
  }

  Future<ScanResult> _legacyFallback(
    cv.Mat rectifiedBgr,
    Future<ParsedCardText> Function() ocr,
    Future<List<CardModel>> Function(ParsedCardText parsed) resolveOcr,
    Future<List<CardModel>> Function(Iterable<String> ids) cardsByIds,
    Map<String, int> timings,
  ) async {
    final sw = Stopwatch()..start();
    final parsed = await ocr();
    timings['ocr'] = sw.elapsedMilliseconds;
    final candidates = await resolveOcr(parsed);
    return recognize(
      rectifiedBgr: rectifiedBgr,
      parsed: parsed,
      ocrCandidatesFuture: Future.value(candidates),
      cardById: (id) async {
        final matches = await cardsByIds([id]);
        return matches.firstOrNull;
      },
      timingsMs: timings,
    );
  }
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
