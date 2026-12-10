import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'music_source_test_support.dart';
import 'qq_test_support.dart';
import 'quality_test_support.dart';

void main() {
  // Disabled third-party mode must use the official playback call and never instantiate a JS source.
  test('disabled music source leaves official playback intact', () async {
    final h = SourceHarness();
    addTearDown(h.controller.dispose);
    final official = SourceOfficialFake();
    await h.controller.resolve(
      official,
      qualitySongs.first,
      AudioQuality.lossless,
    );
    expect(official.requests.single, ('1', AudioQuality.lossless));
    expect(h.runtimes, isEmpty);
  });

  // QQ uses song MID while NetEase uses the numeric ID; neither needs an official stream request in third-party mode.
  test(
    'third-party routing resolves tx and wy IDs through official metadata only',
    () async {
      final h = SourceHarness();
      addTearDown(h.controller.dispose);
      await h.controller.setEnabled(true);
      final http = QqHttpFake()
        ..respond = (r) {
          expect(QqHttpFake.request(r)['method'], 'CgiGetTrackInfo');
          return QqHttpFake.result(r, {
            'tracks': [qqTrack],
          });
        };
      await h.controller.resolve(
        http.repository(),
        const Song(id: 'qq:42', name: 'QQ', artist: 'Singer'),
        AudioQuality.lossless,
      );
      await h.controller.resolve(
        NeteaseRepository(storage: QqMemorySession()),
        qualitySongs.first,
        AudioQuality.exhigh,
      );
      expect(h.runtimes.single.requests[0].$1, 'tx');
      expect(h.runtimes.single.requests[0].$3['songmid'], 'song-mid');
      expect(h.runtimes.single.requests[0].$3['songId'], 42);
      expect(h.runtimes.single.requests[1].$1, 'wy');
      expect(h.runtimes.single.requests[1].$3['songmid'], '1');
      expect(http.requests, hasLength(1));
      final allKeys = h.runtimes.single.requests.expand((r) => r.$3.keys);
      expect(
        allKeys.any(
          (key) => ['cookie', 'authst', 'uin', 'musickey'].contains(key),
        ),
        isFalse,
      );
    },
  );

  // A lower third-party quality applies only to that track; the following song still starts at the user's preference.
  test(
    'third-party playback keeps the per-track quality fallback ladder',
    () async {
      final h = SourceHarness();
      addTearDown(h.controller.dispose);
      await h.controller.setEnabled(true);
      final runtime = h.runtimes.single;
      runtime.respond = (_, type, info) async {
        if (info['songmid'] == '2' && type != '128k') {
          throw const MusicFailure('unavailable');
        }
        return Uri.parse('https://audio.example/${info['songmid']}-$type.mp3');
      };
      final official = SourceOfficialFake(), engine = QualityEngine();
      final player = PlaybackCoordinator(
        official,
        engine,
        initialQuality: AudioQuality.lossless,
        streamResolver: h.controller.resolve,
      );
      addTearDown(player.dispose);
      await player.playSongs([
        ...qualitySongs,
        const Song(id: '3', name: 'Third', artist: 'Singer'),
      ]);
      await player.next();
      expect(player.state.quality, 'standard');
      expect(player.state.preferredQuality, AudioQuality.lossless);
      await player.next();
      expect(player.state.quality, 'lossless');
      expect(runtime.requests.map((r) => (r.$3['songmid'], r.$2)).toList(), [
        ('1', 'flac'),
        ('2', 'flac'),
        ('2', '320k'),
        ('2', '128k'),
        ('3', 'flac'),
      ]);
      expect(official.requests, isEmpty);
    },
  );

  // Switching source invalidates old URL responses, pauses audio and retains the current queue and progress.
  test(
    'source toggle preserves a paused queue and ignores old resolution',
    () async {
      final h = SourceHarness();
      addTearDown(h.controller.dispose);
      await h.controller.setEnabled(true);
      final old = Completer<Uri>(), reached = Completer<void>();
      h.runtimes.single.respond = (_, _, _) {
        reached.complete();
        return old.future;
      };
      final official = SourceOfficialFake(), engine = QualityEngine();
      final player = PlaybackCoordinator(
        official,
        engine,
        streamResolver: h.controller.resolve,
      );
      addTearDown(player.dispose);
      h.controller.beforeChange = player.pauseForSourceChange;
      final pending = player.playSongs(qualitySongs);
      await reached.future;
      await h.controller.setEnabled(false);
      old.complete(Uri.parse('https://audio.example/late.mp3'));
      await pending;
      expect(engine.loaded, isEmpty);
      expect(player.state.queue, hasLength(2));
      expect(player.state.song?.id, '1');
      await player.play();
      await player.seek(const Duration(seconds: 37));
      await h.controller.setEnabled(true);
      expect(engine.playing, isFalse);
      expect(player.state.position.inSeconds, 37);
      expect(player.state.queue, hasLength(2));
      await player.play();
      expect(player.state.position.inSeconds, 37);
      expect(engine.playing, isTrue);
    },
  );

  // Pressing play during a source commit must not reload the old transport after playback was paused.
  test('resolution waits for source settings to finish committing', () async {
    final h = SourceHarness();
    addTearDown(h.controller.dispose);
    final reached = Completer<void>(), resume = Completer<void>();
    h.store.writeStarted = reached;
    h.store.releaseWrite = resume;
    final official = SourceOfficialFake();
    final changing = h.controller.setEnabled(true);
    await reached.future;
    await expectLater(
      h.controller.resolve(official, qualitySongs.first, AudioQuality.standard),
      throwsA(isA<MusicFailure>()),
    );
    expect(official.requests, isEmpty);
    resume.complete();
    await changing;
    await h.controller.resolve(
      official,
      qualitySongs.first,
      AudioQuality.standard,
    );
    expect(h.runtimes.single.requests, hasLength(1));
    expect(official.requests, isEmpty);
  });

  // A rejected import must preserve the old runnable source and its saved switch state.
  test(
    'invalid or unloadable source import keeps the previous selection',
    () async {
      final h = SourceHarness();
      addTearDown(h.controller.dispose);
      await h.controller.setEnabled(true);
      final saved = h.store.value;
      await expectLater(
        h.controller.replace('not an LX script'),
        throwsA(isA<MusicFailure>()),
      );
      expect(h.controller.enabled, isTrue);
      expect(h.store.value, saved);
      expect(h.runtimes.single.disposed, isFalse);
      final failed = MusicSourceController(
        store: h.store,
        script: h.controller.script,
        createRuntime: (_) async => throw const MusicFailure('bad script'),
      );
      addTearDown(failed.dispose);
      await expectLater(
        failed.replace(sourceCode('broken')),
        throwsA(isA<MusicFailure>()),
      );
      expect(h.store.value, saved);
    },
  );

  // Saving and restoring a replacement must keep the exact script and enabled choice without persisting media URLs.
  test('source replacement persists and restores its own script', () async {
    final h = SourceHarness();
    addTearDown(h.controller.dispose);
    await h.controller.replace(sourceCode('Replacement'));
    expect(h.controller.enabled, isFalse);
    expect(h.runtimes.single.disposed, isTrue);
    await h.controller.setEnabled(true);
    final restored = MusicSourceController(
      store: h.store,
      script: SourceScript(sourceCode('Default')),
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.enabled, isTrue);
    expect(restored.script.name, 'Replacement');
    final saved = jsonDecode(h.store.value!) as Map;
    expect(saved['schemaVersion'], 2);
    expect(saved['sources'].single['script'], sourceCode('Replacement'));
    expect(saved.toString(), isNot(contains('https://audio.example')));
  });

  // 单平台独立开关生效时，网易云走官方接口而 QQ 音乐走第三方音源，且重启后保留单平台设置。
  test('per-platform source toggle routes netease official and qq third-party independently', () async {
    final h = SourceHarness();
    addTearDown(h.controller.dispose);
    await h.controller.setPlatformEnabled(MusicPlatform.qq, true);
    expect(h.controller.enabled, isTrue);
    expect(h.controller.isEnabledFor(MusicPlatform.qq), isTrue);
    expect(h.controller.isEnabledFor(MusicPlatform.netease), isFalse);

    // 网易云歌曲走官方播放接口，不调用第三方音源
    final officialNetease = SourceOfficialFake();
    await h.controller.resolve(
      officialNetease,
      qualitySongs.first,
      AudioQuality.exhigh,
    );
    expect(officialNetease.requests.single, ('1', AudioQuality.exhigh));
    expect(h.runtimes.single.requests, isEmpty);

    // QQ 音乐歌曲走第三方音源解析
    final http = QqHttpFake()
      ..respond = (r) => QqHttpFake.result(r, {
        'tracks': [qqTrack],
      });
    await h.controller.resolve(
      http.repository(),
      const Song(id: 'qq:42', name: 'QQ', artist: 'Singer'),
      AudioQuality.lossless,
    );
    expect(h.runtimes.single.requests.single.$1, 'tx');

    // 持久化与重启恢复保留单平台开关状态
    final restored = MusicSourceController(
      store: h.store,
      script: SourceScript(sourceCode('Test source')),
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.enabled, isTrue);
    expect(restored.isEnabledFor(MusicPlatform.qq), isTrue);
    expect(restored.isEnabledFor(MusicPlatform.netease), isFalse);
  });
}
