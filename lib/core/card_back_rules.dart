// Data-driven card-back mapping rules (JOB 1 evidence, 2026-12-14).
//
// Evaluated by `CardBackResolver` in this order, first match wins:
// (1) card-id overrides, (2) expansion-id rules, (3) series/name
// pattern rules, (4) default. Fill ONLY with what the bundled
// catalog proves — see `tools/list_expansions.py` /
// `tools/out/expansions.txt` (221 expansions, 23,919 cards).

/// Default back for every card no rule matches.
const String kDefaultBackKey = 'international';

/// All back keys the placeholders/assets know. Unknown keys fall back
/// to [kDefaultBackKey] in the widget layer.
const List<String> kKnownBackKeys = <String>[
  'international',
  'japanese',
  'pocket',
  'trainer_deck',
  'ancient_mew',
  'worlds_deck',
];

/// (1) Per-card overrides. Keys are catalog card ids (exact, case-
/// sensitive — ids are stored verbatim in the catalog).
///
/// Evidence (JOB 1 Q4): `SELECT id, name, expansion_id FROM cards
/// WHERE name LIKE '%Ancient Mew%'` → one row:
/// `miscp-001 | Ancient Mew | miscp`.
const Map<String, String> cardIdOverrides = <String, String>{
  'miscp-001': 'ancient_mew',
};

/// (2) Per-expansion rules. Keys are catalog expansion ids (exact).
///
/// JOB 1 found no expansion that needs an id rule: the Pocket sets
/// are proven by series (below), and Worlds/Trainer-Deck/Japan
/// searches matched nothing. Kept empty on purpose — add entries
/// only with catalog evidence.
const Map<String, String> expansionIdRules = <String, String>{};

/// One ordered series/name pattern rule: matches when [series]
/// and/or [name] matches (see `CardBackResolver`).
class CardBackPatternRule {
  final String backKey;
  final RegExp? series;
  final RegExp? name;

  const CardBackPatternRule({required this.backKey, this.series, this.name});

  /// True when any non-null pattern matches its field (series
  /// patterns test [series], name patterns test [name]); null
  /// patterns are skipped. A rule with both patterns null never
  /// matches.
  bool matches({required String? series, required String? name}) {
    if (this.series != null && this.series!.hasMatch(series ?? '')) {
      return true;
    }
    if (this.name != null && this.name!.hasMatch(name ?? '')) return true;
    return false;
  }
}

/// (3) Ordered pattern rules (case-insensitive), first match wins.
///
/// - `pocket`: JOB 1 Q1 — 15 expansions with
///   `series = 'Pokémon TCG Pocket'`: A1, A1a, A2, A2a, A2b, A3, A3a,
///   A3b, A4, A4a, B1, B1a, B2, B2a, P-A (2,480 cards).
/// - `worlds_deck`: JOB 1 Q2 — no matches for
///   `%World Championship%` / `%Worlds%` / `%WCD%` in expansion
///   name/id/series or card names. Rule present, matches nothing
///   in today's catalog (kept ahead of `pocket` so a future World's
///   set can never be swallowed by a broader pattern).
/// - `trainer_deck`: JOB 1 Q3 — no matches for `%Trainer Deck%`.
///   The catalog's `Trainer kits` (`tk-*`, e.g. `tk-xy-p`) are
///   English trainer kits, NOT Trainer Deck A/B, so they are not
///   matched here. Rule present, matches nothing today.
/// - `japanese`: JOB 1 Q5 — the catalog is English-only; no
///   expansion name/id/series matches `%Japan%`/`%Japanese%`, and
///   the distinct series list has no Japanese series. Rule
///   present, matches nothing today.
// Not const: RegExp has no const constructor.
final List<CardBackPatternRule> patternRules = <CardBackPatternRule>[
  CardBackPatternRule(
    backKey: 'worlds_deck',
    series: RegExp(r'world championship|worlds|wcd', caseSensitive: false),
    name: RegExp(r'world championship|worlds|wcd', caseSensitive: false),
  ),
  CardBackPatternRule(
    backKey: 'pocket',
    series: RegExp(r'pocket', caseSensitive: false),
  ),
  CardBackPatternRule(
    backKey: 'trainer_deck',
    name: RegExp(r'trainer deck', caseSensitive: false),
  ),
  CardBackPatternRule(
    backKey: 'japanese',
    series: RegExp(r'japan', caseSensitive: false),
    name: RegExp(r'japan', caseSensitive: false),
  ),
];
