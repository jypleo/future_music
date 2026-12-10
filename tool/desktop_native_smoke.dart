// Run with `flutter run -d macos -t tool/desktop_native_smoke.dart` (or -d windows).
// Checks native plugins using silence and a disposable credential, without accounts or network.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/audio_adapter.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/sources/lx_engine.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Uint8List silence() {
  const samples = 44100 * 4;
  final data = ByteData(44 + samples * 2);
  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, data.lengthInBytes - 8, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 44100, Endian.little);
  data.setUint32(28, 88200, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  return data.buffer.asUint8List();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Desktop native smoke test'))),
    ),
  );
  try {
    final root = await getTemporaryDirectory();
    await root.create(recursive: true);
    final directory = await root.createTemp('futuremusic-smoke-');
    final store = SecureSessionStore(
      key: 'futuremusic.desktop.smoke.${directory.uri.pathSegments.last}',
    );
    final engine = JustAudioEngine();
    final coordinator = PlaybackCoordinator(NeteaseRepository(), engine);
    MusicAudioHandler? handler;
    try {
      await store.write('disposable-smoke-value');
      require(
        await store.read() == 'disposable-smoke-value',
        'Native credential roundtrip failed',
      );
      await store.clear();
      require(await store.read() == null, 'Native credential deletion failed');
      final js = LxEngine();
      try {
        Object? value;
        js.register('report', (args) => value = args.first);
        js.evaluate('report(6 * 7)');
        require(value == 42, 'Bundled QuickJS callback failed');
      } finally {
        js.dispose();
      }
      handler = await initializeAudio(coordinator);
      final file = await File('${directory.path}/silence.wav')
          .writeAsBytes(silence());
      final duration = await engine.load(file.uri);
      require(
        duration != null && duration.inSeconds == 4,
        'Native WAV decoding failed',
      );
      await engine.seek(const Duration(seconds: 1));
      final advanced = engine.events.firstWhere(
        (event) => event.playing && event.position.inMilliseconds >= 1200,
      );
      unawaited(engine.play());
      await advanced.timeout(const Duration(seconds: 15));
      final paused = engine.events.firstWhere((event) => !event.playing);
      await engine.pause();
      await paused.timeout(const Duration(seconds: 5));
      await engine.stop();
      // ignore: avoid_print
      print(
        'DESKTOP_NATIVE_SMOKE_OK: credential storage, QuickJS, media service, WAV decode/play/seek/pause',
      );
    } finally {
      await handler?.dispose();
      await coordinator.dispose();
      await store.clear();
      await directory.delete(recursive: true);
    }
    exit(0);
  } catch (error) {
    // Error types are enough to diagnose plugin failures without credential data.
    // ignore: avoid_print
    print('DESKTOP_NATIVE_SMOKE_FAILED: ${error.runtimeType} $error');
    exit(1);
  }
}
