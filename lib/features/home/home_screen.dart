import 'package:flutter/material.dart';
import '../../main.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final marketMovers = [
      {
        'rank': 1,
        'name': 'Charizard VMAX (Rainbow)',
        'set': 'Champion\'s Path',
        'price': 245.50,
        'change': '+18.4%',
        'isPositive': true,
        'image': 'https://images.tcgdex.net/en/swsh/swsh3.5/VMAX/high.webp',
      },
      {
        'rank': 2,
        'name': 'Pikachu Illustrator',
        'set': 'CoroCoro Promo',
        'price': 4250.00,
        'change': '+12.1%',
        'isPositive': true,
        'image': 'https://images.tcgdex.net/en/base/base1/58/high.webp',
      },
      {
        'rank': 3,
        'name': 'Umbreon VMAX (Alternate Art)',
        'set': 'Evolving Skies',
        'price': 680.00,
        'change': '+9.8%',
        'isPositive': true,
        'image': 'https://images.tcgdex.net/en/swsh/swsh7/215/high.webp',
      },
      {
        'rank': 4,
        'name': 'Lugia ex',
        'set': 'Neo Genesis',
        'price': 185.25,
        'change': '-2.4%',
        'isPositive': false,
        'image': 'https://images.tcgdex.net/en/neo/neo1/9/high.webp',
      },
      {
        'rank': 5,
        'name': 'Rayquaza VMAX',
        'set': 'Evolving Skies',
        'price': 310.00,
        'change': '+6.5%',
        'isPositive': true,
        'image': 'https://images.tcgdex.net/en/swsh/swsh7/218/high.webp',
      },
    ];

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // App Bar / Top Section
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAB308),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Center(
                        child: Icon(Icons.style, color: Colors.black, size: 20),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'CARDEX',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                            letterSpacing: 1.2,
                          ),
                        ),
                        Text(
                          'Market & Collection Feed',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFF242426), width: 1.5),
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.notifications_outlined, color: Colors.white70, size: 20),
                        onPressed: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Top Search Bar with Quick-Filter Icon
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1C1C1E),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF242426), width: 1.5),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.search, color: Colors.white54, size: 20),
                            SizedBox(width: 12),
                            Text(
                              'Search cards, sets, or trainers...',
                              style: TextStyle(color: Colors.white54, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      height: 48,
                      width: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF242426), width: 1.5),
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.tune, color: Color(0xFFEAB308), size: 20),
                        onPressed: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // High-Contrast "Scan a Card" Banner Card
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: GestureDetector(
                  onTap: () => MainShell.navigateToTab(context, 1),
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1C1C1E), Color(0xFF242426)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFEAB308).withValues(alpha: 0.4), width: 1.5),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAB308).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(Icons.camera_alt, color: Color(0xFFEAB308), size: 28),
                        ),
                        const SizedBox(width: 16),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Identify any card instantly',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Slide cards underneath to batch scan & track prices',
                                style: TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: Colors.white54, size: 24),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Market Movers Section Header
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Market Movers',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Biggest price moves this week',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),

            // Market Movers Ranked List
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = marketMovers[index];
                  final isPositive = item['isPositive'] as bool;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C1E),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF242426), width: 1.0),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 28,
                          child: Text(
                            '#${item['rank']}',
                            style: const TextStyle(
                              color: Color(0xFFEAB308),
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 44,
                            height: 60,
                            child: Image.network(
                              item['image'] as String,
                              fit: BoxFit.cover,
                              errorBuilder: (c, e, s) => Container(
                                color: const Color(0xFF242426),
                                child: const Icon(Icons.style, color: Colors.white38, size: 20),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item['name'] as String,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item['set'] as String,
                                style: const TextStyle(color: Colors.white54, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '\$${(item['price'] as double).toStringAsFixed(2)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: (isPositive ? const Color(0xFF22C55E) : Colors.redAccent).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item['change'] as String,
                                style: TextStyle(
                                  color: isPositive ? const Color(0xFF22C55E) : Colors.redAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
                childCount: marketMovers.length,
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 30)),
          ],
        ),
      ),
    );
  }
}
