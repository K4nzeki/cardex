import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../services/pricing_service.dart';
import '../widgets/card_face.dart';
///
/// Fields:
///  - Name and collector number input (e.g. "Pikachu 025", "Eevee 133/165")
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

  @override
  void initState() {
    super.initState();
    if (widget.initialCard != null) {
      _matchedCard = widget.initialCard;
      _searchController.text =
          '${widget.initialCard!.displayName} ${widget.initialCard!.number}';
      _selectedVariant = CardVariant.defaultFor(widget.initialCard!);
      _loadPriceFor(widget.initialCard!, _selectedVariant);
    } else {
      _searchController.text = 'Pikachu 025';
      _lookupCard('Pikachu 025');
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Combined name + collector-number lookup: the matcher parses
  /// "Pikachu 025" / "Eevee 133/165" into name terms + number, so the
  /// exact printing is pinned (same number in another set no longer
  /// wins over the named Pokémon).
  Future<void> _lookupCard(String query) async {
    final clean = query.trim().replaceAll('#', '').trim();
    final seq = ++_searchSeq;
    if (clean.isEmpty) {
      if (!mounted) return;
      setState(() => _matchedCard = null);
      return;
    }

    setState(() => _searching = true);
    final results = await _db.searchCards(clean, limit: 1);
    if (!mounted || seq != _searchSeq) return;

    setState(() {
      _searching = false;
      if (results.isNotEmpty) {
        _matchedCard = results.first;
        if (!_selectedVariant.existsOn(results.first)) {
          _selectedVariant = CardVariant.defaultFor(results.first);
        }
      } else {
        _matchedCard = null;
      }
    });
    final matched = _matchedCard;
    if (matched != null) {
      _loadPriceFor(matched, _selectedVariant);
    } else {
      setState(() {
        _price = null;
        _priceLoading = false;
      });
    }
  }

  Future<void> _loadPriceFor(CardModel card, CardVariant variant) async {
    setState(() {
      _priceLoading = true;
    });
    final price =
        await PricingService.instance.fetchPriceForCard(card, variant);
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

  String get _eurLine {
    final eur = _price?.eur;
    if (eur == null) return '';
    return '€${eur.toStringAsFixed(2)} · Cardmarket';
  }

  String? get _priceMetaLine {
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

  @override
  Widget build(BuildContext context) {
    // Add-flow exception: the matched card MUST be visible (image +
    // name/set/number) so it can be confirmed/added. Verified via the
    // policy in tests; nothing else may use addFlow/scannerConfirm.
    final revealInAddFlow = _matchedCard == null ||
        canReveal(_matchedCard!.id, CardAccessContext.addFlow);
    final card = revealInAddFlow ? _matchedCard : null;
    final element = card != null ? ElementColors.forCard(card.cleanName) : null;
    // Every finish that actually exists on the matched printing.
    // A matched card always has at least one (verified in catalog);
    // fall back to normal only while nothing is matched yet.
    final availableVariants = card != null
        ? (CardVariant.availableOn(card).isEmpty
            ? const [CardVariant.normal]
            : CardVariant.availableOn(card))
        : const [CardVariant.normal];

    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: AppTheme.background,
        border: null,
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.chevron_left, size: 20, color: AppTheme.brandIndigo),
              SizedBox(width: 2),
              Text('Collection', style: TextStyle(color: AppTheme.brandIndigo, fontSize: 16)),
            ],
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                children: [
                  const Text('Add card', style: AppTheme.heading),
                  const SizedBox(height: 4),
                  const Text(
                    'Log a Pokémon card in your collection.',
                    style: AppTheme.subhead,
                  ),
                  const SizedBox(height: 24),

                  // Field 1: Name and Collector Number
                  const Text(
                    'Name and collector number',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.separator, width: 1),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Row(
                      children: [
                        const Icon(CupertinoIcons.search,
                            size: 17, color: AppTheme.textMuted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CupertinoTextField(
                            controller: _searchController,
                            decoration: null,
                            placeholder: 'Pokémon name or collector number — e.g. Pikachu 025',
                            placeholderStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 15),
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
                            autocorrect: false,
                            onChanged: (v) => _lookupCard(v),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Enter the Pokémon name with the collector number printed at the bottom of the card (e.g. “Pikachu 025” or “Eevee 133/165”) to identify the exact card.',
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
                        border: Border.all(color: element.accent.withValues(alpha: 0.25), width: 1),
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
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '#${card.number} · ${card.setName}',
                                  style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  card.rarity,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: element.accent),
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
                        color: const Color(0xFFFFF3CD),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFFFEEBA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(CupertinoIcons.exclamationmark_triangle,
                                  size: 18, color: Color(0xFF856404)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'No card matching "${_searchController.text.trim()}" in catalog',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF856404),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Try a Pokémon name with its collector number (e.g. “Pikachu 025”):',
                            style: TextStyle(fontSize: 12, color: Color(0xFF856404)),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: ['Pikachu 025', 'Eevee 133/165', 'Charizard 4/102', 'Pikachu 25/165'].map((cardNum) {
                              return GestureDetector(
                                onTap: () {
                                  _searchController.text = cardNum;
                                  _lookupCard(cardNum);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF856404).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    cardNum,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF856404),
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

                  // Field 2: Variant selection
                  const Text(
                    'Variant',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableVariants.map((variant) {
                      final isSelected = _selectedVariant == variant;
                      final label = variant == CardVariant.normal ? 'Standard' : variant.label;
                      return GestureDetector(
                        key: ValueKey('variant-${variant.name}'),
                        onTap: () {
                          setState(() => _selectedVariant = variant);
                          final m = _matchedCard;
                          if (m != null) _loadPriceFor(m, variant);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? AppTheme.surface : AppTheme.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isSelected ? AppTheme.brandIndigo : AppTheme.separator,
                              width: isSelected ? 1.5 : 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isSelected) ...[
                                const Icon(CupertinoIcons.checkmark, size: 14, color: AppTheme.brandIndigo),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                  color: isSelected ? AppTheme.brandIndigo : AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 6),
                  const Text('Choose the finish on your card.', style: AppTheme.caption),
                  const SizedBox(height: 24),

                  // Field 3: Quantity stepper (market subtotal is
                  // automatic from the selected variant + quantity;
                  // there is intentionally no manual price editing.)
                  const Text(
                    'Quantity',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  const Text('How many copies to add', style: AppTheme.caption),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.separator, width: 1),
                        ),
                        child: Row(
                          children: [
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
                              child: Text(
                                '–',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: _quantity > 1 ? AppTheme.brandIndigo : AppTheme.textMuted,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                '$_quantity',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              onPressed: () => setState(() => _quantity++),
                              child: const Text(
                                '+',
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.brandIndigo),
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
                                color: AppTheme.brandIndigo,
                              ),
                            ),
                            if (_eurLine.isNotEmpty ||
                                _priceMetaLine != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                [
                                  if (_eurLine.isNotEmpty) _eurLine,
                                  ?_priceMetaLine,
                                ].join(' · '),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textMuted,
                                ),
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
                      color: const Color(0xFFF0F4FC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD8E3F8), width: 1),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(CupertinoIcons.info_circle_fill, size: 18, color: AppTheme.brandIndigo),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Copies with the same variant are grouped together in your collection.',
                            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.3),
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
                  color: AppTheme.brandIndigo,
                  borderRadius: BorderRadius.circular(14),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  onPressed: _matchedCard != null ? _saveCard : null,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(CupertinoIcons.checkmark, size: 18, color: Color(0xFFFFFFFF)),
                      SizedBox(width: 8),
                      Text(
                        'Save card',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFFFFFFFF)),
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
