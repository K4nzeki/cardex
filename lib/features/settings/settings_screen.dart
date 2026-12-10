import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../data/db/database_helper.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _exportBackup(BuildContext context) async {
    try {
      final dbCards = await DatabaseHelper.instance.getCards('newest');
      final cardsJson = jsonEncode(dbCards.map((c) => c.toMap()).toList());

      final appDir = await getApplicationDocumentsDirectory();
      final archive = Archive();

      archive.addFile(ArchiveFile('cards.json', cardsJson.length, utf8.encode(cardsJson)));

      for (final card in dbCards) {
        final file = File('${appDir.path}/${card.localImagePath}');
        if (file.existsSync()) {
          final bytes = file.readAsBytesSync();
          archive.addFile(ArchiveFile('images/${card.localImagePath}', bytes.length, bytes));
        }
      }

      final zipEncoder = ZipEncoder();
      final encodedZip = zipEncoder.encode(archive);
      if (encodedZip == null) return;

      final zipFile = File('${appDir.path}/cardex_backup.zip');
      await zipFile.writeAsBytes(encodedZip);

      await Share.shareXFiles([XFile(zipFile.path)], text: 'Cardex Backup ZIP');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0E0E10),
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFFE53935),
                border: Border(
                  bottom: BorderSide(color: Color(0xFF0E0E10), width: 2.0),
                ),
              ),
              child: Row(
                children: [
                  Image.asset('assets/logo/app_icon.png', width: 28, height: 28),
                  const SizedBox(width: 10),
                  const Text(
                    'SETTINGS',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  _SettingsCard(
                    icon: Icons.attach_money,
                    title: 'Currency',
                    subtitle: 'USD (\$)',
                    onTap: () {},
                  ),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    icon: Icons.download,
                    title: 'Export Backup',
                    subtitle: 'Save cards & images to ZIP file',
                    onTap: () => _exportBackup(context),
                  ),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    icon: Icons.upload,
                    title: 'Import Backup',
                    subtitle: 'Restore collection from ZIP backup',
                    onTap: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Backup import ready via file picker integration.')),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<_SettingsCard> createState() => _SettingsCardState();
}

class _SettingsCardState extends State<_SettingsCard> {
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
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF17171A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF2A2A30), width: 1.5),
          ),
          child: Row(
            children: [
              Icon(widget.icon, color: const Color(0xFF2196F3), size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}
