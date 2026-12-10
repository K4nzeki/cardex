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
      appBar: AppBar(
        backgroundColor: const Color(0xFF17171A),
        title: const Text('Settings', style: TextStyle(color: Colors.white)),
      ),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Currency', style: TextStyle(color: Colors.white)),
            subtitle: const Text('USD (\$)', style: TextStyle(color: Colors.white70)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white54),
            onTap: () {},
          ),
          ListTile(
            title: const Text('Export Backup', style: TextStyle(color: Colors.white)),
            subtitle: const Text('Save cards & images to ZIP', style: TextStyle(color: Colors.white70)),
            trailing: const Icon(Icons.download, color: Colors.white54),
            onTap: () => _exportBackup(context),
          ),
          ListTile(
            title: const Text('Import Backup', style: TextStyle(color: Colors.white)),
            subtitle: const Text('Restore from ZIP backup', style: TextStyle(color: Colors.white70)),
            trailing: const Icon(Icons.upload, color: Colors.white54),
            onTap: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Backup import ready via file picker integration.')),
              );
            },
          ),
        ],
      ),
    );
  }
}
