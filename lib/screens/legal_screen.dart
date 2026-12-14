import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart' show showLicensePage;

import '../core/app_theme.dart';
import '../legal/legal_texts.dart';

class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.groupedBackground,
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Legal & Terms'),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _section('Unofficial Notice', LegalTexts.unofficialNotice),
            _section(LegalTexts.termsOfUseTitle, LegalTexts.termsOfUse),
            _section(LegalTexts.privacyPolicyTitle, LegalTexts.privacyPolicy),
            _section(LegalTexts.attributionTitle, LegalTexts.attributionBody),
            CupertinoButton.filled(
              onPressed: () => showLicensePage(context: context),
              child: const Text(LegalTexts.licensesButtonLabel),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, String body) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: AppTheme.headline),
      const SizedBox(height: 8),
      Text(body, style: AppTheme.body),
      const SizedBox(height: 24),
    ],
  );
}
