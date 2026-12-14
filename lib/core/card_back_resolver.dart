import '../models/card_model.dart';
import 'card_back_rules.dart';

/// Synchronous card-back lookup, built ONCE at startup from the
/// expansions list (rule 3: `backKeyFor` never queries a database).
///
/// Evaluation order, first match wins: (1) card-id overrides,
/// (2) expansion-id rules, (3) series/name pattern rules,
/// (4) [kDefaultBackKey]. Unknown expansion ids resolve to the
/// default; [backKeyFor] never throws.
class CardBackResolver {
  CardBackResolver._();

  /// Shared instance used by tiles/sheets.
  static final CardBackResolver instance = CardBackResolver._();

  /// expansionId -> resolved back key, built by [init].
  final Map<String, String> _byExpansion = <String, String>{};

  bool _initialized = false;

  bool get isInitialized => _initialized;

  /// Back keys actually used by the loaded expansions (+ overrides),
  /// for one-time precache at startup.
  Set<String> get usedBackKeys {
    final keys = <String>{
      ..._byExpansion.values,
      ...cardIdOverrides.values,
    };
    if (keys.isEmpty) keys.add(kDefaultBackKey);
    return keys;
  }

  /// Builds the expansion lookup from [expansions]. Safe to call
  /// before the first Browse screen; an empty list leaves every
  /// card on the default back.
  void init(List<ExpansionModel> expansions) {
    _byExpansion.clear();
    for (final e in expansions) {
      final id = e.id.trim();
      if (id.isEmpty) continue;
      _byExpansion[id] = _resolveExpansion(e);
    }
    _initialized = true;
  }

  /// Test seam: forget the lookup (tiles fall back to default).
  void reset() {
    _byExpansion.clear();
    _initialized = false;
  }

  String _resolveExpansion(ExpansionModel e) {
    final byId = expansionIdRules[e.id];
    if (byId != null && byId.isNotEmpty) return byId;
    for (final rule in patternRules) {
      if (rule.matches(series: e.series, name: e.name)) return rule.backKey;
    }
    return kDefaultBackKey;
  }

  /// Synchronous, never throws. The card-id override wins over
  /// everything, including an unloaded resolver.
  String backKeyFor({required String cardId, required String expansionId}) {
    try {
      final override = cardIdOverrides[cardId];
      if (override != null && override.isNotEmpty) return override;
      final byExpansion = _byExpansion[expansionId];
      if (byExpansion != null && byExpansion.isNotEmpty) return byExpansion;
      final byId = expansionIdRules[expansionId];
      if (byId != null && byId.isNotEmpty) return byId;
      return kDefaultBackKey;
    } catch (_) {
      return kDefaultBackKey;
    }
  }
}
