import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../services/pricing_service.dart';
import '../widgets/card_face.dart';
import '../widgets/foil_overlay.dart';
import '../widgets/locked_card_tile.dart';
import 'add_card_screen.dart';

/// Screens 03–06: "Card details" from the Poké Vault Figma design.
///
/// Upper pastel element-tinted hero stage with concentric orbit rings and an
/// interactive foil-tilting trading card graphic; lower warm-cream sheet with
/// set eyebrow, bold Pokémon title, and grouped "In your collection" table.
class CardDetailScreen extends StatefulWidget {
  final CardModel card;
  final CardVariant? initialVariant;

  const CardDetailScreen({
    super.key,
    required this.card,
    this.initialVariant,
  });

  @override
  State<CardDetailScreen> createState() => _CardDetailScreenState();
}

class _CardDetailScreenState extends State<CardDetailScreen> {
  final DatabaseService _db = DatabaseService.instance;
  late CardVariant _variant;
  Map<String, int> _counts = const {};
  bool _loaded = false;
  CardPrice? _price;
  bool _priceLoading = true;

  @override
  void initState() {
    super.initState();
    _variant = (widget.initialVariant ??
            CardVariant.defaultFor(widget.card))
        .normalize(widget.card);
    _reload();
    _loadPrice();
  }

  Future<void> _loadPrice() async {
    final card = widget.card;
    final v = _variant;
    final price =
        await PricingService.instance.fetchPriceForCard(card, v);
    if (!mounted) return;
    setState(() {
      _price = price;
      _priceLoading = false;
    });
  }

  String get _marketLabel {
    if (_priceLoading) return 'Market: …';
    final p = _price;
    if (p == null || !p.hasAny) return 'Market: No price available';
    if (p.usd != null) {
      return 'Market: ${AppTheme.formatCurrency(p.usd!)}';
    }
    return 'Market: No price available';
  }

  String get _marketEachLabel {
    if (_priceLoading) return '…';
    final p = _price;
    if (p == null || p.usd == null) return 'No price available';
    return AppTheme.formatCurrency(p.usd!);
  }

  String get _eurSubLabel {
    final p = _price;
    if (p == null || p.eur == null) return '';
    return '€${p.eur!.toStringAsFixed(2)}';
  }

  String? get _priceMetaLabel {
    final p = _price;
    if (p == null) return null;
    final bits = <String>[];
    if (p.variantUsed.isNotEmpty) bits.add(p.variantUsed);
    if (p.updatedAt != null) {
      final d = p.updatedAt!;
      bits.add(
          'Updated ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
    }
    if (p.fromCache) bits.add('cached');
    return bits.isEmpty ? null : bits.join(' · ');
  }

  Future<void> _reload() async {
    final counts = await _db.collectionCounts();
    if (!mounted) return;
    setState(() {
      _counts = counts;
      _loaded = true;
    });
    // Align the opening variant with the saved collection state once
    // counts land (Browse passes no initialVariant). Explicit
    // preview switches below only setState — nothing is persisted
    // until the quantity stepper calls _change, and reopening either
    // entry point re-derives the saved variant from the counts.
    if (widget.initialVariant == null && mounted) {
      final saved =
          CardVariant.savedOrDefaultFor(widget.card, _counts);
      if (saved != _variant) {
        setState(() => _variant = saved);
      }
    }
  }

  int get _owned => _counts['${widget.card.id}_${_variant.dbKey}'] ?? 0;

  Future<void> _change(int delta) async {
    if (delta > 0) {
      await _db.addCopy(widget.card.id, _variant);
    } else {
      await _db.removeCopy(widget.card.id, _variant);
    }
    await _reload();
  }

  String _variantLabel(CardVariant v) =>
      v == CardVariant.normal ? 'Standard' : v.label;

  @override
  Widget build(BuildContext context) {
    // Deep link / stale state for an unowned card: locked sheet only,
    // no card data reaches the widget tree.
    if (!canReveal(widget.card.id, CardAccessContext.detail)) {
      final stub = LockedCardStub.fromCard(widget.card);
      return CupertinoPageScaffold(
        backgroundColor: AppTheme.background,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 140,
                    child: AspectRatio(
                      aspectRatio: 0.68,
                      child: LockedCardTile(stub: stub),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Locked — add or scan this card to unlock it',
                    textAlign: TextAlign.center,
                    style: AppTheme.headline,
                  ),
                  const SizedBox(height: 16),
                  CupertinoButton(
                    color: AppTheme.brandIndigo,
                    borderRadius: BorderRadius.circular(12),
                    onPressed: () => Navigator.of(context).push(
                      CupertinoPageRoute<bool>(
                        builder: (_) => const AddCardScreen(),
                      ),
                    ),
                    child: const Text('Add a card',
                        style: TextStyle(color: Color(0xFFFFFFFF))),
                  ),
                  CupertinoButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final card = widget.card;
    final element = ElementColors.forCard(card.cleanName);
    final variants = CardVariant.availableOn(card);

    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      child: Column(
        children: [
          // Top tinted hero stage (Figma 03–06)
          Container(
            width: double.infinity,
            color: element.card,
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  // Transparent custom header bar over pastel background
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: CupertinoButton(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.chevron_left,
                                    size: 19, color: AppTheme.brandIndigo),
                                SizedBox(width: 2),
                                Text('Collection',
                                    style: TextStyle(
                                        color: AppTheme.brandIndigo,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                        ),
                        const Text('Card details',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary)),
                      ],
                    ),
                  ),
                  // Fixed framing (spec §2): the artwork is locked to
                  // a constant 0.68 aspect ratio and BoxFit.contain,
                  // with no Hero flight — tapping in or switching
                  // variants never zooms, crops, or jumps size.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Center(
                      child: SizedBox(
                        height: 280,
                        child: AspectRatio(
                          aspectRatio: 0.68,
                          child: TiltCard(
                            variant: _variant,
                            borderRadius: 16,
                            child: CardFace(
                              card: card,
                              variant: _variant,
                              thumbnail: false,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Lower metadata & collection sheet
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(card.setName.toUpperCase(), style: AppTheme.eyebrow),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: element.card,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: element.accent.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        _marketLabel,
                        style: TextStyle(
                          fontFamily: '.SF Pro Display',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: element.accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(card.displayName, style: AppTheme.largeTitle),
                const SizedBox(height: 12),

                // Header Metadata Strip: Category pill, Subtype, HP badge
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.brandIndigoMuted,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        card.category.label,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.brandIndigo),
                      ),
                    ),
                    if (card.hp != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFEBEE),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'HP ${card.hp}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFFC62828)),
                        ),
                      ),
                    ],
                    if (card.subTypes.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceAlt,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          card.subTypes.join(', '),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 18),

                // Finish switcher (only finishes that exist on this card)
                if (variants.length > 1) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in variants)
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 7),
                          color: v == _variant
                              ? AppTheme.brandIndigo
                              : AppTheme.surface,
                          borderRadius: BorderRadius.circular(16),
                          onPressed: () {
                            setState(() {
                              _variant = v;
                              _price = null;
                              _priceLoading = true;
                            });
                            _loadPrice();
                          },
                          child: Text(
                            _variantLabel(v),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: v == _variant
                                  ? AppTheme.textWhite
                                  : AppTheme.textPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],

                const Text('In your collection', style: AppTheme.headline),
                const SizedBox(height: 10),

                // Grouped white details card matching Figma 03–06
                Container(
                  decoration: AppTheme.cardSurface(radius: 16),
                  child: Column(
                    children: [
                      _row('Expansion', '${card.setName} • ${card.number}'),
                      _hairline(),
                      _row('Rarity', card.rarity),
                      _hairline(),
                      _row('Illustrator', 'Illus. ${card.illustrator ?? card.artist}'),
                      _hairline(),
                      _row('Set code', card.setCode),
                      _hairline(),
                      _row('Variant', _variantLabel(_variant)),
                      _hairline(),
                      _row('Market value (each)', _marketEachLabel),
                      if (_eurSubLabel.isNotEmpty || _priceMetaLabel != null) ...[
                        _hairline(),
                        _row(
                          'Cardmarket (EUR)',
                          [
                            if (_eurSubLabel.isNotEmpty) _eurSubLabel,
                            ?_priceMetaLabel,
                          ].join(' · '),
                        ),
                      ],
                      _hairline(),
                      _row(
                          'Total value',
                          _price?.usd == null
                              ? 'No price available'
                              : AppTheme.formatCurrency(
                                  _price!.usd! * _owned)),
                      _hairline(),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text('Quantity owned',
                                  style: AppTheme.subhead),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppTheme.brandIndigoMuted,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                _loaded
                                    ? '$_owned ${_owned == 1 ? 'copy' : 'copies'}'
                                    : '–',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.brandIndigo,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Stepper card to add / remove physical copies
                Container(
                  decoration: AppTheme.cardSurface(radius: 16),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Adjust copies', style: AppTheme.headline),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(40, 40),
                        onPressed: _owned > 0 ? () => _change(-1) : null,
                        child: Icon(
                          CupertinoIcons.minus_circled,
                          size: 28,
                          color: _owned > 0
                              ? AppTheme.brandIndigo
                              : AppTheme.textMuted,
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          _loaded ? '$_owned' : '–',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(40, 40),
                        onPressed: () => _change(1),
                        child: const Icon(
                          CupertinoIcons.add_circled_solid,
                          size: 28,
                          color: AppTheme.brandIndigo,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Expanded(child: Text(label, style: AppTheme.subhead)),
            Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      );

  Widget _hairline() => Container(
        height: 0.5,
        margin: const EdgeInsets.only(left: 16),
        color: AppTheme.separator,
      );
}
