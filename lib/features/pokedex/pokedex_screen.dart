import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';

class PokedexScreen extends StatefulWidget {
  const PokedexScreen({super.key});

  @override
  State<PokedexScreen> createState() => _PokedexScreenState();
}

class _PokedexScreenState extends State<PokedexScreen> {
  String _currentSort = 'newest';
  late Future<List<CardItem>> _cardsFuture;

  @override
  void initState() {
    super.initState();
    _loadCards();
  }

  void _loadCards() {
    _cardsFuture = DatabaseHelper.instance.getCards(_currentSort);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0E0E10),
      appBar: AppBar(
        backgroundColor: const Color(0xFF17171A),
        title: const Text('Pokédex Binder', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort, color: Colors.white),
            onSelected: (val) {
              setState(() {
                _currentSort = val;
                _loadCards();
              });
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'newest', child: Text('Newest First', style: TextStyle(color: _currentSort == 'newest' ? Colors.blue : Colors.black))),
              PopupMenuItem(value: 'oldest', child: Text('Oldest First', style: TextStyle(color: _currentSort == 'oldest' ? Colors.blue : Colors.black))),
              PopupMenuItem(value: 'highest_value', child: Text('Highest Value', style: TextStyle(color: _currentSort == 'highest_value' ? Colors.blue : Colors.black))),
            ],
          ),
        ],
      ),
      body: FutureBuilder<List<CardItem>>(
        future: _cardsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}', style: const TextStyle(color: Colors.red)));
          }

          final cards = snapshot.data ?? [];
          if (cards.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('No cards in your collection yet.', style: TextStyle(color: Colors.white70, fontSize: 16)),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.blue, foregroundColor: Colors.white),
                    onPressed: () {},
                    child: const Text('Scan your first card'),
                  ),
                ],
              ),
            );
          }

          final totalUnique = cards.length;
          final totalOwned = cards.fold<int>(0, (sum, item) => sum + item.quantity);
          final totalValueUsd = cards.fold<double>(0.0, (sum, item) => sum + ((item.priceUsd ?? 0.0) * item.quantity));

          return Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF17171A),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _StatItem(label: 'Unique', value: '$totalUnique'),
                    _StatItem(label: 'Total Owned', value: '$totalOwned'),
                    _StatItem(label: 'Est. Value', value: '\$${totalValueUsd.toStringAsFixed(2)}'),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    childAspectRatio: 0.7,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: cards.length,
                  itemBuilder: (context, index) {
                    final card = cards[index];
                    return FutureBuilder<Directory>(
                      future: getApplicationDocumentsDirectory(),
                      builder: (context, dirSnapshot) {
                        String imagePath = card.localImagePath;
                        if (dirSnapshot.hasData && !imagePath.startsWith('/')) {
                          imagePath = '${dirSnapshot.data!.path}/$imagePath';
                        }
                        return Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF17171A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.white24, width: 1.5),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(6.5)),
                                  child: File(imagePath).existsSync()
                                      ? Image.file(File(imagePath), fit: BoxFit.cover)
                                      : const Icon(Icons.broken_image, color: Colors.white54),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(card.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 2),
                                    Text('\$${card.priceUsd?.toStringAsFixed(2) ?? '0.00'} (${card.variant})', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  final String label;
  final String value;
  const _StatItem({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ],
    );
  }
}
