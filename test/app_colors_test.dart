import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/core/app_theme.dart';
import 'package:cardex/core/app_colors.dart';

void main() {
  testWidgets('AppColors and ResolveColorX work correctly in light and dark modes', (tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        theme: AppTheme.cupertinoTheme(Brightness.dark),
        home: Builder(
          builder: (context) {
            final textCol = context.rc(AppTheme.textPrimary);
            final surfaceCol = context.rc(AppTheme.surface);
            final style = AppTheme.title.r(context);

            expect(textCol.toARGB32(), const Color(0xFFFFFFFF).toARGB32());
            expect(surfaceCol.toARGB32(), const Color(0xFF1C1C1E).toARGB32());
            expect(style.color?.toARGB32(), const Color(0xFFFFFFFF).toARGB32());
            return Container();
          },
        ),
      ),
    );

    await tester.pumpWidget(
      CupertinoApp(
        theme: AppTheme.cupertinoTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            final textCol = context.rc(AppTheme.textPrimary);
            final surfaceCol = context.rc(AppTheme.surface);
            final style = AppTheme.title.r(context);

            expect(textCol.toARGB32(), const Color(0xFF000000).toARGB32());
            expect(surfaceCol.toARGB32(), const Color(0xFFFFFFFF).toARGB32());
            expect(style.color?.toARGB32(), const Color(0xFF000000).toARGB32());
            return Container();
          },
        ),
      ),
    );
  });
}
