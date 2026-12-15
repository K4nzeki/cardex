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
    final top0 = candidates0.isEmpty ? null : candidates0.first;
    final top180 = candidates180.isEmpty ? null : candidates180.first;
    final similarity0 = top0?.similarity ?? -1;
    final similarity180 = top180?.similarity ?? -1;
    final orient180 =
        similarity180 > similarity0 &&
        similarity180 - similarity0 >= ScannerConfig.kArtOrientGap;
    final orientation = orient180 ? 180 : 0;
    final candidates = orient180 ? candidates180 : candidates0;
    final best = candidates.isEmpty ? null : candidates.first;
    final second = candidates.length > 1 ? candidates[1] : null;
    final margin = second == null
        ? double.infinity
        : best!.similarity - second.similarity;

    if ((similarity0 - similarity180).abs() < ScannerConfig.kArtOrientGap) {
      return ArtMatchEvaluation(
        decision: ArtDecision.fallback,
        orientation: orientation,
        candidates: candidates,
        similarity0: similarity0,
        similarity180: similarity180,
        margin: margin,
      );
    }
    if (best == null || best.similarity < ScannerConfig.kArtMinSimilarity) {
      return ArtMatchEvaluation(
        decision: ArtDecision.fallback,
        orientation: orientation,
        candidates: candidates,
        similarity0: similarity0,
        similarity180: similarity180,
        margin: margin,
      );
    }
    if (margin >= ScannerConfig.kArtMargin) {
      return ArtMatchEvaluation(
        decision: ArtDecision.high,
        orientation: orientation,
        candidates: candidates,
        similarity0: similarity0,
        similarity180: similarity180,
        margin: margin,
      );
    }
    return ArtMatchEvaluation(
      decision: ArtDecision.tie,
      orientation: orientation,
      candidates: candidates,
      similarity0: similarity0,
      similarity180: similarity180,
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
    if (evaluation.decision == ArtDecision.high && bestCard != null) {
      return ArtResolution(
        decision: ArtDecision.high,
        best: bestCard,
        alternatives: cards.take(5).toList(),
        parsed: const ParsedCardText(),
        ocrRan: false,
      );
    }
    if (evaluation.decision == ArtDecision.tie) {
      final tiedCards = [
        for (final candidate in evaluation.tied)
          if (byId[candidate.cardId] != null) byId[candidate.cardId]!,
      ];
      final parsed = await ocr();
      final ocrCards = await resolveOcr(parsed);
      final exact = exactTieCards(
        parsed: parsed,
        tiedCards: tiedCards,
        ocrCards: ocrCards,
      );
      return ArtResolution(
        decision: ArtDecision.tie,
        best: exact.length == 1 ? exact.single : null,
        alternatives: tiedCards.take(5).toList(),
        parsed: parsed,
        ocrRan: true,
      );
    }
    return ArtResolution(
      decision: ArtDecision.fallback,
      alternatives: cards.take(5).toList(),
      parsed: const ParsedCardText(),
      ocrRan: false,
    );
  }
}
