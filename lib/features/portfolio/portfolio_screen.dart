import 'dart:math' as math;
import 'package:flutter/material.dart';

class PortfolioScreen extends StatefulWidget {
  const PortfolioScreen({super.key});

  @override
  State<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends State<PortfolioScreen> {
  String _selectedTimeframe = '1M';
  String _selectedSetFilter = 'All Sets';
  int? _scrubbedIndex;

  final List<String> _timeframes = ['1W', '1M', '3M', '1Y', 'ALL'];
  final List<String> _setFilters = ['All Sets', 'Base Set', 'Evolving Skies', 'Team Up', '151', 'Celebrations'];

  final List<Map<String, dynamic>> _chartData = [
    {'date': 'Oct 1', 'value': 5200.0},
    {'date': 'Oct 8', 'value': 5350.0},
    {'date': 'Oct 15', 'value': 5310.0},
    {'date': 'Oct 22', 'value': 5500.0},
    {'date': 'Oct 29', 'value': 5680.0},
    {'date': 'Nov 5', 'value': 5820.0},
    {'date': 'Nov 12', 'value': 5790.0},
    {'date': 'Nov 19', 'value': 6010.0},
    {'date': 'Nov 26', 'value': 6152.91},
  ];

  final List<Map<String, dynamic>> _collectionCards = [
    {
      'name': 'Charizard VMAX (Rainbow)',
      'set': 'Champion\'s Path',
      'number': '074/073',
      'price': 245.50,
      'variant': 'Holofoil',
      'image': 'https://images.tcgdex.net/en/swsh/swsh3.5/VMAX/high.webp',
    },
    {
      'name': 'Pikachu (151 Illustration)',
      'set': 'Scarlet & Violet: 151',
      'number': '173/165',
      'price': 115.00,
      'variant': 'Secret Rare',
      'image': 'https://images.tcgdex.net/en/sv/sv3.5/173/high.webp',
    },
    {
      'name': 'Umbreon VMAX (Alt Art)',
      'set': 'Evolving Skies',
      'number': '215/203',
      'price': 680.00,
      'variant': 'Alternate Art',
      'image': 'https://images.tcgdex.net/en/swsh/swsh7/215/high.webp',
    },
    {
      'name': 'Rayquaza VMAX',
      'set': 'Evolving Skies',
      'number': '218/203',
      'price': 310.00,
      'variant': 'Secret Rare',
      'image': 'https://images.tcgdex.net/en/swsh/swsh7/218/high.webp',
    },
    {
      'name': 'Mewtwo VSTAR',
      'set': 'Crown Zenith',
      'number': 'GG44/GG70',
      'price': 72.50,
      'variant': 'Galarian Gallery',
      'image': 'https://images.tcgdex.net/en/swsh/swsh12.5/GG44/high.webp',
    },
    {
      'name': 'Giratina V',
      'set': 'Lost Origin',
      'number': '186/196',
      'price': 295.00,
      'variant': 'Alternate Art',
      'image': 'https://images.tcgdex.net/en/swsh/swsh11/186/high.webp',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final activePoint = _scrubbedIndex != null ? _chartData[_scrubbedIndex!] : _chartData.last;
    final displayValue = (activePoint['value'] as double);
    final displayDate = activePoint['date'] as String;

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: CustomScrollView(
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
                          '\$${displayValue.toStringAsFixed(2)}',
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
                            '+18.4% (+\$958.20)',
                            style: TextStyle(
                              color: Color(0xFF22C55E),
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              fontFamily: 'monospace',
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
                      // Top Row: RAW, GRADED, SEALED
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildStatItem('RAW', '142', Colors.white),
                          _buildDivider(),
                          _buildStatItem('GRADED', '28', const Color(0xFFEAB308)),
                          _buildDivider(),
                          _buildStatItem('SEALED', '4', Colors.white70),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(color: Color(0xFF242426), height: 1),
                      ),
                      // Bottom Row: CARDS, SETS, TODAY
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildStatItem('CARDS', '170', Colors.white),
                          _buildDivider(),
                          _buildStatItem('SETS', '12', Colors.white),
                          _buildDivider(),
                          _buildStatItem('TODAY', '+\$142.50', const Color(0xFF22C55E)),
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
                          // Timeframe Selector Tabs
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
                      // Interactive Chart Painter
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

            // Highlights Row (Most Valuable & Trending Up)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildHighlightCard(
                        title: 'MOST VALUABLE',
                        name: 'Charizard VMAX',
                        price: '\$245.50',
                        image: 'https://images.tcgdex.net/en/swsh/swsh3.5/VMAX/high.webp',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildHighlightCard(
                        title: 'TRENDING UP',
                        name: 'Umbreon VMAX',
                        price: '\$680.00',
                        badgeText: '+18.4%',
                        image: 'https://images.tcgdex.net/en/swsh/swsh7/215/high.webp',
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Set Filter Chips Horizontal Scroll
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: SizedBox(
                  height: 40,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _setFilters.length,
                    itemBuilder: (context, index) {
                      final filter = _setFilters[index];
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
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 0.65,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final card = _collectionCards[index];
                    return Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFF242426), width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Stack(
                              children: [
                                Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.network(
                                        card['image'] as String,
                                        fit: BoxFit.contain,
                                        errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38, size: 40),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF000000).withValues(alpha: 0.8),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFF242426)),
                                    ),
                                    child: Text(
                                      card['variant'] as String,
                                      style: const TextStyle(
                                        color: Color(0xFFEAB308),
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  card['name'] as String,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      card['number'] as String,
                                      style: const TextStyle(color: Colors.white54, fontSize: 11, fontFamily: 'monospace'),
                                    ),
                                    Text(
                                      '\$${(card['price'] as double).toStringAsFixed(2)}',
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
                    );
                  },
                  childCount: _collectionCards.length,
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 30)),
          ],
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

  Widget _buildHighlightCard({required String title, required String name, required String price, String? badgeText, required String image}) {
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
              child: Image.network(image, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38)),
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

    // Draw Scrubbing Indicator
    if (scrubbedIndex != null && scrubbedIndex! < points.length) {
      final p = points[scrubbedIndex!];
      final paintDash = Paint()
        ..color = const Color(0xFFEAB308)
        ..strokeWidth = 1.5;

      // Draw vertical dashed/solid line
      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), paintDash);

      // Draw glowing point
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
