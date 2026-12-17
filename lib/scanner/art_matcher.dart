import '../models/card_model.dart';
import 'art_index.dart';
import 'card_detector.dart';
import 'card_text_parser.dart';
import 'scanner_config.dart';

enum ArtDecision { high, tie, fallback, gateFail }

class ArtMatchEvaluation {
  final ArtDecision decision;
  final int orientation;
  final List<ArtCandidate> candidates;
  final double similarity0;
  final double similarity180;
  final double margin;

  const ArtMatchEvaluation({
    required this.decision,
    required this.orientation,
    required this.candidates,
    required this.similarity0,
    required this.similarity180,
    required this.margin,
  });

  ArtCandidate? get best => candidates.isEmpty ? null : candidates.first;

  List<ArtCandidate> get tied => candidates
      .where(
        (c) =>
            best != null &&
            c.similarity >= best!.similarity - ScannerConfig.kArtTieBand,
      )
      .toList(growable: false);
}

class ArtResolution {
  final ArtDecision decision;
  final CardModel? best;
  final List<CardModel> alternatives;
  final ParsedCardText parsed;
  final bool ocrRan;

  const ArtResolution({
    required this.decision,
    this.best,
    required this.alternatives,
    required this.parsed,
    required this.ocrRan,
  });
}

abstract final class ArtMatcher {
  static bool acceptsStill(DetectionResult? detection) =>
      detection != null && detection.passesGates;

  static ArtMatchEvaluation evaluate({
    required List<ArtCandidate> candidates0,
    required List<ArtCandidate> candidates180,
  }) {
    final merged = <String, ArtCandidate>{};
    for (final c in candidates0) {
      final prev = merged[c.cardId];
      if (prev == null || c.similarity > prev.similarity) merged[c.cardId] = c;
    }
    for (final c in candidates180) {
      final prev = merged[c.cardId];
      if (prev == null || c.similarity > prev.similarity) merged[c.cardId] = c;
    }

    final candidates = merged.values.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));

    final best = candidates.firstOrNull;
    final second = candidates.length > 1 ? candidates[1] : null;
    final margin = second == null
        ? double.infinity
        : best!.similarity - second.similarity;

    if (best == null || best.similarity < ScannerConfig.kArtMinSimilarity) {
      return ArtMatchEvaluation(
        decision: ArtDecision.fallback,
        orientation: 0,
        candidates: candidates.take(ScannerConfig.kArtTopK).toList(),
        similarity0: candidates0.firstOrNull?.similarity ?? -1,
        similarity180: candidates180.firstOrNull?.similarity ?? -1,
        margin: margin,
      );
    }
    if (margin >= ScannerConfig.kArtMargin) {
      return ArtMatchEvaluation(
        decision: ArtDecision.high,
        orientation: 0,
        candidates: candidates.take(ScannerConfig.kArtTopK).toList(),
        similarity0: candidates0.firstOrNull?.similarity ?? -1,
        similarity180: candidates180.firstOrNull?.similarity ?? -1,
        margin: margin,
      );
    }
    return ArtMatchEvaluation(
      decision: ArtDecision.tie,
      orientation: 0,
      candidates: candidates.take(ScannerConfig.kArtTopK).toList(),
      similarity0: candidates0.firstOrNull?.similarity ?? -1,
      similarity180: candidates180.firstOrNull?.similarity ?? -1,
      margin: margin,
    );
  }

  static List<CardModel> exactTieCards({
    required ParsedCardText parsed,
    required List<CardModel> tiedCards,
    required List<CardModel> ocrCards,
  }) {
    if (parsed.number == null || parsed.printedTotal == null) return const [];
    return [
      for (final card in tiedCards)
        if (ocrCards.any((candidate) => candidate.id == card.id) &&
            card.normalizedNumber == parsed.number &&
            card.printedTotal == parsed.printedTotal)
          card,
    ];
  }

  static Future<ArtResolution> resolve({
    required ArtMatchEvaluation evaluation,
    required List<CardModel> cards,
    required Future<ParsedCardText> Function() ocr,
    required Future<List<CardModel>> Function(ParsedCardText parsed) resolveOcr,
  }) async {
    final byId = {for (final card in cards) card.id: card};
    final bestCandidate = evaluation.best;
    final bestCard = bestCandidate == null ? null : byId[bestCandidate.cardId];

    // High confidence: Strong art match — no OCR needed.
    // The test "clear art winner is high and OCR is never called" verifies
    // that when the art match is decisive, we skip OCR entirely.
    if (evaluation.decision == ArtDecision.high && bestCard != null) {
    return ArtResolution(
    decision: ArtDecision.high,
    best: bestCard,
    alternatives: cards.take(5).toList(),
    parsed: const ParsedCardText(),
    ocrRan: false,
    );
    }

    // For tie and fallback paths, run OCR to re-rank.
    final parsed = await ocr();
    final ocrCards = await resolveOcr(parsed);

    // Re-rank/Filter candidates using OCR.
    final scored = <CardModel, int>{};
    for (final card in cards) {
      scored[card] = _ocrScore(parsed, card);
    }
    final sortedCards = cards.toList()
      ..sort((a, b) => (scored[b] ?? 0).compareTo(scored[a] ?? 0));

    // Tie resolution
    if (evaluation.decision == ArtDecision.tie) {
      final tiedCards = [
        for (final candidate in evaluation.tied)
          if (byId[candidate.cardId] != null) byId[candidate.cardId]!,
      ];
      final exact = exactTieCards(
        parsed: parsed,
        tiedCards: tiedCards,
        ocrCards: ocrCards,
      );
      return ArtResolution(
        decision: exact.length == 1 ? ArtDecision.high : ArtDecision.tie,
        best: exact.length == 1 ? exact.single : null,
        alternatives: sortedCards.take(5).toList(),
        parsed: parsed,
        ocrRan: true,
      );
    }

    // Fallback: check if OCR can make a plausible selection from top candidates
    if (bestCard != null && scored[bestCard]! >= ScannerConfig.kOcrBoostThreshold) {
      return ArtResolution(
        decision: ArtDecision.high,
        best: bestCard,
        alternatives: sortedCards.take(5).toList(),
        parsed: parsed,
        ocrRan: true,
      );
    }

    return ArtResolution(
      decision: ArtDecision.fallback,
      alternatives: sortedCards.take(5).toList(),
      parsed: parsed,
      ocrRan: true,
    );
  }

  static int _ocrScore(ParsedCardText p, CardModel cand) {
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
}
