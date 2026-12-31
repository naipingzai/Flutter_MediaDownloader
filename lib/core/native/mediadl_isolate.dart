import 'dart:async';
import 'dart:isolate';

import 'mediadl.dart';

Future<String> mediadlParse(FutureOr<String> Function(MediaDlCore core) job) {
  return Isolate.run(() {
    MediaDlCore.load();
    return job(MediaDlCore.instance);
  });
}
