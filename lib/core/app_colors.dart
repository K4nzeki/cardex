import 'package:cupertino_ui/cupertino_ui.dart';

/// Extension methods to resolve dynamic colors and styles for the current context brightness.
extension ResolveColorX on BuildContext {
  Color rc(Color c) => CupertinoDynamicColor.resolve(c, this);
}

extension ResolveStyleX on TextStyle {
  TextStyle r(BuildContext context) {
    if (color == null) return this;
    return copyWith(color: CupertinoDynamicColor.resolve(color!, context));
  }
}
