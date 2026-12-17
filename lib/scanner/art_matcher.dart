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
    final orientationById = <String, int>{};
    for (final c in candidates0) {
      final prev = merged[c.cardId];
      if (prev == null || c.similarity > prev.similarity) {
        merged[c.cardId] = c;
        orientationById[c.cardId] = 0;
      }
    }
    for (final c in candidates180) {
      final prev = merged[c.cardId];
      if (prev == null || c.similarity > prev.similarity) {
        merged[c.cardId] = c;
        orientationById[c.cardId] = 180;
      }
    }

    final candidates = merged.values.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));

    final best = candidates.firstOrNull;
    final second = candidates.length > 1 ? candidates[1] : null;
    final margin = second == null
        ? double.infinity
        : best!.similarity - second.similarity;
    final orientation = best == null ? 0 : orientationById[best.cardId] ?? 0;

    if (best == null || best.similarity < ScannerConfig.kArtMinSimilarity) {
      return ArtMatchEvaluation(
        decision: ArtDecision.fallback,
        orientation: orientation,
        candidates: candidates.take(ScannerConfig.kArtTopK).toList(),
        similarity0: candidates0.firstOrNull?.similarity ?? -1,
        similarity180: candidates180.firstOrNull?.similarity ?? -1,
        margin: margin,
      );
    }
    if (margin >= ScannerConfig.kArtMargin ||
        margin > ScannerConfig.kArtTieBand) {
      return ArtMatchEvaluation(
        decision: ArtDecision.high,
        orientation: orientation,
        candidates: candidates.take(ScannerConfig.kArtTopK).toList(),
        similarity0: candidates0.firstOrNull?.similarity ?? -1,
        similarity180: candidates180.firstOrNull?.similarity ?? -1,
        margin: margin,
      );
    }
    return ArtMatchEvaluation(
      decision: ArtDecision.tie,
      orientation: orientation,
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
    if (parsed.number == null) return const [];
    final setCode = parsed.setCode?.toLowerCase();
    final hasNameAndTotal =
        parsed.nameGuess != null &&
        parsed.nameGuess!.isNotEmpty &&
        parsed.printedTotal != null;
    return [
      for (final card in tiedCards)
        if (ocrCards.any((candidate) => candidate.id == card.id) &&
            card.normalizedNumber == parsed.number &&
            ((setCode != null && card.setCode.toLowerCase() == setCode) ||
                (hasNameAndTotal &&
                    card.printedTotal == parsed.printedTotal)) &&
            _nameMatches(parsed.nameGuess, card))
          card,
    ];
  }

  static List<CardModel> rankCardsByOcr(
    ParsedCardText parsed,
    List<CardModel> cards,
  ) {
    final ranked = [
      for (var i = 0; i < cards.length; i++) (card: cards[i], index: i),
    ];
    ranked.sort((a, b) {
      final byOcr = _ocrScore(
        parsed,
        b.card,
      ).compareTo(_ocrScore(parsed, a.card));
      return byOcr != 0 ? byOcr : a.index.compareTo(b.index);
    });
    return [for (final entry in ranked) entry.card];
  }

  static Future<ArtResolution> resolve({
    required ArtMatchEvaluation evaluation,
    required List<CardModel> cards,
    required Future<ParsedCardText> Function(int orientation) ocr,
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
    final parsed = await ocr(evaluation.orientation);
    final ocrCards = await resolveOcr(parsed);

    // Re-rank/Filter candidates using OCR.
    final scored = <CardModel, int>{};
    for (final card in cards) {
      scored[card] = _ocrScore(parsed, card);
    }
    final sortedCards =
        [for (var i = 0; i < cards.length; i++) (card: cards[i], index: i)]
          ..sort((a, b) {
            final byOcr = (scored[b.card] ?? 0).compareTo(scored[a.card] ?? 0);
            return byOcr != 0 ? byOcr : a.index.compareTo(b.index);
          });
    final rankedCards = [for (final entry in sortedCards) entry.card];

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
        alternatives: rankedCards.take(5).toList(),
        parsed: parsed,
        ocrRan: true,
      );
    }

    final exact = exactTieCards(
      parsed: parsed,
      tiedCards: cards,
      ocrCards: ocrCards,
    );
    return ArtResolution(
      decision: exact.length == 1 ? ArtDecision.high : ArtDecision.fallback,
      best: exact.length == 1 ? exact.single : null,
      alternatives: rankedCards.take(5).toList(),
      parsed: parsed,
      ocrRan: true,
    );
  }

  static int _ocrScore(ParsedCardText p, CardModel cand) {
    var score = 0;
    final nameHit = _nameMatches(p.nameGuess, cand);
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

  static bool _nameMatches(String? nameGuess, CardModel card) {
    if (nameGuess == null || nameGuess.isEmpty) return true;
    final guess = nameGuess.toLowerCase();
    final name = card.cleanName.toLowerCase();
    return name.contains(guess) || guess.contains(name);
  }
}
