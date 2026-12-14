import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';

import '../core/app_theme.dart';
import '../services/image_pack_importer.dart';
import '../services/offline_image_store.dart';

/// Default pack download URL. Empty by default (plan rule 5): the user
/// enters a URL in the Download dialog, or fills this in at build time.
const String defaultPackUrl = '';

/// Settings screen: app settings grouped lists (plan §10 shell).
///
/// Currently hosts the offline image pack controls; new settings
/// sections should follow the same grouped-list style.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    OfflineImageStore.instance.revision.addListener(_onRevision);
  }

  @override
  void dispose() {
    OfflineImageStore.instance.revision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    if (mounted) setState(() {});
  }

  String get _statusText {
    final count = OfflineImageStore.instance.fileCount;
    return count == 0 ? 'Not installed' : '$count files';
  }

  Future<void> _importFromFile() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select image pack zip',
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    await _runWithProgress(
      title: 'Importing images',
      work: (token, onProgress) => ImagePackImporter.instance.importFromZip(
        File(path),
        onProgress: onProgress,
        cancel: token,
      ),
    );
  }

  Future<void> _downloadPack() async {
    String url = defaultPackUrl;
    if (url.isEmpty) {
      final entered = await _askUrl();
      if (entered == null || entered.isEmpty || !mounted) return;
      url = entered;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      await _showMessage('Invalid URL');
      return;
    }
    await _runWithProgress(
      title: 'Downloading pack',
      work: (token, onProgress) async {
        // Download progress first (bytes), then import progress is
        // reported through the same dialog callback by the caller.
        return ImagePackImporter.instance.downloadAndImport(
          uri,
          onDownloadProgress: (_, _) {},
          onProgress: onProgress,
          cancel: token,
        );
      },
    );
  }

  Future<String?> _askUrl() async {
    final controller = TextEditingController();
    final result = await showCupertinoDialog<String>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('Download pack'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: controller,
            placeholder: 'https://…/cardex-images-v1.zip',
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _runWithProgress({
    required String title,
    required Future<ImportResult> Function(
      CancelToken,
      void Function(int done, int total),
    )
    work,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);

    final token = CancelToken();
    final progress = ValueNotifier<String>(title);

    void onProgress(int d, int t) {
      progress.value = t > 0 ? '$title\n$d / $t files' : '$title\n$d files';
    }

    // Non-dismissible progress dialog with Cancel.
    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: ValueListenableBuilder<String>(
          valueListenable: progress,
          builder: (_, text, _) => Text(text),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: token.cancel,
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    ImportResult result;
    try {
      result = await work(token, onProgress);
    } catch (e) {
      result = ImportResult(error: e.toString());
    } finally {
      progress.dispose();
    }

    if (!mounted) return;
    Navigator.of(context).pop(); // dismiss progress dialog
    setState(() => _busy = false);

    if (token.isCanceled) {
      await _showMessage('Cancelled');
    } else if (result.error != null) {
      await _showMessage(result.error!);
    } else {
      await _showMessage(
        'Imported ${result.imported} files'
        '${result.skipped > 0 ? ', skipped ${result.skipped}' : ''}'
        '${result.rejected > 0 ? ', rejected ${result.rejected}' : ''}',
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _deleteAll() async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('Delete offline images?'),
        content: const Text(
          'All imported card images will be removed from this device.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await OfflineImageStore.instance.deleteAll();
    if (mounted) setState(() {});
  }

  Future<void> _showMessage(String message) async {
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = OfflineImageStore.instance;
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.groupedBackground,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          children: [
            const Text('SETTINGS', style: AppTheme.eyebrow),
            const SizedBox(height: 2),
            const Text('Settings', style: AppTheme.largeTitle),
            const SizedBox(height: 22),
            const Text('OFFLINE IMAGES', style: AppTheme.eyebrow),
            const SizedBox(height: 8),
            Container(
              decoration: AppTheme.cardSurface(radius: 12),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Offline images',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Offline images: $_statusText',
                          style: AppTheme.subhead.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _row('Import from file', _busy ? null : _importFromFile),
                  _row('Download pack', _busy ? null : _downloadPack),
                  _row(
                    'Delete offline images',
                    (_busy || store.fileCount == 0) ? null : _deleteAll,
                    destructive: true,
                    last: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Import all parts of the pack. Needs free space about '
                'twice the pack size while importing.',
                style: AppTheme.subhead,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    String title,
    VoidCallback? onPressed, {
    bool destructive = false,
    bool last = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(
                bottom: BorderSide(color: AppTheme.separator, width: 0.5),
              ),
      ),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        onPressed: onPressed,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 17,
              color: onPressed == null
                  ? AppTheme.tertiaryLabel
                  : destructive
                  ? AppTheme.systemRed
                  : AppTheme.systemPurple,
            ),
          ),
        ),
      ),
    );
  }
}
