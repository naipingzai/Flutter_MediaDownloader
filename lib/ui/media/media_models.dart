import 'package:flutter/foundation.dart';

import '../../core/models.dart';

export '../../core/media_library.dart' show MediaEntry;

final ValueNotifier<int> mediaRescanRequest = ValueNotifier(0);

final ValueNotifier<HistoryItem?> mediaJumpRequest = ValueNotifier(null);

final ValueNotifier<bool> mediaInAuthorView = ValueNotifier(false);

final ValueNotifier<bool> mediaExitAuthorRequest = ValueNotifier(false);
