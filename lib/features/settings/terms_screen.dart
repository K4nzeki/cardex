import 'package:flutter/material.dart';

class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('Terms of Use'),
        backgroundColor: const Color(0xFF121212),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: const [
          Text(
            'Cardex Terms of Use',
            style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 6),
          Text('Effective December 12, 2026', style: TextStyle(color: Colors.white54, fontSize: 13)),
          SizedBox(height: 20),
          Text(
            'By using Cardex, you agree to these terms. If you do not agree, do not use the app.',
            style: TextStyle(color: Colors.white70, height: 1.5),
          ),
          SizedBox(height: 20),
          _TermsSection(
            title: 'Using Cardex',
            body: 'Cardex is a personal Pokémon card collection, scanning, and cataloguing tool. Use it lawfully and do not misuse the app or attempt to disrupt its operation. You are responsible for the information you enter and for checking that card matches are correct.',
          ),
          _TermsSection(
            title: 'Your data and backups',
            body: 'Collection and profile data are stored on your device. Cardex does not provide user accounts or cloud synchronization. You are responsible for keeping your device and exported backups safe. Uninstalling the app or clearing its data may remove information stored on the device.',
          ),
          _TermsSection(
            title: 'Camera and online services',
            body: 'Camera access is used for card scanning. If a build enables the remote vision fallback, a downscaled camera frame may be sent to the service configured for that build to extract card text. Card lookups and images may be provided by TCGdex, and exchange rates by Frankfurter. These services are operated by third parties and may process requests under their own terms and privacy practices.',
          ),
          _TermsSection(
            title: 'Card information and estimates',
            body: 'Card details, exchange rates, and portfolio values are provided for convenience and may be incomplete, delayed, or inaccurate. Portfolio values are estimates, not offers to buy or sell, financial advice, or a guarantee of market value. Verify information independently before relying on it.',
          ),
          _TermsSection(
            title: 'Intellectual property',
            body: 'Pokémon and related names, characters, and artwork are the property of their respective owners. Cardex is an independent fan-made app and is not affiliated with, endorsed by, or sponsored by Nintendo, Creatures Inc., Game Freak, or The Pokémon Company. Third-party content remains subject to its owners’ rights.',
          ),
          _TermsSection(
            title: 'Availability and liability',
            body: 'The app and third-party services are provided on an “as available” basis. To the extent permitted by applicable law, no warranties are made regarding uninterrupted service or the accuracy of results. Nothing in these terms excludes rights or liability that cannot legally be excluded.',
          ),
          _TermsSection(
            title: 'Changes',
            body: 'These terms may be updated when the app or its services change. The effective date above identifies the current version. Continued use after an update means you accept the revised terms.',
          ),
        ],
      ),
    );
  }
}

class _TermsSection extends StatelessWidget {
  const _TermsSection({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(color: Color(0xFFEAB308), fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(body, style: const TextStyle(color: Colors.white70, height: 1.5)),
        ],
      ),
    );
  }
}
