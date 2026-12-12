import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/db/database_helper.dart';
import '../settings/settings_screen.dart';
import '../settings/terms_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _collectorName = 'Cardex Collector';
  String _collectorBio = 'Local-First Portfolio & Scanner';
  int _ownedCount = 0;
  double _totalValue = 0.0;
  int _wishlistCount = 0;

  @override
  void initState() {
    super.initState();
    _loadProfileData();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadProfileData();
  }

  Future<void> _loadProfileData() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('collector_name') ?? 'Cardex Collector';
    final bio = prefs.getString('collector_bio') ?? 'Local-First Portfolio & Scanner';

    final cards = await DatabaseHelper.instance.getCards('newest');
    final wishlist = await DatabaseHelper.instance.getWishlistCards();

    int count = 0;
    double val = 0.0;
    for (final c in cards) {
      count += c.quantity;
      val += (c.priceUsd ?? 0.0) * c.quantity;
    }

    if (mounted) {
      setState(() {
        _collectorName = name;
        _collectorBio = bio;
        _ownedCount = count;
        _totalValue = val;
        _wishlistCount = wishlist.length;
      });
    }
  }

  void _showEditProfileModal() {
    final nameController = TextEditingController(text: _collectorName);
    final bioController = TextEditingController(text: _collectorBio);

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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Edit Collector Profile',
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
                  labelText: 'Collector Name',
                  labelStyle: TextStyle(color: Colors.white54),
                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                  focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFEAB308))),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bioController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Bio / Status',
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
                  final newName = nameController.text.trim();
                  final newBio = bioController.text.trim();
                  if (newName.isEmpty) return;

                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('collector_name', newName);
                  await prefs.setString('collector_bio', newBio);

                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    _loadProfileData();
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Profile updated successfully!')),
                    );
                  }
                },
                child: const Text('Save Profile', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'PROFILE & SETTINGS',
                  style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.5),
                ),
                IconButton(
                  icon: const Icon(Icons.edit, color: Color(0xFFEAB308), size: 20),
                  onPressed: _showEditProfileModal,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFF242426), width: 1.5),
              ),
              child: Row(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAB308),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Center(
                      child: Text(
                        _collectorName.isNotEmpty ? _collectorName.substring(0, 2).toUpperCase() : 'CD',
                        style: const TextStyle(color: Colors.black, fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _collectorName,
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _collectorBio,
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Collection Stats Grid
            const Text(
              'COLLECTION STATS',
              style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildStatCard('Owned Cards', '$_ownedCount', Icons.style, const Color(0xFFEAB308)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildStatCard('Portfolio Value', '\$${_totalValue.toStringAsFixed(2)}', Icons.attach_money, const Color(0xFF7CFFB2)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildStatCard('Target Cards', '$_wishlistCount', Icons.bookmark, Colors.purpleAccent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildStatCard('Sync Status', 'Up-to-Date', Icons.cloud_done, Colors.blueAccent),
                ),
              ],
            ),
            const SizedBox(height: 24),

            const Text(
              'PREFERENCES & MANAGEMENT',
              style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2),
            ),
            const SizedBox(height: 12),
            _buildSettingTile(Icons.currency_exchange, 'Currency', 'USD (\$)', () {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Currency is set to USD (\$)')));
            }),
            _buildSettingTile(Icons.cloud_sync, 'TCGdex Market Sync', 'Automatic sync enabled', () {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('TCGdex market prices are up to date!')));
            }),
            _buildSettingTile(Icons.storage, 'Backup & Data Management', 'Export ZIP backup or inspect database', () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
            }),
            _buildSettingTile(Icons.gavel_outlined, 'Terms of Use', 'Review Cardex terms and disclaimers', () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const TermsScreen()));
            }),
            _buildSettingTile(Icons.info_outline, 'About Cardex', 'v1.1.0+3 (Local-First)', () {
              showAboutDialog(
                context: context,
                applicationName: 'Cardex',
                applicationVersion: '1.1.0+3',
                applicationLegalese: '© 2026 Cardex Mobile. Local-First Pokémon Card Scanner & Pokédex.',
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard(String title, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF242426), width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingTile(IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF242426), width: 1.0),
      ),
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFFEAB308)),
        title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
        onTap: onTap,
      ),
    );
  }
}
