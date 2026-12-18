import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_colors.dart';
import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../services/pricing_service.dart';
import '../widgets/card_face.dart';
import '../widgets/variant_tile.dart';

///
/// Fields:
///  - Name and collector number input (e.g. "Eevee 133/165")
///  - Live card preview once matched
///  - Variant selection toggle (all finishes that exist on the card)
///  - Quantity stepper (–, count, +) with automatic market subtotal
///  - Grouping explanation callout
///  - Primary "Save card" button
class AddCardScreen extends StatefulWidget {
  final CardModel? initialCard;

  const AddCardScreen({super.key, this.initialCard});

  @override
  State<AddCardScreen> createState() => _AddCardScreenState();
}

class _AddCardScreenState extends State<AddCardScreen> {
  final DatabaseService _db = DatabaseService.instance;
  final TextEditingController _searchController = TextEditingController();

  CardModel? _matchedCard;
  CardVariant _selectedVariant = CardVariant.normal;
  int _quantity = 1;
  bool _searching = false;
  int _searchSeq = 0;
  CardPrice? _price;
  bool _priceLoading = false;

  /// Copies owned per variant (`cardId_variantKey -> count`) for every
  /// card; only the matched card's entries gate its variant tiles.
  Map<String, int> _counts = const {};

  /// Variants unlocked this session (dialog-confirmed, already saved
  /// to the DB by [_unlockVariant]) so their real image may load.
  /// Locked variants never enter the widget tree as a CardModel, so
  /// no image or price request can fire for them.
  final Set<CardVariant> _unlockedHere = {};

  bool _isOwnedVariant(CardModel card, CardVariant v) =>
      (_counts['${card.id}_${v.dbKey}'] ?? 0) > 0 || _unlockedHere.contains(v);

  @override
  void initState() {
    super.initState();
    _reloadCounts();
    if (widget.initialCard != null) {
      _matchedCard = widget.initialCard;
      _searchController.text =
          '${widget.initialCard!.displayName} ${widget.initialCard!.number}';
    }
  }

  Future<void> _reloadCounts() async {
    final counts = await _db.collectionCounts();
    if (!mounted) return;
    setState(() => _counts = counts);
    final matched = _matchedCard;
    if (matched != null) _alignSelection(matched);
  }

  /// Preserve the user's selection. Normal is selectable even when it is
  /// not listed as a printing; other locked variants stay price-free.
  void _alignSelection(CardModel card) {
    final variants = CardVariant.availableOn(card);
    if (!variants.contains(_selectedVariant)) {
      _selectedVariant = CardVariant.normal;
    }
    if (_selectedVariant == CardVariant.normal ||
        _isOwnedVariant(card, _selectedVariant)) {
      _loadPriceFor(card, _selectedVariant);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Combined name + collector-number lookup: the matcher parses
  /// "Eevee 133/165" into name terms + number, so the
  /// exact printing is pinned (same number in another set no longer
  /// wins over the named Pokémon).
  Future<void> _lookupCard(String query) async {
    final clean = query.trim().replaceAll('#', '').trim();
    final seq = ++_searchSeq;
    if (clean.isEmpty) {
      if (!mounted) return;
      setState(() {
        _matchedCard = null;
        _selectedVariant = CardVariant.normal;
        _price = null;
        _priceLoading = false;
      });
      return;
    }

    setState(() => _searching = true);
    final results = await _db.searchCards(clean, limit: 1);
    if (!mounted || seq != _searchSeq) return;

    setState(() {
      _searching = false;
      if (results.isNotEmpty) {
        _matchedCard = results.first;
        _unlockedHere.clear();
        _selectedVariant = CardVariant.normal;
        _price = null;
        _priceLoading = false;
      } else {
        _matchedCard = null;
      }
    });
    final matched = _matchedCard;
    if (matched != null) {
      _alignSelection(matched);
    } else {
      setState(() {
        _price = null;
        _priceLoading = false;
      });
    }
  }

  /// Locked tile tapped: confirm, then (and only then) save the
  /// variant as owned and load its image/price.
  Future<void> _onVariantTileTap(CardVariant v) async {
    final card = _matchedCard;
    if (card == null) return;
    if (_isOwnedVariant(card, v)) {
      setState(() => _selectedVariant = v);
      _loadPriceFor(card, v);
      return;
    }
    if (v == CardVariant.normal) {
      setState(() => _selectedVariant = v);
      _loadPriceFor(card, v);
      return;
    }
    final label = variantDisplayLabel(v);
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text('Add $label to your collection?'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _db.addCopy(card.id, v);
    if (!mounted) return;
    setState(() {
      _unlockedHere.add(v);
      _selectedVariant = v;
    });
    await _reloadCounts();
    _loadPriceFor(card, v);
  }

  Future<void> _loadPriceFor(CardModel card, CardVariant variant) async {
    setState(() {
      _priceLoading = true;
    });
    final price = await PricingService.instance.fetchPriceForCard(
      card,
      variant,
    );
    if (!mounted) return;
    // Ignore stale results if the matched card/variant changed.
    if (card.id != _matchedCard?.id || variant != _selectedVariant) return;
    setState(() {
      _price = price;
      _priceLoading = false;
    });
  }

  Future<void> _saveCard() async {
    final card = _matchedCard;
    if (card == null) return;

    // Market value is automatic (derived from variant in the catalog);
    // no manual price override is collected on this screen anymore.
    await _db.addCopies(card.id, _selectedVariant, _quantity);

    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  String _calculateSubtotal() {
    final usd = _price?.usd;
    if (usd == null) return 'No price available';
    return AppTheme.formatCurrency(usd * _quantity);
  }

  String? get _priceMetaLine {
    final p = _price;
    if (p == null) return null;
    final bits = <String>[];
    final usedVariant = variantForPricingKey(p.variantUsed);
    if (usedVariant != null) bits.add('${usedVariant.label} price');
    if (p.updatedAt != null) {
      final d = p.updatedAt!;
      bits.add(
        'Updated ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
      );
    }
    if (p.fromCache) bits.add('cached');
    return bits.isEmpty ? null : bits.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    // Add-flow exception: the matched card MUST be visible (image +
    // name/set/number) so it can be confirmed/added. Verified via the
    // policy in tests; nothing else may use addFlow/scannerConfirm.
    final revealInAddFlow =
        _matchedCard == null ||
        canReveal(_matchedCard!.id, CardAccessContext.addFlow);
    final card = revealInAddFlow ? _matchedCard : null;
    final element = card != null ? ElementColors.forCard(card.cleanName) : null;
    // Show catalog finishes plus the always-selectable Normal variant.
    final availableVariants = card != null
        ? CardVariant.availableOn(card)
        : const [CardVariant.normal];

    return CupertinoPageScaffold(
      backgroundColor: context.rc(AppTheme.sheetBackground),
      navigationBar: CupertinoNavigationBar(
        backgroundColor: context.rc(AppTheme.sheetBackground),
        border: null,
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.chevron_left,
                size: 20,
                color: AppTheme.brandIndigo,
              ),
              SizedBox(width: 2),
              Text(
                'Collection',
                style: TextStyle(color: AppTheme.brandIndigo, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                children: [
                  const Text('Add card', style: AppTheme.heading),
                  const SizedBox(height: 4),
                  const Text(
                    'Log a Pokémon card in your collection.',
                    style: AppTheme.subhead,
                  ),
                  const SizedBox(height: 24),

                  // Field 1: Name and Collector Number
                  Text(
                    'Name and collector number',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: context.rc(AppTheme.elevatedSurface),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: context.rc(AppTheme.hairline), width: 1),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.search,
                          size: 17,
                          color: context.rc(AppTheme.textMuted),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CupertinoTextField(
                            controller: _searchController,
                            decoration: null,
                            placeholder: 'Pokémon name or collector number',
                            placeholderStyle: const TextStyle(
                              fontSize: 15,
                            ).r(context).copyWith(color: context.rc(AppTheme.textMuted)),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                            autocorrect: false,
                            onChanged: (v) => _lookupCard(v),
                          ),
                        ),
                        if (_searchController.text.isNotEmpty)
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: Size.zero,
                            onPressed: () {
                              _searchController.clear();
                              _lookupCard('');
                            },
                            child: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 18,
                              color: context.rc(AppTheme.textMuted),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Enter the Pokémon name with the collector number printed at the bottom of the card (e.g. “Eevee 133/165”) to identify the exact card.',
                    style: AppTheme.caption,
                  ),
                  const SizedBox(height: 16),

                  // Live Preview Card
                  if (_searching)
                    Container(
                      height: 110,
                      alignment: Alignment.center,
                      child: const CupertinoActivityIndicator(),
                    )
                  else if (card != null && element != null)
                    Container(
                      decoration: BoxDecoration(
                        color: element.card,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: element.accent.withValues(alpha: 0.25),
                          width: 1,
                        ),
                      ),
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 84,
                            child: AspectRatio(
                              aspectRatio: 0.68,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: CardFace(
                                  // Key by card id so a new match
                                  // re-binds the image instead of
                                  // keeping the previous card's frame.
                                  key: ValueKey('add-preview-${card.id}'),
                                  card: card,
                                  variant: _selectedVariant,
                                  // Static preview: no foil sheen
                                  // washing out the artwork.
                                  foilIntensity: 0,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  card.displayName,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '#${card.number} · ${card.setName}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                  ).r(context).copyWith(color: context.rc(AppTheme.textSecondary)),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  card.rarity,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: element.accent,
                                  ).r(context),
                                ),
                              ],

                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_searchController.text.trim().isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const CupertinoDynamicColor.withBrightness(
                          color: Color(0xFFFFF3CD),
                          darkColor: Color(0xFF3A2E0A),
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const CupertinoDynamicColor.withBrightness(
                            color: Color(0xFFFFEEBA),
                            darkColor: Color(0xFF5A4A14),
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                CupertinoIcons.exclamationmark_triangle,
                                size: 18,
                                color: CupertinoDynamicColor.withBrightness(
                                  color: Color(0xFF856404),
                                  darkColor: Color(0xFFFFD54F),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'No card matching "${_searchController.text.trim()}" in catalog',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: CupertinoDynamicColor.withBrightness(
                                      color: Color(0xFF856404),
                                      darkColor: Color(0xFFFFD54F),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Try a Pokémon name with its collector number (e.g. “Eevee 133/165”):',
                            style: TextStyle(
                              fontSize: 12,
                              color: CupertinoDynamicColor.withBrightness(
                                color: Color(0xFF856404),
                                darkColor: Color(0xFFFFD54F),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children:
                                [
                                  'Eevee 133/165',
                                  'Charizard 4/102',
                                  'Pikachu 25/165',
                                ].map((cardNum) {
                                  return GestureDetector(
                                    onTap: () {
                                      _searchController.text = cardNum;
                                      _lookupCard(cardNum);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            const CupertinoDynamicColor.withBrightness(
                                              color: Color(0xFF856404),
                                              darkColor: Color(0xFFFFD54F),
                                            ).withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        cardNum,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color:
                                              CupertinoDynamicColor.withBrightness(
                                                color: Color(0xFF856404),
                                                darkColor: Color(0xFFFFD54F),
                                              ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 24),

                  // Field 2: all variants as tiles. Owned variants
                  // show the real image; locked ones show only the
                  // card back + lock + name (the CardModel/image URL
                  // never enters a locked tile) until confirmed.
                  Text(
                    'Variant',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final variant in availableVariants)
                        SizedBox(
                          width: 96,
                          child: VariantTile(
                            variant: variant,
                            ownedCard:
                                (card != null &&
                                    (_isOwnedVariant(card, variant) ||
                                        variant == CardVariant.normal))
                                ? card
                                : null,
                            isOwned: card != null &&
                                _isOwnedVariant(card, variant),
                            onTap: card != null
                                ? () => _onVariantTileTap(variant)
                                : null,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tap a locked variant to add it to your collection.',
                    style: AppTheme.caption,
                  ),
                  const SizedBox(height: 24),

                  // Field 3: Quantity stepper (market subtotal is
                  // automatic from the selected variant + quantity;
                  // there is intentionally no manual price editing.)
                  Text(
                    'Quantity',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                  ),
                  const SizedBox(height: 4),
                  Text('How many copies to add', style: AppTheme.caption.r(context)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: context.rc(AppTheme.elevatedSurface),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: context.rc(AppTheme.hairline),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              onPressed: _quantity > 1
                                  ? () => setState(() => _quantity--)
                                  : null,
                              child: Text(
                                '–',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ).copyWith(
                                    color: _quantity > 1
                                        ? context.rc(AppTheme.actionBlue)
                                        : context.rc(AppTheme.textMuted)),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Text(
                                '$_quantity',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ).r(context).copyWith(color: context.rc(AppTheme.textPrimary)),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              onPressed: () => setState(() => _quantity++),
                              child: Text(
                                '+',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ).copyWith(color: context.rc(AppTheme.actionBlue)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _priceLoading
                                  ? 'Subtotal: …'
                                  : 'Subtotal: ${_calculateSubtotal()}',
                              style: const TextStyle(
                                fontFamily: '.SF Pro Display',
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ).copyWith(color: context.rc(AppTheme.actionBlue)),
                            ),
                            if (_priceMetaLine != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                _priceMetaLine!,
                                style: const TextStyle(
                                  fontSize: 11,
                                ).r(context).copyWith(color: context.rc(AppTheme.textMuted)),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Info callout note
                  Container(
                    decoration: BoxDecoration(
                      color: context.rc(AppTheme.elevatedSurface),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: context.rc(AppTheme.hairline),
                        width: 1,
                      ),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          CupertinoIcons.info_circle_fill,
                          size: 18,
                          color: context.rc(AppTheme.actionBlue),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Copies with the same variant are grouped together in your collection.',
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.3,
                            ).r(context).copyWith(color: context.rc(AppTheme.textSecondary)),
                          ),
                        ),
                      ],
                    ),
                  ),

                ],
              ),
            ),

            // Bottom CTA: Save card
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  color: context.rc(AppTheme.actionBlue),
                  borderRadius: BorderRadius.circular(15),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  onPressed: _matchedCard != null ? _saveCard : null,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        CupertinoIcons.checkmark,
                        size: 18,
                        color: Color(0xFFFFFFFF),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Save card',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
