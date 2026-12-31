import 'package:flutter/foundation.dart';

import '../../core/media_library.dart';
import '../../core/models.dart';

export '../../core/media_library.dart' show MediaEntry;

final ValueNotifier<int> mediaRescanRequest = ValueNotifier(0);

final ValueNotifier<String?> mediaAuthorJumpRequest = ValueNotifier(null);

final ValueNotifier<HistoryItem?> mediaJumpRequest = ValueNotifier(null);

final ValueNotifier<bool> mediaInAuthorView = ValueNotifier(false);

final ValueNotifier<bool> mediaExitAuthorRequest = ValueNotifier(false);

class FeedReturnSnapshot {
  static List<MediaEntry>? entries;
  static int index = 0;
  static void clear() => entries = null;
  static bool get pending => entries != null;
}
