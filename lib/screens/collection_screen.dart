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

enum _CollectionSort {
  name('Name A–Z'),
  quantity('Quantity'),
  value('Value');

  const _CollectionSort(this.label);

  final String label;
}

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
  final TextEditingController _searchController = TextEditingController();
  List<(CardModel, CollectionItem)> _items = const [];
  _CollectionSort _sort = _CollectionSort.name;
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

  List<(CardModel, CollectionItem)> get _visibleItems {
    final query = _searchController.text.trim().toLowerCase();
    final items = _items.where((entry) {
      if (query.isEmpty) return true;
      final (card, item) = entry;
      return '${card.displayName} ${card.number} ${card.setName} '
              '${card.setCode} ${item.variant.label}'
          .toLowerCase()
          .contains(query);
    }).toList();

    items.sort((a, b) {
      final (cardA, itemA) = a;
      final (cardB, itemB) = b;
      switch (_sort) {
        case _CollectionSort.name:
          final nameOrder = cardA.displayName.toLowerCase().compareTo(
            cardB.displayName.toLowerCase(),
          );
          return nameOrder != 0
              ? nameOrder
              : cardA.number.compareTo(cardB.number);
        case _CollectionSort.quantity:
          return itemB.count.compareTo(itemA.count);
        case _CollectionSort.value:
          double valueOf(CardModel card, CollectionItem item) {
            final price =
                item.customValue ??
                _prices['${card.id}_${item.variant.dbKey}']?.usd ??
                0;
            return price * item.count;
          }

          return valueOf(cardB, itemB).compareTo(valueOf(cardA, itemA));
      }
    });
    return items;
  }

  Future<void> _selectSort() async {
    final selected = await showCupertinoModalPopup<_CollectionSort>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: const Text('Sort collection'),
        actions: [
          for (final sort in _CollectionSort.values)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(context).pop(sort),
              child: Text(sort == _sort ? '✓ ${sort.label}' : sort.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() => _sort = selected);
    }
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
    final visibleItems = _visibleItems;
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
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              onPressed: _selectSort,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    CupertinoIcons.sort_down,
                                    size: 16,
                                    color: AppTheme.brandIndigo,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _sort.label,
                                    style: AppTheme.subhead.copyWith(
                                      color: AppTheme.brandIndigo,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          decoration: BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.separator),
                          ),
                          child: CupertinoTextField(
                            controller: _searchController,
                            prefix: const Padding(
                              padding: EdgeInsets.only(left: 12),
                              child: Icon(
                                CupertinoIcons.search,
                                size: 17,
                                color: AppTheme.textMuted,
                              ),
                            ),
                            suffix: _searchController.text.isEmpty
                                ? null
                                : CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    minimumSize: Size.zero,
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                    child: const Icon(
                                      CupertinoIcons.xmark_circle_fill,
                                      size: 17,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                            placeholder: 'Search your collection',
                            onChanged: (_) => setState(() {}),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 12,
                            ),
                          ),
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
                else if (visibleItems.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 40,
                      ),
                      child: Text(
                        'No cards match your search.',
                        textAlign: TextAlign.center,
                        style: AppTheme.subhead,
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
                        final (card, item) = visibleItems[index];
                        return _buildCardTile(card, item);
                      }, childCount: visibleItems.length),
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
    _searchController.dispose();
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
    final pricedVariant = item.customValue == null && price != null
        ? variantForPricingKey(price.variantUsed)
        : null;
    final priceVariantSuffix =
        pricedVariant != null && pricedVariant != item.variant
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
}
