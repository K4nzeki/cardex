import 'package:flutter/foundation.dart';

class CollectionChangeNotifier {
  CollectionChangeNotifier._();

  static final CollectionChangeNotifier instance = CollectionChangeNotifier._();

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void notifyChanged() => revision.value++;
}
