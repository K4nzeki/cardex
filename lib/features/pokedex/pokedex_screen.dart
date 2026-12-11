import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/api/tcgdex_client.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';
import '../../main.dart';

class PokedexScreen extends StatefulWidget {
  const PokedexScreen({super.key});

  @override
  State<PokedexScreen> createState() => _PokedexScreenState();
}

class _PokedexScreenState extends State<PokedexScreen> {
  String _currentSort = 'newest';
  Future<List<CardItem>> _cardsFuture = Future.value([]);
  Directory? _documentsDir;
  final TCGdexClient _tcgClient = TCGdexClient();

  final List<Map<String, String>> _sortOptions = const [
    {'key': 'dex_asc', 'label': 'Dex No. ↑'},
    {'key': 'dex_desc', 'label': 'Dex No. ↓'},
    {'key': 'newest', 'label': 'Newest'},
    {'key': 'oldest', 'label': 'Oldest'},
    {'key': 'highest_value', 'label': 'Highest Value'},
  ];

  @override
  void initState() {
    super.initState();
    _initDocDir();
    _restoreSortPref();
    _triggerBackfill();
  }

  Future<void> _initDocDir() async {
    final dir = await getApplicationDocumentsDirectory();
    if (mounted) {
      setState(() => _documentsDir = dir);
    }
  }

  Future<void> _restoreSortPref() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('pokedex_sort_pref');
    if (saved != null && mounted) {
      setState(() {
        _currentSort = saved;
        _loadCards();
      });
    } else {
      _loadCards();
    }
  }

  Future<void> _setSortPref(String sortKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pokedex_sort_pref', sortKey);
    if (mounted) {
      setState(() {
        _currentSort = sortKey;
        _loadCards();
      });
    }
  }

  void _loadCards() {
    setState(() {
      _cardsFuture = DatabaseHelper.instance.getCards(_currentSort).catchError((_) => <CardItem>[]);
    });
  }

  Future<void> _triggerBackfill() async {
    try {
      await DatabaseHelper.instance.backfillDexIds(_tcgClient);
      if (mounted) {
        _loadCards();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0E0E10),
      body: SafeArea(
        child: Column(
          children: [
            // Pokédex Header Bar
            _buildDeviceHeader(),

            // Main Content Area
            Expanded(
              child: FutureBuilder<List<CardItem>>(
                future: _cardsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting && _documentsDir == null) {
                    return const Center(
                      child: CircularProgressIndicator(color: Color(0xFF2196F3)),
                    );
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Text('Error: ${snapshot.error}', style: const TextStyle(color: Colors.redAccent)),
                    );
                  }

                  final cards = snapshot.data ?? [];

                  return Column(
                    children: [
                      // LCD Summary Panel
                      _buildLcdSummary(cards),

                      // Sort Chip Bar
                      _buildSortChipBar(),

                      const SizedBox(height: 8),

                      // Binder Spine & Grid Area
                      Expanded(
                        child: cards.isEmpty
                            ? _buildEmptyState()
                            : Row(
                                children: [
                                  // Binder Spine (rail with hole cutouts)
                                  _buildBinderSpine(),

                                  // Cards Grid
                                  Expanded(
                                    child: GridView.builder(
                                      padding: const EdgeInsets.all(12),
                                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        childAspectRatio: 0.68,
                                        crossAxisSpacing: 12,
                                        mainAxisSpacing: 12,
                                      ),
                                      itemCount: cards.length,
                                      itemBuilder: (context, index) {
                                        final card = cards[index];
                                        return _buildBinderPocketTile(card);
                                      },
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFFE53935),
        border: Border(
          bottom: BorderSide(color: Color(0xFF0E0E10), width: 2.0),
        ),
      ),
      child: Row(
        children: [
          // Small App Logo
          Image.asset('assets/logo/app_icon.png', width: 28, height: 28),
          const SizedBox(width: 10),

          // Blue Lens
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: const Color(0xFF2196F3),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF0E0E10), width: 1.5),
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                margin: const EdgeInsets.all(2),
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // 3 Status Dots (Red, Yellow, Green)
          const _StatusDot(color: Color(0xFFE53935)),
          const SizedBox(width: 4),
          const _StatusDot(color: Color(0xFFFFEB3B)),
          const SizedBox(width: 4),
          const _StatusDot(color: Color(0xFF4CAF50)),

          const SizedBox(width: 16),

          // Header Title
          const Text(
            'CARDEX',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 18,
              letterSpacing: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLcdSummary(List<CardItem> cards) {
    final totalUnique = cards.length;
    final totalOwned = cards.fold<int>(0, (sum, item) => sum + item.quantity);
    final totalValueUsd = cards.fold<double>(0.0, (sum, item) => sum + ((item.priceUsd ?? 0.0) * item.quantity));

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF10201A), // Pokédex LCD dark green-black
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF7CFFB2), width: 2.0),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _LcdStatItem(label: 'UNIQUE', value: '$totalUnique'),
          Container(width: 1, height: 32, color: const Color(0xFF7CFFB2).withAlpha(80)),
          _LcdStatItem(label: 'OWNED', value: '$totalOwned'),
          Container(width: 1, height: 32, color: const Color(0xFF7CFFB2).withAlpha(80)),
          _LcdStatItem(label: 'EST. VALUE', value: '\$${totalValueUsd.toStringAsFixed(2)}'),
        ],
      ),
    );
  }

  Widget _buildSortChipBar() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: _sortOptions.map((opt) {
          final isSelected = _currentSort == opt['key'];
          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: _ScaleButton(
              onTap: () => _setSortPref(opt['key']!),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected ? const Color(0xFF2196F3) : const Color(0xFF17171A),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected ? Colors.white : Colors.white24,
                    width: isSelected ? 1.5 : 1.0,
                  ),
                ),
                child: Text(
                  opt['label']!,
                  style: TextStyle(
                    color: isSelected ? Colors.white : Colors.white70,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildBinderSpine() {
    return Container(
      width: 20,
      margin: const EdgeInsets.only(left: 4, right: 2, top: 12, bottom: 12),
      decoration: const BoxDecoration(
        border: Border(
          right: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: List.generate(6, (index) {
          return Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: const Color(0xFF0E0E10),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF333339), width: 2.0),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildBinderPocketTile(CardItem card) {
    String imagePath = card.localImagePath;
    if (_documentsDir != null && !imagePath.startsWith('/')) {
      imagePath = '${_documentsDir!.path}/$imagePath';
    }
    final imageFile = File(imagePath);

    final dexTag = card.dexId != null ? 'No. ${card.dexId.toString().padLeft(3, '0')}' : 'No. ---';

    return _ScaleButton(
      onTap: () => _showCardDetailModal(card, imageFile),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF17171A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF2A2A30), width: 2.0),
        ),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Plastic sleeve inner pocket line near top edge
                Container(
                  height: 1,
                  margin: const EdgeInsets.only(top: 8, left: 8, right: 8),
                  color: Colors.white12,
                ),
                const SizedBox(height: 4),

                // Card Image
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: imageFile.existsSync()
                          ? Image.file(imageFile, fit: BoxFit.cover)
                          : card.localImagePath.startsWith('http')
                              ? Image.network(card.localImagePath, fit: BoxFit.cover, errorBuilder: (c, e, s) => Container(color: const Color(0xFF0E0E10), child: const Center(child: Icon(Icons.broken_image, color: Colors.white38))))
                              : Container(
                                  color: const Color(0xFF0E0E10),
                                  child: const Center(child: Icon(Icons.broken_image, color: Colors.white38)),
                                ),
                    ),
                  ),
                ),

                // Card Info Footer
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            dexTag,
                            style: const TextStyle(
                              color: Color(0xFF7CFFB2),
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '\$${card.priceUsd?.toStringAsFixed(2) ?? '0.00'}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Quantity Badge (shown when > 1)
            if (card.quantity > 1)
              Positioned(
                top: 14,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2196F3),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white, width: 1.0),
                  ),
                  child: Text(
                    'x${card.quantity}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset('assets/logo/app_icon.png', width: 72, height: 72),
            const SizedBox(height: 16),
            const Text(
              'No cards in your Pokédex binder yet.',
              style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.w500),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            _ScaleButton(
              onTap: () {
                MainShell.navigateToTab(context, 1);
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFE53935),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFF0E0E10), width: 2.0),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.camera_alt, color: Colors.white, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Scan your first card',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCardDetailModal(CardItem card, File imageFile) {
    final dateFormat = DateFormat.yMMMd().add_jm();
    final scanDateStr = dateFormat.format(DateTime.fromMillisecondsSinceEpoch(card.scannedAt));

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      card.name,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Large Card Image
              Container(
                height: 240,
                decoration: BoxDecoration(
                  color: const Color(0xFF0E0E10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF2A2A30), width: 2.0),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: imageFile.existsSync()
                      ? Image.file(imageFile, fit: BoxFit.contain)
                      : card.localImagePath.startsWith('http')
                          ? Image.network(card.localImagePath, fit: BoxFit.contain, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image, color: Colors.white38, size: 48)))
                          : const Center(child: Icon(Icons.broken_image, color: Colors.white38, size: 48)),
                ),
              ),
              const SizedBox(height: 16),

              // Details grid
              _DetailRow(label: 'National Dex No.', value: card.dexId != null ? '#${card.dexId}' : '---'),
              _DetailRow(label: 'Set Name', value: card.setName ?? 'Unknown Set'),
              _DetailRow(label: 'Collector Number', value: card.collectorNumber ?? 'N/A'),
              _DetailRow(label: 'Variant', value: card.variant),
              _DetailRow(label: 'Price (USD)', value: card.priceUsd != null ? '\$${card.priceUsd!.toStringAsFixed(2)}' : 'N/A'),
              _DetailRow(label: 'Quantity Owned', value: '${card.quantity}'),
              _DetailRow(label: 'Scanned At', value: scanDateStr),

              const SizedBox(height: 20),

              // Delete Button
              _ScaleButton(
                onTap: () async {
                  final confirm = await showDialog<bool>(
                    context: ctx,
                    builder: (dialogCtx) => AlertDialog(
                      backgroundColor: const Color(0xFF17171A),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: Color(0xFF2A2A30), width: 2.0),
                      ),
                      title: const Text('Delete Card?', style: TextStyle(color: Colors.white)),
                      content: Text('Remove "${card.name}" from your collection?', style: const TextStyle(color: Colors.white70)),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx, false),
                          child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFE53935),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.pop(dialogCtx, true),
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  );

                  if (confirm == true && card.id != null) {
                    await DatabaseHelper.instance.deleteCard(card.id!);
                    if (imageFile.existsSync()) {
                      try {
                        imageFile.deleteSync();
                      } catch (_) {}
                    }
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      _loadCards();
                      setState(() {});
                    }
                  }
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE53935),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF0E0E10), width: 1.5),
                  ),
                  child: const Center(
                    child: Text(
                      'Delete Card',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusDot extends StatelessWidget {
  final Color color;
  const _StatusDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF0E0E10), width: 1.0),
      ),
    );
  }
}

class _LcdStatItem extends StatelessWidget {
  final String label;
  final String value;
  const _LcdStatItem({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF7CFFB2),
            fontFamily: 'monospace',
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            color: const Color(0xFF7CFFB2).withAlpha(180),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
          ),
        ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white54, fontSize: 13)),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      ),
    );
  }
}

class _ScaleButton extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  const _ScaleButton({required this.child, required this.onTap});

  @override
  State<_ScaleButton> createState() => _ScaleButtonState();
}

class _ScaleButtonState extends State<_ScaleButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: widget.child,
      ),
    );
  }
}
