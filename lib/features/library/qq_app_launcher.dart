import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef QqAppLauncher = Future<bool> Function(Uri);

final qqAppLauncherProvider = Provider<QqAppLauncher>(
  (ref) => (uri) async {
    try {
      return await const MethodChannel('futuremusic/qq_music_auth')
              .invokeMethod<bool>('open', {'url': uri.toString()}) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  },
);
