import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart' show CircleAvatar;

import '../core/app_theme.dart';
import '../models/card_model.dart';
import '../services/appearance_service.dart';
import '../services/profile_service.dart';
import '../widgets/variant_tile.dart';
import 'legal_screen.dart';

/// Settings screen: profile + appearance, with the removed
/// pack-download / offline-image / pricing-API controls gone.
///
/// Dark Mode is a Light / Dark / System segmented control persisted
/// in the SQLite `app_settings` table (see [AppearanceService]).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _nameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _nameController.text = ProfileService.instance.displayName;
    ProfileService.instance.revision.addListener(_onProfileChanged);
    AppearanceService.instance.modeListenable.addListener(_onModeChanged);
  }

  @override
  void dispose() {
    ProfileService.instance.revision.removeListener(_onProfileChanged);
    AppearanceService.instance.modeListenable.removeListener(_onModeChanged);
    _nameController.dispose();
    super.dispose();
  }

  void _onProfileChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onModeChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pickAvatar() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Choose avatar image',
      type: FileType.image,
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    await ProfileService.instance.setAvatarFromSource(path);
  }

  @override
  Widget build(BuildContext context) {
    final profile = ProfileService.instance;
    final mode = AppearanceService.instance.mode;
    final avatarPath = profile.avatarPath;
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

            // ---- Profile ----
            const Text('PROFILE', style: AppTheme.eyebrow),
            const SizedBox(height: 8),
            Container(
              decoration: AppTheme.cardSurface(radius: 12),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: AppTheme.brandIndigoMuted,
                          backgroundImage:
                              avatarPath != null &&
                                  File(avatarPath).existsSync()
                              ? FileImage(File(avatarPath))
                              : null,
                          child: avatarPath == null
                              ? const Icon(
                                  CupertinoIcons.person_fill,
                                  color: AppTheme.brandIndigo,
                                )
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                profile.displayName.isEmpty
                                    ? 'Profile'
                                    : profile.displayName,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                profile.displayName.isEmpty
                                    ? 'Set a display name for this device'
                                    : 'Saved on this device only',
                                style: AppTheme.subhead,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                    child: CupertinoTextField(
                      controller: _nameController,
                      placeholder: 'Display name',
                      autocorrect: false,
                      onSubmitted: (v) =>
                          ProfileService.instance.setDisplayName(v),
                      onEditingComplete: () => ProfileService.instance
                          .setDisplayName(_nameController.text),
                    ),
                  ),
                  _row('Choose avatar', _pickAvatar),
                  _row(
                    'Default variant when adding',
                    null,
                    trailing: CupertinoButton(
                      padding: EdgeInsets.zero,
                      child: Text(
                        profile.defaultVariant == null
                            ? 'Card default'
                            : variantDisplayLabel(
                                CardVariant.fromDbKey(profile.defaultVariant!),
                              ),
                        style: AppTheme.subhead.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () => _pickDefaultVariant(context),
                    ),
                  ),
                  _row(
                    'Currency display',
                    null,
                    trailing: CupertinoButton(
                      padding: EdgeInsets.zero,
                      child: Text(
                        profile.currency,
                        style: AppTheme.subhead.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () => _pickCurrency(context),
                    ),
                    last: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            // ---- Appearance / Dark Mode ----
            const Text('APPEARANCE', style: AppTheme.eyebrow),
            const SizedBox(height: 8),
            Container(
              decoration: AppTheme.cardSurface(radius: 12),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Dark Mode',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Choose Light, Dark, or follow your system.',
                    style: AppTheme.subhead,
                  ),
                  const SizedBox(height: 12),
                  CupertinoSlidingSegmentedControl<AppearanceMode>(
                    groupValue: mode,
                    children: const {
                      AppearanceMode.light: Text('Light'),
                      AppearanceMode.dark: Text('Dark'),
                      AppearanceMode.system: Text('System'),
                    },
                    onValueChanged: (m) {
                      if (m != null) {
                        AppearanceService.instance.setMode(m);
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            // ---- Legal & Terms ----
            const Text('LEGAL', style: AppTheme.eyebrow),
            const SizedBox(height: 8),
            Container(
              decoration: AppTheme.cardSurface(radius: 12),
              child: _row(
                'Legal & Terms',
                () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(builder: (_) => const LegalScreen()),
                ),
                trailing: const Icon(
                  CupertinoIcons.chevron_right,
                  size: 16,
                  color: AppTheme.tertiaryLabel,
                ),
                last: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDefaultVariant(BuildContext context) async {
    final current = ProfileService.instance.defaultVariant;
    final picked = await _showPicker<String>(
      context,
      title: 'Default variant when adding',
      options: [
        (null, 'Card default'),
        for (final v in CardVariant.values) (v.dbKey, variantDisplayLabel(v)),
      ],
      selected: current,
    );
    await ProfileService.instance.setDefaultVariant(picked);
  }

  Future<void> _pickCurrency(BuildContext context) async {
    final picked = await _showPicker<String>(
      context,
      title: 'Currency display',
      options: const [('USD', 'USD'), ('EUR', 'EUR')],
      selected: ProfileService.instance.currency,
    );
    if (picked != null) {
      await ProfileService.instance.setCurrency(picked);
    }
  }

  Future<T?> _showPicker<T>(
    BuildContext context, {
    required String title,
    required List<(T?, String)> options,
    required T? selected,
  }) async {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (popupContext) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          for (final (value, label) in options)
            CupertinoActionSheetAction(
              isDefaultAction: value == selected,
              onPressed: () => Navigator.of(popupContext).pop(value),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (value == selected) ...[
                    const Icon(CupertinoIcons.checkmark, size: 16),
                    const SizedBox(width: 6),
                  ],
                  Text(label),
                ],
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(popupContext).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  Widget _row(
    String title,
    VoidCallback? onPressed, {
    bool destructive = false,
    bool last = false,
    Widget? trailing,
  }) {
    // ignore: unused_element
    bool _ = destructive;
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
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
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
            ?trailing,
          ],
        ),
      ),
    );
  }
}
