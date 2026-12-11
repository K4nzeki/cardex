import 'package:flutter/material.dart';
import '../../data/db/database_helper.dart';

class WishlistScreen extends StatefulWidget {
  const WishlistScreen({super.key});

  @override
  State<WishlistScreen> createState() => _WishlistScreenState();
}

class _WishlistScreenState extends State<WishlistScreen> {
  late Future<List<Map<String, dynamic>>> _wishlistFuture;

  @override
  void initState() {
    super.initState();
    _loadWishlist();
  }

  void _loadWishlist() {
    setState(() {
      _wishlistFuture = DatabaseHelper.instance.getWishlistCards();
    });
  }

  void _showAddTargetCardDialog() {
    final nameController = TextEditingController();
    final setController = TextEditingController();
    final numberController = TextEditingController();
    final priceController = TextEditingController();

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Add Target Card (Wishlist)',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Card Name (e.g. Lugia V Alt Art)',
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
                    labelText: 'Set Name (e.g. Silver Tempest)',
                    labelStyle: TextStyle(color: Colors.white54),
                    enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: numberController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Collector Number (e.g. 186/195)',
                    labelStyle: TextStyle(color: Colors.white54),
                    enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: priceController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Target Price USD (e.g. 145.00)',
                    labelStyle: TextStyle(color: Colors.white54),
                    enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEAB308),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;

                    final setName = setController.text.trim();
                    final number = numberController.text.trim();
                    final price = double.tryParse(priceController.text.trim()) ?? 0.0;
                    final cardId = 'wish_${DateTime.now().millisecondsSinceEpoch}';

                    await DatabaseHelper.instance.insertWishlistCard({
                      'card_id': cardId,
                      'name': name,
                      'set_name': setName.isNotEmpty ? setName : 'Custom Set',
                      'collector_number': number.isNotEmpty ? number : '000/000',
                      'price_usd': price,
                      'image_url': 'https://images.tcgdex.net/en/swsh/swsh12/186/high.webp',
                      'added_at': DateTime.now().millisecondsSinceEpoch,
                    });

                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      _loadWishlist();
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text('Added "$name" to target cards!')),
                      );
                    }
                  },
                  child: const Text('Save to Target Cards', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ],
            ),
          ),
        );
      },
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
        label: const Text('Add Target Card', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _showAddTargetCardDialog,
      ),
      body: SafeArea(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _wishlistFuture,
          builder: (context, snapshot) {
            final wishlistCards = snapshot.data ?? [];

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WISHLIST',
                            style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.5),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Target Cards',
                            style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1C1C1E),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFF242426), width: 1.5),
                        ),
                        child: Text(
                          '${wishlistCards.length} items',
                          style: const TextStyle(color: Color(0xFFEAB308), fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: wishlistCards.isEmpty
                      ? const Center(
                          child: Text(
                            'No target cards in wishlist.\nTap "+ Add Target Card" to track cards!',
                            style: TextStyle(color: Colors.white54, fontSize: 14),
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: wishlistCards.length,
                          itemBuilder: (context, index) {
                            final item = wishlistCards[index];
                            final id = item['id'] as int?;
                            final name = item['name'] as String? ?? 'Unknown';
                            final setName = item['set_name'] as String? ?? 'Set';
                            final number = item['collector_number'] as String? ?? '---';
                            final price = (item['price_usd'] as num?)?.toDouble() ?? 0.0;
                            final image = item['image_url'] as String? ?? '';

                            return Dismissible(
                              key: Key('wish_${id ?? index}'),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                decoration: BoxDecoration(
                                  color: Colors.redAccent,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Icon(Icons.delete, color: Colors.white),
                              ),
                              onDismissed: (_) async {
                                if (id != null) {
                                  await DatabaseHelper.instance.deleteWishlistCard(id);
                                  _loadWishlist();
                                }
                              },
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 12),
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
                                        width: 44,
                                        height: 60,
                                        child: image.isNotEmpty
                                            ? Image.network(
                                                image,
                                                fit: BoxFit.cover,
                                                errorBuilder: (c, e, s) => const Icon(Icons.style, color: Colors.white38),
                                              )
                                            : const Icon(Icons.style, color: Colors.white38),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '$setName • No. $number',
                                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '\$${price.toStringAsFixed(2)}',
                                          style: const TextStyle(
                                            color: Color(0xFF22C55E),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEAB308).withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: const Text(
                                            'Tracking',
                                            style: TextStyle(color: Color(0xFFEAB308), fontSize: 10, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
