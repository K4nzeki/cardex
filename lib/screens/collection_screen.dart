import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../services/collection_change_notifier.dart';
import '../services/pricing_service.dart';
import '../widgets/card_face.dart';
import 'add_card_screen.dart';
import 'card_detail_screen.dart';
import 'scanner_screen.dart';

/// Screen 01: "My collection" from the Poké Vault Figma design.
///
/// Features:
///  - "POKÉ VAULT" eyebrow + "My collection" title
///  - Indigo Vault Overview banner with total cards owned, unique cards pill,
///    and tilted stylized yellow Pokémon card graphic
///  - "Owned cards" section header + set filter chip ("Pokémon 151")
///  - 2-Column split tiles: pastel concentric-orbit top + white metadata footer
///  - Pinned bottom "+ Add card" primary button leading to Screen 02
class CollectionScreen extends StatefulWidget {
  const CollectionScreen({super.key});

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  final DatabaseService _db = DatabaseService.instance;
  List<(CardModel, CollectionItem)> _items = const [];
  int _totalCopies = 0;
  int _uniqueCards = 0;
  double _portfolioValue = 0.0;
  bool _loading = true;
  Object? _error;
  final Map<String, CardPrice?> _prices = {};
  int _reloadSequence = 0;

  @override
  void initState() {
    super.initState();
    CollectionChangeNotifier.instance.revision.addListener(
      _onCollectionChanged,
    );
    _reload();
  }

  void _onCollectionChanged() {
    if (mounted) unawaited(_reload());
  }

  Future<void> _reload() async {
    final sequence = ++_reloadSequence;
    final stopwatch = Stopwatch()..start();
    try {
      final items = await _db.ownedItems();
      final total = items.fold<int>(0, (sum, entry) => sum + entry.$2.count);
      final unique = items.map((entry) => entry.$1.id).toSet().length;
      if (!mounted || sequence != _reloadSequence) return;
      _prices.clear();
      setState(() {
        _items = items;
        _totalCopies = total;
        _uniqueCards = unique;
        _portfolioValue = _calculatePortfolioValue(items);
        _loading = false;
        _error = null;
      });
      debugPrint(
        '[CollectionTiming] collectionLocal items=${items.length} '
        'total=${stopwatch.elapsedMilliseconds}ms',
      );
      unawaited(_loadPrices(items, sequence));
    } catch (e) {
      if (!mounted || sequence != _reloadSequence) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadPrices(
    List<(CardModel, CollectionItem)> items,
    int sequence,
  ) async {
    final seen = <String>{};
    for (final (card, item) in items) {
      final key = '${card.id}_${item.variant.dbKey}';
      if (!seen.add(key)) continue;
      // Custom-value items never need a live price.
      if (item.customValue != null) continue;
      CardPrice? price;
      try {
        price = await PricingService.instance.fetchPriceForCard(
          card,
          item.variant,
        );
      } catch (error) {
        debugPrint('[Collection] price fetch failed for ${card.id}: $error');
      }
      if (!mounted || sequence != _reloadSequence) return;
      setState(() {
        _prices[key] = price;
        _portfolioValue = _calculatePortfolioValue(items);
      });
    }
  }

  double _calculatePortfolioValue(List<(CardModel, CollectionItem)> items) {
    var total = 0.0;
    for (final (card, item) in items) {
      if (item.customValue != null) {
        total += item.customValue! * item.count;
      } else {
        final key = '${card.id}_${item.variant.dbKey}';
        total += (_prices[key]?.usd ?? 0) * item.count;
      }
    }
    return total;
  }

  Future<void> _openAddCard() async {
    final result = await Navigator.of(context).push<bool>(
      CupertinoPageRoute<bool>(builder: (_) => const AddCardScreen()),
    );
    if (result == true) {
      _reload();
    }
  }

  Future<void> _openScanner() async {
    await Navigator.of(context).push<void>(
      CupertinoPageRoute<void>(builder: (_) => const ScannerScreen()),
    );
    // Cards may have been added via the scanner result sheet.
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      child: SafeArea(
        child: Stack(
          children: [
            CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('POKÉ VAULT', style: AppTheme.eyebrow),
                        const SizedBox(height: 2),
                        const Text('My collection', style: AppTheme.largeTitle),
                        const SizedBox(height: 16),
                        _buildVaultBanner(),
                        const SizedBox(height: 22),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Owned cards',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Text(
                              'Pokémon 151',
                              style: AppTheme.subhead.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
                if (_loading)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(top: 48),
                      child: Center(child: CupertinoActivityIndicator()),
                    ),
                  )
                else if (_error != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 48,
                      ),
                      child: Column(
                        children: [
                          const Icon(
                            CupertinoIcons.exclamationmark_circle,
                            size: 54,
                            color: AppTheme.textMuted,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Could not load your vault',
                            style: AppTheme.headline,
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'The database failed to open. Tap retry to try again.',
                            textAlign: TextAlign.center,
                            style: AppTheme.subhead,
                          ),
                          const SizedBox(height: 16),
                          CupertinoButton(
                            color: AppTheme.brandIndigo,
                            borderRadius: BorderRadius.circular(12),
                            onPressed: () {
                              setState(() {
                                _loading = true;
                                _error = null;
                              });
                              _reload();
                            },
                            child: const Text(
                              'Retry',
                              style: TextStyle(color: Color(0xFFFFFFFF)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (_items.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 48,
                      ),
                      child: Column(
                        children: [
                          Icon(
                            CupertinoIcons.collections,
                            size: 54,
                            color: AppTheme.textMuted,
                          ),
                          SizedBox(height: 14),
                          Text('Your vault is empty', style: AppTheme.headline),
                          SizedBox(height: 6),
                          Text(
                            'Tap + Add card below to log your physical Pokémon cards.',
                            textAlign: TextAlign.center,
                            style: AppTheme.subhead,
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            // 63:88 card ratio (0.716) so the whole card —
                            // VMAX banner to bottom border — fits the stage.
                            childAspectRatio: 63 / 88,
                          ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final (card, item) = _items[index];
                        return _buildCardTile(card, item);
                      }, childCount: _items.length),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 92)),
              ],
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 14,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoButton(
                      color: AppTheme.brandIndigo,
                      borderRadius: BorderRadius.circular(14),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      onPressed: _openScanner,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            CupertinoIcons.camera_fill,
                            size: 19,
                            color: Color(0xFFFFFFFF),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Scan card',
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
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoButton(
                      color: AppTheme.brandIndigo,
                      borderRadius: BorderRadius.circular(14),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      onPressed: _openAddCard,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            CupertinoIcons.add,
                            size: 19,
                            color: Color(0xFFFFFFFF),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Add card',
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
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    CollectionChangeNotifier.instance.revision.removeListener(
      _onCollectionChanged,
    );
    super.dispose();
  }

  Widget _buildVaultBanner() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4138C2), Color(0xFF5148D6)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x334138C2),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'VAULT OVERVIEW',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: Color(0xCCFFFFFF),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$_totalCopies',
                      style: const TextStyle(
                        fontFamily: '.SF Pro Display',
                        fontSize: 38,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'cards owned',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: Color(0xE6FFFFFF),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x28FFFFFF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$_uniqueCards unique ${_uniqueCards == 1 ? 'card' : 'cards'}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x38FFD54F),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        AppTheme.formatCurrency(_portfolioValue),
                        style: const TextStyle(
                          fontFamily: '.SF Pro Display',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFFFEE58),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Transform.rotate(
            angle: 0.14,
            child: Container(
              width: 68,
              height: 92,
              decoration: BoxDecoration(
                color: const Color(0xFFFFD54F),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFF59D), width: 3),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 12,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: Center(
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFF4138C2),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFFFFFFF),
                      width: 2,
                    ),
                  ),
                  child: const Icon(
                    CupertinoIcons.circle_fill,
                    color: Color(0xFFFFEE58),
                    size: 10,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardTile(CardModel card, CollectionItem item) {
    final element = ElementColors.forCard(card.cleanName);
    final key = '${card.id}_${item.variant.dbKey}';
    final price = _prices[key];
    final usd = item.customValue ?? _prices[key]?.usd;
    final pricedVariant =
        item.customValue == null && price != null
            ? variantForPricingKey(price.variantUsed)
            : null;
    final priceVariantSuffix = pricedVariant != null &&
            pricedVariant != item.variant
        ? ' · ${pricedVariant.label}'
        : '';
    final priceLabel = usd != null
        ? '${AppTheme.formatCurrency(usd)}$priceVariantSuffix'
        : (_prices.containsKey(key) ? '—' : '…');

    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (_) =>
                CardDetailScreen(card: card, initialVariant: item.variant),
          ),
        );
        _reload();
      },
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.separator, width: 0.7),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Upper stage: neutral background + uniform 63:88 card
              // container so contain-letterboxed images (any source
              // size, incl. VMAX/full-art) center cleanly uncropped.
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: element.card,
                  padding: const EdgeInsets.all(8),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        child: AspectRatio(
                          aspectRatio: 63 / 88,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: CardFace(
                              card: card,
                              variant: item.variant,
                              thumbnail: true,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.surface.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(8),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 4,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Text(
                            priceLabel,
                            style: const TextStyle(
                              fontFamily: '.SF Pro Display',
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.brandIndigo,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 4,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Text(
                            '×${item.count}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Lower white footer
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            card.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '#${card.number} · ${item.variant.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 20),
                            onPressed: () => _editVariant(card, item),
                            child: const Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Edit variant',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.brandIndigo,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: AppTheme.textMuted,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editVariant(CardModel card, CollectionItem item) async {
    final variants = <CardVariant>{
      CardVariant.normal,
      ...CardVariant.availableOn(card),
      for (final (ownedCard, ownedItem) in _items)
        if (ownedCard.id == card.id) ownedItem.variant,
    }.toList();
    final target = await showCupertinoModalPopup<CardVariant>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: const Text('Edit variant'),
        actions: [
          for (final variant in variants)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(context).pop(variant),
              child: Text(
                variant == item.variant
                    ? '${variant.label} (current)'
                    : variant.label,
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (!mounted || target == null || target == item.variant) return;

    final count = item.count > 1 ? await _chooseMoveCount(item.count) : 1;
    if (!mounted || count == null) return;

    var result = await _moveCopies(
      card.id,
      item.variant,
      target,
      count,
    );
    if (!mounted || result == null) return;
    if (result == VariantMoveResult.customValueConflict) {
      final currentItems = await _db.ownedItems();
      if (!mounted) return;
      double? sourceValue;
      double? targetValue;
      for (final (currentCard, currentItem) in currentItems) {
        if (currentCard.id != card.id) continue;
        if (currentItem.variant == item.variant) {
          sourceValue = currentItem.customValue;
        } else if (currentItem.variant == target) {
          targetValue = currentItem.customValue;
        }
      }
      final sourceValueLabel = sourceValue == null
          ? 'No custom value'
          : AppTheme.formatCurrency(sourceValue);
      final targetValueLabel = targetValue == null
          ? 'No custom value'
          : AppTheme.formatCurrency(targetValue);
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('Keep target custom value?'),
          content: Text(
            'The moved copies have a custom value of '
            '$sourceValueLabel. The ${target.label} '
            'copies already use $targetValueLabel. '
            'Moving will keep the target value and discard the source value '
            'for these copies.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Move anyway'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      result = await _moveCopies(
        card.id,
        item.variant,
        target,
        count,
        confirmCustomValueDiscard: true,
        confirmedSourceCustomValue: sourceValue,
        confirmedTargetCustomValue: targetValue,
      );
      if (!mounted || result == null) return;
    }

    if (result == VariantMoveResult.insufficientCopies ||
        result == VariantMoveResult.customValueConflict) {
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('Could not edit variant'),
          content: const Text(
            'The collection changed while editing. Please try again.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  Future<int?> _chooseMoveCount(int maxCount) {
    var selectedCount = 1;
    return showCupertinoDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => CupertinoAlertDialog(
          title: const Text('How many copies?'),
          content: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: selectedCount > 1
                      ? () => setDialogState(() => selectedCount--)
                      : null,
                  child: const Icon(CupertinoIcons.minus_circle),
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    '$selectedCount of $maxCount',
                    textAlign: TextAlign.center,
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: selectedCount < maxCount
                      ? () => setDialogState(() => selectedCount++)
                      : null,
                  child: const Icon(CupertinoIcons.plus_circle),
                ),
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(selectedCount),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }

  Future<VariantMoveResult?> _moveCopies(
    String cardId,
    CardVariant fromVariant,
    CardVariant toVariant,
    int count, {
    bool confirmCustomValueDiscard = false,
    double? confirmedSourceCustomValue,
    double? confirmedTargetCustomValue,
  }) async {
    try {
      return await _db.moveCopies(
        cardId,
        fromVariant,
        toVariant,
        count,
        confirmCustomValueDiscard: confirmCustomValueDiscard,
        confirmedSourceCustomValue: confirmedSourceCustomValue,
        confirmedTargetCustomValue: confirmedTargetCustomValue,
      );
    } on Exception catch (error) {
      if (!mounted) return null;
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('Could not edit variant'),
          content: Text('The collection was not changed: $error'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return null;
    }
  }
}
