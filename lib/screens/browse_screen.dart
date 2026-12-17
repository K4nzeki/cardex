import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../database/database_service.dart';
import '../models/card_model.dart';
import '../services/collection_change_notifier.dart';
import '../services/ownership_service.dart';
import '../widgets/card_face.dart';
import '../widgets/locked_card_tile.dart';
import '../widgets/skeleton_card.dart';
import 'add_card_screen.dart';
import 'card_detail_screen.dart';

/// Browse tab: one unified shorthand search bar (plan §1), quick-filter
/// chips above the results (plan §4) and a 3-column visual grid — card
/// artwork you can recognize in a glance beats reading set names.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final DatabaseService _db = DatabaseService.instance;
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  int _searchSeq = 0;
  int _countsReloadSeq = 0;

  static const int _pageSize = 36;

  List<CardModel> _cards = const [];
  Map<String, int> _counts = const {};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _total = 0;
  String _query = '';
  Object? _error;

  final ScrollController _scrollController = ScrollController();

  /// Finish chips mirror the `has_*` flags; the rest filter by name/rarity.
  static const _variantChips = <(String, CardVariant?)>[
    ('All', null),
    ('Holo', CardVariant.holo),
    ('Reverse', CardVariant.reverse),
    ('1st Ed.', CardVariant.firstEdition),
    ('Poké Ball', CardVariant.pokeball),
    ('Master Ball', CardVariant.masterball),
    ('Normal', CardVariant.normal),
  ];
  CardVariant? _variant;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(const AssetImage('assets/images/card_back.png'), context);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    OwnershipService.instance.revision.addListener(_onOwnershipChanged);
    CollectionChangeNotifier.instance.revision.addListener(
      _onCollectionChanged,
    );
    _search('');
  }

  void _onOwnershipChanged() {
    if (!mounted) return;
    // Re-run the current query so newly owned/unowned cards re-gate
    // without a restart; typed searches stay owned-only.
    _search(_query);
  }

  void _onCollectionChanged() {
    final sequence = ++_countsReloadSeq;
    unawaited(_reloadCollectionCounts(sequence));
  }

  Future<void> _reloadCollectionCounts(int sequence) async {
    try {
      final counts = await _db.collectionCounts();
      if (!mounted || sequence != _countsReloadSeq) return;
      setState(() => _counts = counts);
    } catch (error) {
      debugPrint('[Browse] collection count refresh failed: $error');
    }
  }

  /// Infinite scroll: start fetching the next page ~2 rows before the
  /// bottom so skeletons only flash briefly during fast flings.
  void _onScroll() {
    if (!_scrollController.hasClients || _loadingMore || !_hasMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 600) {
      _loadMore();
    }
  }

  @override
  void dispose() {
    OwnershipService.instance.revision.removeListener(_onOwnershipChanged);
    CollectionChangeNotifier.instance.revision.removeListener(
      _onCollectionChanged,
    );
    _scrollController.dispose();
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 120), () => _search(value));
  }

  Future<void> _search(String query) async {
    final seq = ++_searchSeq;
    if (!mounted || seq != _searchSeq) return;
    try {
      final isTypedSearch = query.trim().isNotEmpty;
      final page = await _db.searchCardsPaged(query,
          variant: _variant, offset: 0, limit: _pageSize);
      final counts = await _db.collectionCounts();
      if (!mounted || seq != _searchSeq) return;
      // Typed Browse search: owned only, filtered BEFORE any UI is
      // built; hidden-match counts are never exposed. Empty-query
      // browse keeps the full catalog grid with locked tiles.
      final visible = isTypedSearch
          ? page.items
              .where((c) => canReveal(c.id, CardAccessContext.browse))
              .toList()
          : page.items;
      setState(() {
        _query = query;
        _cards = visible;
        _total = isTypedSearch ? visible.length : page.total;
        _hasMore = isTypedSearch ? false : page.hasMore;
        _counts = counts;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _error = e;
        _cards = const [];
        _loading = false;
        _loadingMore = false;
      });
      return;
    }
    // Short result sets may not fill the viewport: keep paging until
    // the grid overflows or results run out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || seq != _searchSeq || !_hasMore || _loadingMore) return;
      if (_scrollController.hasClients) {
        final pos = _scrollController.position;
        if (pos.maxScrollExtent <= pos.viewportDimension) _loadMore();
      }
    });
  }

  /// Append the next ranked page (infinite scroll). Guards against
  /// duplicate fetches and stale results after a newer search.
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    final seq = _searchSeq;
    setState(() => _loadingMore = true);
    try {
      final page = await _db.searchCardsPaged(_query,
          variant: _variant, offset: _cards.length, limit: _pageSize);
      final counts = await _db.collectionCounts();
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _cards = [..._cards, ...page.items];
        _total = page.total;
        _hasMore = page.hasMore;
        _counts = counts;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _open(CardModel card) async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => CardDetailScreen(card: card),
      ),
    );
    // Refresh to update owned badge count on return
    _search(_query);
  }

  int _ownedCount(CardModel card) {
    var total = 0;
    for (final v in CardVariant.values) {
      total += _counts['${card.id}_${v.dbKey}'] ?? 0;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          const CupertinoSliverNavigationBar(
            largeTitle: Text('Cardex', style: AppTheme.largeTitle),
            backgroundColor: AppTheme.backgroundAlt,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CupertinoSearchTextField(
                    controller: _controller,
                    placeholder: 'Name, set code + number — e.g. SVI 198',
                    style: AppTheme.body,
                    onChanged: _onChanged,
                    onSubmitted: (v) => _search(v),
                  ),
                  const SizedBox(height: 6),
                  const Text('Tip: "OBF 125/197", "4/102" or "Pikachu 25" just work.',
                      style: AppTheme.caption),
                  const SizedBox(height: 12),
                  // Quick-filter chips (plan §4).
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _variantChips.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, i) {
                        final (label, variant) = _variantChips[i];
                        final selected = _variant == variant;
                        return CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          color: selected
                              ? AppTheme.brandIndigo
                              : AppTheme.secondaryGrouped,
                          borderRadius: BorderRadius.circular(17),
                          onPressed: () {
                            setState(() => _variant = variant);
                            _search(_query);
                          },
                          child: Text(label,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: selected
                                    ? const Color(0xFFFFFFFF)
                                    : AppTheme.label,
                              )),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(child: SkeletonGrid()),
            )
          else if (_error != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 72, left: 32, right: 32),
                child: Column(
                  children: [
                    Icon(CupertinoIcons.exclamationmark_circle,
                        size: 44, color: AppTheme.tertiaryLabel),
                    const SizedBox(height: 12),
                    const Text('Could not load cards', style: AppTheme.headline),
                    const SizedBox(height: 6),
                    const Text(
                      'The catalog database failed to open. '
                      'Tap retry to try again.',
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
                        _search(_query);
                      },
                      child: const Text('Retry',
                          style: TextStyle(color: Color(0xFFFFFFFF))),
                    ),
                  ],
                ),
              ),
            )
          else if (_cards.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 72, left: 32, right: 32),
                child: Column(
                  children: [
                    Icon(CupertinoIcons.search,
                        size: 44, color: AppTheme.tertiaryLabel),
                    const SizedBox(height: 12),
                    Text(_query.trim().isEmpty ? 'No cards yet' : 'No owned cards match',
                        style: AppTheme.headline),
                    const SizedBox(height: 6),
                    Text(
                      _query.trim().isEmpty
                          ? 'Your catalog is empty.'
                          : 'No owned cards match “$_query”. Try fewer filters or a different spelling.',
                      textAlign: TextAlign.center,
                      style: AppTheme.subhead,
                    ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 0.68,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final rawCard = _cards[index];
                    final item =
                        toDisplayItem(rawCard, CardAccessContext.browse);
                    if (item is LockedCardStub) {
                      return GestureDetector(
                        onTap: () => showLockedCardSheet(
                          context,
                          onAddCard: () => Navigator.of(context).push(
                            CupertinoPageRoute<bool>(
                              builder: (_) => const AddCardScreen(),
                            ),
                          ),
                        ),
                        child: LockedCardTile(stub: item),
                      );
                    }
                    final card = item as CardModel;
                    final owned = _ownedCount(card);
                    final style = AppTheme.typeStyle(card.primaryType);
                    // Tile foil = the variant actually saved in the
                    // collection (same resolution Collection uses), so
                    // Browse never shows a conflicting variant. The
                    // finish filter chips above only filter results;
                    // switching finishes in Card details previews them
                    // locally and never writes back from here.
                    final displayVariant =
                        CardVariant.savedOrDefaultFor(card, _counts);
                    return GestureDetector(
                      onTap: () => _open(card),
                      child: Container(
                        decoration: BoxDecoration(
                          color: style.tint,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: style.accent.withAlpha(38),
                            width: 1,
                          ),
                        ),
                        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Hero(
                                tag: 'card-${card.id}',
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: CardFace(
                                        card: card,
                                        variant: displayVariant,
                                      ),
                                    ),
                                    Positioned(
                                      top: 6,
                                      right: 6,
                                      child: OwnedBadge(count: owned),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(card.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: style.accent)),
                            Text('${card.setName} · #${card.number} · ${card.rarity}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.caption),
                          ],
                        ),
                      ),
                    );
                  },
                  childCount: _cards.length,
                ),
              ),
            ),
          if (_loadingMore)
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              sliver: SliverToBoxAdapter(child: SkeletonRow()),
            )
          else if (!_loading && _cards.isNotEmpty && !_hasMore && _total > _pageSize)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Text(
                  'End of results · $_total cards',
                  textAlign: TextAlign.center,
                  style: AppTheme.caption,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}
