import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';
import '../../main.dart';

class PortfolioScreen extends StatefulWidget {
  const PortfolioScreen({super.key});

  @override
  State<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends State<PortfolioScreen> {
  String _selectedTimeframe = '1M';
  String _selectedSetFilter = 'All Sets';
  int? _scrubbedIndex;
  Directory? _documentsDir;
  Future<List<CardItem>> _cardsFuture = Future.value([]);

  final List<String> _timeframes = ['1W', '1M', '3M', '1Y', 'ALL'];

  final List<Map<String, dynamic>> _chartData = [
    {'date': 'Oct 1', 'value': 10.0},
    {'date': 'Oct 8', 'value': 25.0},
    {'date': 'Oct 15', 'value': 45.0},
    {'date': 'Oct 22', 'value': 80.0},
    {'date': 'Oct 29', 'value': 120.0},
    {'date': 'Nov 5', 'value': 180.0},
    {'date': 'Nov 12', 'value': 240.0},
    {'date': 'Nov 19', 'value': 350.0},
    {'date': 'Nov 26', 'value': 500.0},
  ];

  @override
  void initState() {
    super.initState();
    _initDocDir();
    _loadCards();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadCards();
  }

  Future<void> _initDocDir() async {
    final dir = await getApplicationDocumentsDirectory();
    if (mounted) {
      setState(() => _documentsDir = dir);
    }
  }

  void _loadCards() {
    setState(() {
      _cardsFuture = DatabaseHelper.instance.getCards('newest').catchError((_) => <CardItem>[]);
    });
  }

  void _openManualAddDialog() {
    final nameController = TextEditingController();
    final setController = TextEditingController();
    final numberController = TextEditingController();
    final priceController = TextEditingController();
    final quantityController = TextEditingController(text: '1');
    String selectedVariant = 'Normal';

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Manually Add Card',
                          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white70),
                          onPressed: () => Navigator.pop(modalCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameController,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Card Name (e.g. Charizard VMAX)',
                        labelStyle: TextStyle(color: Colors.white54),
                        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                        focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: setController,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Set Name (e.g. Base Set)',
                        labelStyle: TextStyle(color: Colors.white54),
                        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                        focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: numberController,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Collector No. (e.g. 4/102)',
                              labelStyle: TextStyle(color: Colors.white54),
                              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: priceController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Price USD (\$)',
                              labelStyle: TextStyle(color: Colors.white54),
                              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text('Variant', style: TextStyle(color: Colors.white54, fontSize: 13)),
                    const SizedBox(height: 6),
                    Row(
                      children: ['Normal', 'Holofoil', 'Reverse Holo', 'Full Art'].map((v) {
                        final isSelected = selectedVariant == v;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: GestureDetector(
                              onTap: () => setModalState(() => selectedVariant = v),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: isSelected ? const Color(0xFFEAB308) : const Color(0xFF0E0E10),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: isSelected ? const Color(0xFFEAB308) : Colors.white24),
                                ),
                                child: Center(
                                  child: Text(
                                    v,
                                    style: TextStyle(
                                      color: isSelected ? Colors.black : Colors.white70,
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEAB308),
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () async {
                        final name = nameController.text.trim();
                        if (name.isEmpty) return;

                        final setName = setController.text.trim();
                        final number = numberController.text.trim();
                        final price = double.tryParse(priceController.text.trim());
                        final qty = int.tryParse(quantityController.text.trim()) ?? 1;

                        final cardItem = CardItem(
                          cardId: 'manual-${DateTime.now().millisecondsSinceEpoch}',
                          name: name,
                          setName: setName.isNotEmpty ? setName : null,
                          collectorNumber: number.isNotEmpty ? number : null,
                          variant: selectedVariant,
                          localImagePath: 'https://images.tcgdex.net/en/base/base1/4/high.webp',
                          priceUsd: price,
                          quantity: qty > 0 ? qty : 1,
                          scannedAt: DateTime.now().millisecondsSinceEpoch,
                          expansionId: '',
                        );

                        await DatabaseHelper.instance.insertOrUpdateCard(cardItem);
                        if (!modalCtx.mounted) return;
                        Navigator.pop(modalCtx);
                        _loadCards();
                      },
                      child: const Text('Add to Cardex', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showCardDetailModal(CardItem card, String imagePath) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          card.name,
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(modalCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: SizedBox(
                      height: 300,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: imagePath.startsWith('/') && File(imagePath).existsSync()
                            ? Image.file(File(imagePath), fit: BoxFit.cover)
                            : imagePath.startsWith('http')
                                ? Image.network(imagePath, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38, size: 50))
                                : const Icon(Icons.style, color: Colors.white38, size: 50),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E0E10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF2A2A30), width: 1.5),
                    ),
                    child: Column(
                      children: [
                        _buildDetailRow('Set', card.setName ?? 'Unknown Set'),
                        const Divider(color: Color(0xFF2A2A30), height: 16),
                        _buildDetailRow('Collector No.', card.collectorNumber ?? '---'),
                        const Divider(color: Color(0xFF2A2A30), height: 16),
                        _buildDetailRow('Variant', card.variant),
                        const Divider(color: Color(0xFF2A2A30), height: 16),
                        _buildDetailRow('Quantity Owned', '${card.quantity}'),
                        const Divider(color: Color(0xFF2A2A30), height: 16),
                        _buildDetailRow('Market Price', '\$${card.priceUsd?.toStringAsFixed(2) ?? '0.00'}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(color: Colors.redAccent, width: 1.5),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Delete Card', style: TextStyle(fontWeight: FontWeight.bold)),
                          onPressed: () async {
                            if (card.id != null) {
                              await DatabaseHelper.instance.deleteCard(card.id!);
                            }
                            if (!modalCtx.mounted) return;
                            Navigator.pop(modalCtx);
                            _loadCards();
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.white54, fontSize: 13)),
        Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFFEAB308),
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add),
        label: const Text('Add Card', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _openManualAddDialog,
      ),
      body: SafeArea(
        child: FutureBuilder<List<CardItem>>(
          future: _cardsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting && _documentsDir == null) {
              return const Center(child: CircularProgressIndicator(color: Color(0xFFEAB308)));
            }

            final cards = snapshot.data ?? [];
            final totalValue = cards.fold<double>(0.0, (sum, c) => sum + ((c.priceUsd ?? 0.0) * c.quantity));
            final totalOwned = cards.fold<int>(0, (sum, c) => sum + c.quantity);
            final uniqueCount = cards.length;
            final setsCount = cards.map((c) => c.setName).where((s) => s != null && s.isNotEmpty).toSet().length;

            CardItem? mostValuable;
            if (cards.isNotEmpty) {
              mostValuable = cards.reduce((curr, next) => (curr.priceUsd ?? 0.0) > (next.priceUsd ?? 0.0) ? curr : next);
            }

            final setNames = <String>['All Sets', ...cards.map((c) => c.setName ?? 'Unknown Set').where((s) => s.isNotEmpty).toSet()];
            final filteredCards = _selectedSetFilter == 'All Sets'
                ? cards
                : cards.where((c) => (c.setName ?? 'Unknown Set') == _selectedSetFilter).toList();

            final activePoint = _scrubbedIndex != null ? _chartData[_scrubbedIndex!] : _chartData.last;
            final displayDate = activePoint['date'] as String;

            return CustomScrollView(
              slivers: [
                // Header: Total Portfolio Value & Return Badge
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'PORTFOLIO VALUE',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '\$${totalValue.toStringAsFixed(2)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 32,
                                fontWeight: FontWeight.w900,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF22C55E).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFF22C55E), width: 1.0),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.arrow_upward, color: Color(0xFF22C55E), size: 14),
                              SizedBox(width: 4),
                              Text(
                                r'Verified Collection',
                                style: TextStyle(
                                  color: Color(0xFF22C55E),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Two-Row 3-Column Summary Stat Grid
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFF242426), width: 1.5),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _buildStatItem('UNIQUE', '$uniqueCount', Colors.white),
                              _buildDivider(),
                              _buildStatItem('TOTAL', '$totalOwned', const Color(0xFFEAB308)),
                              _buildDivider(),
                              _buildStatItem('SETS', '$setsCount', Colors.white70),
                            ],
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 10),
                            child: Divider(color: Color(0xFF242426), height: 1),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _buildStatItem('VALUATION', '\$${totalValue.toStringAsFixed(2)}', const Color(0xFF22C55E)),
                              _buildDivider(),
                              _buildStatItem('STATUS', cards.isEmpty ? 'EMPTY' : 'ACTIVE', const Color(0xFFEAB308)),
                              _buildDivider(),
                              _buildStatItem('SYNCED', 'TCGdex', Colors.white54),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Interactive Price History Chart Section
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF242426), width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                displayDate,
                                style: const TextStyle(color: Colors.white54, fontSize: 12, fontFamily: 'monospace'),
                              ),
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF242426),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: _timeframes.map((tf) {
                                    final isSelected = _selectedTimeframe == tf;
                                    return GestureDetector(
                                      onTap: () => setState(() => _selectedTimeframe = tf),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: isSelected ? const Color(0xFFEAB308) : Colors.transparent,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          tf,
                                          style: TextStyle(
                                            color: isSelected ? Colors.black : Colors.white70,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 180,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                return GestureDetector(
                                  onPanUpdate: (details) {
                                    final box = context.findRenderObject() as RenderBox?;
                                    if (box == null) return;
                                    final localPos = box.globalToLocal(details.globalPosition);
                                    final x = localPos.dx.clamp(0.0, constraints.maxWidth);
                                    final index = ((x / constraints.maxWidth) * (_chartData.length - 1)).round().clamp(0, _chartData.length - 1);
                                    setState(() => _scrubbedIndex = index);
                                  },
                                  onPanEnd: (_) => setState(() => _scrubbedIndex = null),
                                  onTapDown: (details) {
                                    final x = details.localPosition.dx.clamp(0.0, constraints.maxWidth);
                                    final index = ((x / constraints.maxWidth) * (_chartData.length - 1)).round().clamp(0, _chartData.length - 1);
                                    setState(() => _scrubbedIndex = index);
                                  },
                                  onTapUp: (_) => setState(() => _scrubbedIndex = null),
                                  child: CustomPaint(
                                    size: Size(constraints.maxWidth, 180),
                                    painter: _PortfolioChartPainter(
                                      data: _chartData,
                                      scrubbedIndex: _scrubbedIndex,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Highlights Row
                if (mostValuable != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildHighlightCard(
                              title: 'MOST VALUABLE',
                              name: mostValuable.name,
                              price: '\$${mostValuable.priceUsd?.toStringAsFixed(2) ?? '0.00'}',
                              imagePath: mostValuable.localImagePath,
                              documentsDir: _documentsDir,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _buildHighlightCard(
                              title: 'TOTAL SCANNED',
                              name: '${cards.length} Unique Cards',
                              price: '$totalOwned Total Owned',
                              badgeText: 'Active',
                              imagePath: cards.first.localImagePath,
                              documentsDir: _documentsDir,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Set Filter Chips Horizontal Scroll
                if (cards.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: SizedBox(
                        height: 40,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: setNames.length,
                          itemBuilder: (context, index) {
                            final filter = setNames[index];
                            final isSelected = _selectedSetFilter == filter;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: GestureDetector(
                                onTap: () => setState(() => _selectedSetFilter = filter),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isSelected ? const Color(0xFFEAB308) : const Color(0xFF1C1C1E),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: isSelected ? const Color(0xFFEAB308) : const Color(0xFF242426),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Text(
                                    filter,
                                    style: TextStyle(
                                      color: isSelected ? Colors.black : Colors.white70,
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                // 2-Column Card Grid
                cards.isEmpty
                    ? SliverFillRemaining(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.style_outlined, color: Colors.white38, size: 64),
                                const SizedBox(height: 16),
                                const Text(
                                  'No Scanned Cards Yet',
                                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Use the continuous scanner to scan and track your trading card collection.',
                                  style: TextStyle(color: Colors.white70, fontSize: 14),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 20),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFFEAB308),
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                  ),
                                  onPressed: () => MainShell.navigateToTab(context, 1),
                                  child: const Text('Start Scanning', style: TextStyle(fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverGrid(
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            childAspectRatio: 0.55,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final card = filteredCards[index];
                              String imagePath = card.localImagePath;
                              if (_documentsDir != null && !imagePath.startsWith('/') && !imagePath.startsWith('http')) {
                                imagePath = '${_documentsDir!.path}/$imagePath';
                              }

                              return GestureDetector(
                                onTap: () => _showCardDetailModal(card, imagePath),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1C1C1E),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: const Color(0xFF242426), width: 1.5),
                                  ),
                                  child: Stack(
                                    children: [
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(
                                            child: Center(
                                              child: Padding(
                                                padding: const EdgeInsets.all(4),
                                                child: ClipRRect(
                                                  borderRadius: BorderRadius.circular(8),
                                                  child: imagePath.startsWith('/') && File(imagePath).existsSync()
                                                      ? Image.file(File(imagePath), fit: BoxFit.cover)
                                                      : imagePath.startsWith('http')
                                                          ? Image.network(imagePath, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38, size: 40))
                                                          : const Icon(Icons.style, color: Colors.white38, size: 40),
                                                ),
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  card.name,
                                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 4),
                                                Row(
                                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                  children: [
                                                    Text(
                                                      card.collectorNumber != null ? 'No. ${card.collectorNumber}' : (card.setName ?? 'Card'),
                                                      style: const TextStyle(color: Colors.white54, fontSize: 11, fontFamily: 'monospace'),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                    Text(
                                                      '\$${card.priceUsd?.toStringAsFixed(2) ?? '0.00'}',
                                                      style: const TextStyle(
                                                        color: Color(0xFF22C55E),
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 13,
                                                        fontFamily: 'monospace',
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (card.quantity > 1)
                                        Positioned(
                                          top: 8,
                                          right: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEAB308),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              'x${card.quantity}',
                                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                            childCount: filteredCards.length,
                          ),
                        ),
                      ),
                const SliverToBoxAdapter(child: SizedBox(height: 30)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildStatItem(String label, String value, Color valueColor) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.0),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: 16,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }

  Widget _buildDivider() {
    return Container(width: 1, height: 28, color: const Color(0xFF242426));
  }

  Widget _buildHighlightCard({required String title, required String name, required String price, String? badgeText, required String imagePath, Directory? documentsDir}) {
    String resolvedPath = imagePath;
    if (documentsDir != null && !resolvedPath.startsWith('/') && !resolvedPath.startsWith('http')) {
      resolvedPath = '${documentsDir.path}/$resolvedPath';
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF242426), width: 1.5),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 36,
              height: 50,
              child: resolvedPath.startsWith('/') && File(resolvedPath).existsSync()
                  ? Image.file(File(resolvedPath), fit: BoxFit.cover)
                  : resolvedPath.startsWith('http')
                      ? Image.network(resolvedPath, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38))
                      : const Icon(Icons.style, color: Colors.white38),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Color(0xFFEAB308), fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.8),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      price,
                      style: const TextStyle(color: Colors.white70, fontSize: 11, fontFamily: 'monospace'),
                    ),
                    if (badgeText != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        badgeText,
                        style: const TextStyle(color: Color(0xFF22C55E), fontSize: 10, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PortfolioChartPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final int? scrubbedIndex;

  _PortfolioChartPainter({required this.data, this.scrubbedIndex});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    final paintLine = Paint()
      ..color = const Color(0xFF22C55E)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final paintGradient = Paint()
      ..shader = LinearGradient(
        colors: [const Color(0xFF22C55E).withValues(alpha: 0.3), const Color(0xFF22C55E).withValues(alpha: 0.0)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final values = data.map((e) => e['value'] as double).toList();
    final minVal = values.reduce(math.min) * 0.98;
    final maxVal = values.reduce(math.max) * 1.02;
    final range = maxVal - minVal == 0 ? 1.0 : maxVal - minVal;

    final points = <Offset>[];
    for (int i = 0; i < data.length; i++) {
      final x = (i / (data.length - 1)) * size.width;
      final y = size.height - ((values[i] - minVal) / range) * (size.height - 20) - 10;
      points.add(Offset(x, y));
    }

    final path = Path();
    final fillPath = Path();

    path.moveTo(points.first.dx, points.first.dy);
    fillPath.moveTo(points.first.dx, size.height);
    fillPath.lineTo(points.first.dx, points.first.dy);

    for (int i = 0; i < points.length - 1; i++) {
      final p1 = points[i];
      final p2 = points[i + 1];
      final controlPoint1 = Offset(p1.dx + (p2.dx - p1.dx) / 2, p1.dy);
      final controlPoint2 = Offset(p1.dx + (p2.dx - p1.dx) / 2, p2.dy);
      path.cubicTo(controlPoint1.dx, controlPoint1.dy, controlPoint2.dx, controlPoint2.dy, p2.dx, p2.dy);
      fillPath.cubicTo(controlPoint1.dx, controlPoint1.dy, controlPoint2.dx, controlPoint2.dy, p2.dx, p2.dy);
    }

    fillPath.lineTo(points.last.dx, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, paintGradient);
    canvas.drawPath(path, paintLine);

    // Draw ScrubbingIntent / Scrubbing Indicator
    if (scrubbedIndex != null && scrubbedIndex! < points.length) {
      final p = points[scrubbedIndex!];
      final paintDash = Paint()
        ..color = const Color(0xFFEAB308)
        ..strokeWidth = 1.5;

      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), paintDash);

      final paintPoint = Paint()..color = const Color(0xFFEAB308);
      canvas.drawCircle(p, 5, paintPoint);
      canvas.drawCircle(p, 3, Paint()..color = Colors.black);
    }
  }

  @override
  bool shouldRepaint(covariant _PortfolioChartPainter oldDelegate) {
    return oldDelegate.scrubbedIndex != scrubbedIndex || oldDelegate.data != data;
  }
}
