import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../widgets/card_face.dart';
///
/// Fields:
///  - Collector number input (e.g. "133/165" or "025", "199")
///  - Live card preview once matched
///  - Variant selection toggle ("Standard" vs "Reverse holo" or all valid finishes)
///  - Quantity stepper (–, count, +)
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
  final TextEditingController _numberController = TextEditingController();
  final TextEditingController _valueController = TextEditingController();

  CardModel? _matchedCard;
  CardVariant _selectedVariant = CardVariant.normal;
  int _quantity = 1;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialCard != null) {
      _matchedCard = widget.initialCard;
      _numberController.text = widget.initialCard!.number;
      _selectedVariant = CardVariant.defaultFor(widget.initialCard!);
      _valueController.text = _matchedCard!.priceForVariant(_selectedVariant).toStringAsFixed(2);
    } else {
      _numberController.text = '133/165';
      _lookupCard('133/165');
    }
  }

  @override
  void dispose() {
    _numberController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _lookupCard(String query) async {
    final clean = query.trim().replaceAll('#', '').trim();
    if (clean.isEmpty) {
      setState(() {
        _matchedCard = null;
        _valueController.text = '';
      });
      return;
    }

    setState(() => _searching = true);
    final results = await _db.searchCards(clean, limit: 1);
    if (!mounted) return;

    setState(() {
      _searching = false;
      if (results.isNotEmpty) {
        _matchedCard = results.first;
        if (!_selectedVariant.existsOn(results.first)) {
          _selectedVariant = CardVariant.defaultFor(results.first);
        }
        _valueController.text =
            results.first.priceForVariant(_selectedVariant).toStringAsFixed(2);
      } else {
        _matchedCard = null;
        _valueController.text = '';
      }
    });
  }

  Future<void> _saveCard() async {
    final card = _matchedCard;
    if (card == null) return;

    final customVal = double.tryParse(_valueController.text.trim());
    await _db.addCopies(card.id, _selectedVariant, _quantity, customValue: customVal);

    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  String _calculateSubtotal() {
    final val = double.tryParse(_valueController.text.trim()) ??
        (_matchedCard != null ? _matchedCard!.priceForVariant(_selectedVariant) : 2.50);
    return AppTheme.formatCurrency(val * _quantity);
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
    final availableVariants = card != null
        ? CardVariant.availableOn(card)
        : const [CardVariant.normal, CardVariant.reverse];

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

                  // Field 1: Collector Number
                  const Text(
                    'Collector number',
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
                        const Text('# ', style: TextStyle(color: AppTheme.textMuted, fontSize: 17, fontWeight: FontWeight.w600)),
                        Expanded(
                          child: CupertinoTextField(
                            controller: _numberController,
                            decoration: null,
                            placeholder: '133/165',
                            placeholderStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 16),
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
                            onChanged: (v) => _lookupCard(v),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Enter the number printed at the bottom of the card.',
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
                      height: 130,
                      decoration: BoxDecoration(
                        color: element.card,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: element.accent.withValues(alpha: 0.25), width: 1),
                      ),
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 64,
                            height: 90,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: CardFace(
                                card: card,
                                variant: _selectedVariant,
                                thumbnail: false,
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
                  else if (_numberController.text.trim().isNotEmpty)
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
                                  'No card matching "${_numberController.text.trim()}" in catalog',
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
                            'Try these popular card numbers:',
                            style: TextStyle(fontSize: 12, color: Color(0xFF856404)),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: ['036/072', '133/165', '025/165', '199/165', '4/102'].map((cardNum) {
                              return GestureDetector(
                                onTap: () {
                                  _numberController.text = cardNum;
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
                        onTap: () {
                          setState(() {
                            _selectedVariant = variant;
                            if (_matchedCard != null) {
                              _valueController.text =
                                  _matchedCard!.priceForVariant(variant).toStringAsFixed(2);
                            }
                          });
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

                  // Field 3: Card Value (Optional override)
                  const Text(
                    'Card value (USD)',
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
                        const Text('\$ ', style: TextStyle(color: AppTheme.textMuted, fontSize: 17, fontWeight: FontWeight.w600)),
                        Expanded(
                          child: CupertinoTextField(
                            controller: _valueController,
                            decoration: null,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text('Pre-filled with estimated market value. Editable.', style: AppTheme.caption),
                  const SizedBox(height: 24),

                  // Field 4: Quantity stepper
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
                      Text(
                        'Subtotal: ${_calculateSubtotal()}',
                        style: const TextStyle(
                          fontFamily: '.SF Pro Display',
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.brandIndigo,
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
