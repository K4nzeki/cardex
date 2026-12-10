import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/main.dart';

void main() {
  testWidgets('Cardex app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const CardexApp());
    expect(find.text('Pokédex Binder'), findsOneWidget);
  });
}
