import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
// The integration test explicitly selects the plugin's platform transport.
// ignore: depend_on_referenced_packages
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:audio_service_platform_interface/method_channel_audio_service.dart';
// The media plugin's eager artwork cache uses this transitive platform API.
// ignore: depend_on_referenced_packages
import 'package:sqflite_platform_interface/sqflite_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/audio_adapter.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'quality_test_support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const handlerChannel = 'com.ryanheise.audio_service.handler.methods';
  const codec = StandardMethodCodec();

  Future<void> command(String method, [Map<String, Object?> args = const {}]) {
    final done = Completer<void>();
    binding.defaultBinaryMessenger.handlePlatformMessage(
      handlerChannel,
      codec.encodeMethodCall(MethodCall(method, args)),
      (response) {
        try {
          if (response == null) throw StateError('Media callback is unbound');
          codec.decodeEnvelope(response);
          done.complete();
        } catch (error, stack) {
          done.completeError(error, stack);
        }
      },
    );
    return done.future;
  }

  // Lock-screen controls must travel through the registered platform callback to the same queue and engine used by the app.
  test(
    'platform media commands pause, resume and skip the active player',
    () async {
      // AudioService eagerly opens its artwork cache; unmocked directory/DB
      // plugins used to fail asynchronously after this command test completed.
      final cache = Directory.systemTemp.createTempSync(
        'futuremusic-media-test-',
      );
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const database = MethodChannel('com.tekartik.sqflite');
      SqflitePlatform.initWithDatabaseFactoryMethodChannel();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        (_) async => cache.path,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        database,
        (call) async => switch (call.method) {
          'openDatabase' => {'id': 1},
          'query' =>
            (call.arguments as Map)['sql'] == 'PRAGMA user_version'
                ? [
                    {'user_version': 3},
                  ]
                : <Object?>[],
          'getDatabasesPath' => cache.path,
          _ => null,
        },
      );
      final nativeStates = <Map<Object?, Object?>>[];
      Map<Object?, Object?>? configured;
      var foregroundStopCalls = 0;
      const client = MethodChannel(
        'com.ryanheise.audio_service.client.methods',
      );
      const handler = MethodChannel(handlerChannel);
      const session = MethodChannel('com.ryanheise.audio_session');
      const foreground = MethodChannel('futuremusic/audio_foreground');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(client, (
        call,
      ) async {
        if (call.method == 'configure') {
          configured = Map<Object?, Object?>.from(
            (call.arguments as Map)['config'] as Map,
          );
        }
        return null;
      });
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        session,
        (_) async => null,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(foreground, (
        call,
      ) async {
        if (call.method == 'stopForegroundRemove') foregroundStopCalls++;
        return null;
      });
      binding.defaultBinaryMessenger.setMockMethodCallHandler(handler, (
        call,
      ) async {
        if (call.method == 'setState') {
          nativeStates.add(
            Map<Object?, Object?>.from((call.arguments as Map)['state'] as Map),
          );
        }
        return null;
      });
      final originalPlatform = AudioServicePlatform.instance;
      // Linux defaults to a no-op backend. Exercise the actual method-channel
      // transport against our mocks regardless of the test host.
      AudioServicePlatform.instance = MethodChannelAudioService();
      addTearDown(() {
        handler.setMethodCallHandler(null);
        AudioServicePlatform.instance = originalPlatform;
      });
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      final audioHandler = await initializeAudio(player);
      addTearDown(() async {
        await audioHandler.stop();
        await settleQuality();
        await audioHandler.dispose();
        await player.dispose();
        await AudioService.cacheManager.dispose();
        for (final channel in [
          client,
          handler,
          session,
          foreground,
          paths,
          database,
        ]) {
          binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          );
        }
        debugDefaultTargetPlatformOverride = null;
        await cache.delete(recursive: true);
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(configured?['androidStopForegroundOnPause'], isFalse);
      expect(configured?['androidNotificationOngoing'], isFalse);
      await AudioService.cacheManager.getFileFromCache(
        'synthetic-missing-artwork',
      );
      await player.playSongs(qualitySongs);
      await command('pause');
      await settleQuality();
      expect(engine.playing, isFalse);
      expect(nativeStates.last['playing'], isFalse);
      await command('play');
      await settleQuality();
      expect(engine.playing, isTrue);
      expect(nativeStates.last['playing'], isTrue);

      final pending = Completer<StreamSource>();
      repository.respond = (_, _) => pending.future;
      final next = command('skipToNext');
      await settleQuality();
      expect(player.state.index, 1);
      expect(player.state.loading, isTrue);
      await command('pause');
      pending.complete(qualitySource(player.state.preferredQuality, song: '2'));
      await next;
      await settleQuality();
      expect(engine.playing, isFalse);
      expect(nativeStates.last['playing'], isFalse);

      await command('play');
      await command('click', {'button': 2});
      await settleQuality();
      expect(player.state.index, 0);
      expect(engine.playing, isTrue);

      // 正在播放时划掉最近任务不中断后台续播；暂停后划掉最近任务或点击停止按钮则释放前台通知。
      await command('onTaskRemoved');
      await settleQuality();
      expect(engine.playing, isTrue);
      expect(foregroundStopCalls, 0);

      await command('pause');
      await settleQuality();
      await command('onTaskRemoved');
      await settleQuality();
      expect(player.state.song, isNull);
      expect(
        nativeStates.last['processingState'],
        AudioProcessingState.idle.index,
      );
      expect(foregroundStopCalls, 1);
    },
  );
}
