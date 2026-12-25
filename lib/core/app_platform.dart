import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('media_downloader/background');

Future<bool> revealInFileManager(String dir) async {
  Directory(dir).createSync(recursive: true);
  if (Platform.isAndroid) {
    try {
      final ok = await _channel
          .invokeMethod<bool>('openFolder', {'dir': dir});
      return ok == true;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isMacOS) {
    await Process.run('open', [dir], runInShell: true);
  } else {
    await Process.run('xdg-open', [dir], runInShell: true);
  }
  return true;
}
