import 'package:cardex/legal/legal_texts.dart';
import 'package:cardex/screens/legal_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('legal screen contains the not-affiliated text', (tester) async {
    await tester.pumpWidget(const CupertinoApp(home: LegalScreen()));
    await tester.pump();

    expect(find.textContaining('not affiliated with'), findsOneWidget);
    expect(find.textContaining('Nintendo'), findsWidgets);
    expect(find.textContaining('Terms of Use'), findsOneWidget);
    expect(find.textContaining('Privacy Policy'), findsOneWidget);

    // Constants match the required meaning exactly.
    expect(LegalTexts.unofficialNotice, contains('unofficial'));
    expect(LegalTexts.unofficialNotice, contains('fan-made'));
    expect(LegalTexts.unofficialNotice, contains('not affiliated'));
    expect(LegalTexts.unofficialNotice, contains('The Pokémon Company'));
    expect(LegalTexts.attributionBody, contains('TCGdex'));
    expect(LegalTexts.attributionBody, contains('pokemon-tcg-data'));
  });
}
