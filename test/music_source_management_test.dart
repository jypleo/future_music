import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'music_source_test_support.dart';
import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';

class MultiHarness {
  final store = MemoryPlaybackStore();
  final calls = <(String, String, String)>[];
  final runtimes = <SourceRuntimeFake>[];
  Future<Uri> Function(String, String, Map<String, Object?>)? respond;
  final broken = <String>{};
  late final controller = MusicSourceController(
    store: store,
    script: SourceScript(sourceCode('A')),
    createRuntime: (script) async {
      if (broken.contains(script.name)) throw const MusicFailure('bad source');
      final runtime = SourceRuntimeFake()
        ..respond = (_, type, info) async {
          calls.add((script.name, type, '${info['songmid']}'));
          return respond?.call(script.name, type, info) ??
              Uri.parse('https://audio.example/${script.name}-$type.mp3');
        };
      runtimes.add(runtime);
      return runtime;
    },
  );
  final engine = _RecoveryEngine();
  final official = SourceOfficialFake();
  late final player = PlaybackCoordinator(
    official,
    engine,
    initialQuality: AudioQuality.lossless,
    streamResolver: controller.resolve,
  );
  Future<String> prepare() async {
    final id = await controller.add(sourceCode('B'));
    await controller.setEnabled(true);
    await controller.setAutoSwitch(true);
    controller.beforeChange = player.pauseForSourceChange;
    return id;
  }

  Future<void> dispose() async {
    await player.dispose();
    await controller.dispose();
  }
}

class _RecoveryEngine extends QualityEngine {
  final failOnPlay = <String>{};
  @override
  Future<void> play() async {
    if (failOnPlay.any((name) => uri?.path.contains('$name-') == true)) {
      throw StateError('play failed');
    }
    return super.play();
  }
}

void main() {
  // CRUD operations survive restart, while deleting the last source disables third-party playback.
  test(
    'source list CRUD persists selection and independent switches',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      await h.controller.update(id, name: 'Backup', code: sourceCode('B2'));
      await h.controller.select(id);
      final restored = MusicSourceController(
        store: h.store,
        script: SourceScript(sourceCode('Default')),
        createRuntime: (_) async => SourceRuntimeFake(),
      );
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.entries.map((e) => e.name), ['A', 'Backup']);
      expect(restored.selectedId, id);
      expect(restored.script.name, 'B2');
      expect(restored.enabled, isTrue);
      expect(restored.autoSwitch, isTrue);
      await restored.remove(id);
      expect(restored.selectedId, 'builtin');
      await restored.remove('builtin');
      expect(restored.entries, isEmpty);
      expect(restored.selected, isNull);
      expect(restored.enabled, isFalse);
      await restored.add(sourceCode('New'));
      expect(restored.selected?.name, 'New');
      expect(restored.enabled, isFalse);
    },
  );

  // The previous one-script format must retain its exact script and playback choice after migration.
  test('legacy source migrates without losing its switch or script', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    h.store.value = jsonEncode({
      'schemaVersion': 1,
      'enabled': true,
      'script': sourceCode('Legacy'),
    });
    await h.controller.initialize();
    expect(h.controller.selected?.name, 'Legacy');
    expect(h.controller.enabled, isTrue);
    expect(h.controller.autoSwitch, isFalse);
    await h.controller.add(sourceCode('B'));
    expect(jsonDecode(h.store.value!)['schemaVersion'], 2);
  });

  // A failed URL lookup must use the backup and persist it only once audio has loaded successfully.
  test(
    'URL failure switches globally and next song starts at preferred quality',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      h.respond = (name, _, _) async {
        if (name == 'A') throw const MusicFailure('unavailable');
        return Uri.parse('https://audio.example/$name.mp3');
      };
      await h.player.playSongs(qualitySongs);
      await h.player.next();
      expect(h.controller.selectedId, id);
      expect(jsonDecode(h.store.value!)['selectedId'], id);
      expect(h.calls, [
        ('A', 'flac', '1'),
        ('B', 'flac', '1'),
        ('B', 'flac', '2'),
      ]);
      expect(h.player.state.preferredQuality, AudioQuality.lossless);
      expect(h.official.requests, isEmpty);
    },
  );

  // Some sources return HTTP addresses which fail decoding; these must fall through without committing the bad candidate.
  test(
    'decoder failure skips bad candidates before committing global selection',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      await h.prepare();
      final c = await h.controller.add(sourceCode('C'));
      h.engine.beforeLoad = (uri) async {
        expect(h.controller.selectedId, 'builtin');
        if (!uri.path.contains('C-')) throw StateError('decode failed');
      };
      await h.player.playSongs(qualitySongs);
      expect(h.controller.selectedId, c);
      expect(h.calls.map((c) => c.$1), ['A', 'B', 'C']);
      expect(h.player.state.error, isNull);
      expect(h.player.state.quality, 'lossless');
    },
  );

  // Turning fallback off must leave alternate sources untouched even when the selected source fails at every quality.
  test(
    'disabled auto switch reports only after current source qualities fail',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      await h.prepare();
      await h.controller.setAutoSwitch(false);
      h.respond = (_, _, _) async => throw const MusicFailure('unavailable');
      await h.player.playSongs(qualitySongs);
      expect(h.calls, [
        ('A', 'flac', '1'),
        ('A', '320k', '1'),
        ('A', '128k', '1'),
      ]);
      expect(h.controller.selectedId, 'builtin');
      expect(h.player.state.error, isNotNull);
      expect(h.official.requests, isEmpty);
    },
  );

  // Each quality must try every source once before downgrade, and the next track must restore the preferred quality.
  test(
    'all sources are tried per quality without loops or preference changes',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      h.respond = (name, type, info) async {
        if (info['songmid'] == '1' && (name != 'B' || type != '128k')) {
          throw const MusicFailure('unavailable');
        }
        return Uri.parse('https://audio.example/$name-$type.mp3');
      };
      await h.player.playSongs(qualitySongs);
      expect(h.player.state.quality, 'standard');
      expect(h.controller.selectedId, id);
      await h.player.next();
      expect(h.player.state.quality, 'lossless');
      expect(h.calls, [
        ('A', 'flac', '1'),
        ('B', 'flac', '1'),
        ('A', '320k', '1'),
        ('B', '320k', '1'),
        ('A', '128k', '1'),
        ('B', '128k', '1'),
        ('B', 'flac', '2'),
      ]);
    },
  );

  // When every source fails, attempts must be bounded and selection must stay unchanged.
  test('all sources failing never persists a failed selection', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    await h.prepare();
    final saved = h.store.value;
    h.engine.beforeLoad = (_) async => throw StateError('decode');
    await h.player.playSongs(qualitySongs);
    expect(h.calls, hasLength(6));
    expect(h.controller.selectedId, 'builtin');
    expect(h.store.value, saved);
    expect(h.player.state.error, isNotNull);
  });

  // A source response from a superseded song must neither load audio nor overwrite global selection.
  test(
    'old track fallback cannot commit after skipping to a new track',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      await h.prepare();
      final reached = Completer<void>(), response = Completer<Uri>();
      h.respond = (name, _, info) async {
        if (info['songmid'] == '1') {
          if (name == 'A') throw const MusicFailure('unavailable');
          reached.complete();
          return response.future;
        }
        return Uri.parse('https://audio.example/new.mp3');
      };
      final old = h.player.playSongs(qualitySongs);
      await reached.future;
      await h.player.next();
      response.complete(Uri.parse('https://audio.example/stale.mp3'));
      await old;
      expect(h.controller.selectedId, 'builtin');
      expect(h.engine.loaded.single.path, '/new.mp3');
    },
  );

  // Disabling automatic fallback during a pending request must invalidate that request's old policy.
  test(
    'turning off automatic fallback prevents pending candidate selection',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      await h.prepare();
      final reached = Completer<void>(), response = Completer<Uri>();
      h.respond = (name, _, _) async {
        if (name == 'A') throw const MusicFailure('unavailable');
        reached.complete();
        return response.future;
      };
      final old = h.player.playSongs(qualitySongs);
      await reached.future;
      await h.controller.setAutoSwitch(false);
      response.complete(Uri.parse('https://audio.example/stale.mp3'));
      await old;
      expect(h.controller.selectedId, 'builtin');
      expect(h.engine.loaded, isEmpty);
    },
  );

  // A write error must preserve the previously runnable script and source list.
  test(
    'failed manual commit preserves previous runtime and selection',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      h.store.failWrite = true;
      await expectLater(h.controller.select(id), throwsException);
      expect(h.controller.selectedId, 'builtin');
      await h.controller.resolve(
        h.official,
        qualitySongs.first,
        AudioQuality.standard,
      );
      expect(h.calls.last.$1, 'A');
    },
  );

  // A saved script can fail initialization temporarily; retaining third-party mode lets playback try other saved sources.
  test('startup failure can recover through a saved backup', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    final id = await h.prepare();
    final restored = MusicSourceController(
      store: h.store,
      script: SourceScript(sourceCode('Default')),
      createRuntime: (s) async {
        if (s.name == 'A') throw const MusicFailure('bad source');
        return SourceRuntimeFake();
      },
    );
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.enabled, isTrue);
    await restored.resolve(
      h.official,
      qualitySongs.first,
      AudioQuality.standard,
      load: (_) async => true,
    );
    expect(restored.selectedId, id);
    expect(h.official.requests, isEmpty);
  });

  // Switching, editing and deleting the active source must pause audio while preserving its queue and seek position.
  test(
    'manual changes retain queue position and invalidate old transport',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      await h.player.playSongs(qualitySongs);
      await h.player.seek(const Duration(seconds: 43));
      await h.controller.update('builtin', name: 'Renamed A');
      expect(h.engine.playing, isTrue);
      await h.controller.select(id);
      expect(h.engine.playing, isFalse);
      expect(h.player.state.position.inSeconds, 43);
      await h.player.play();
      expect(h.calls.last.$1, 'B');
      await h.controller.update(id, code: sourceCode('B2'));
      expect(h.engine.playing, isFalse);
      await h.player.play();
      expect(h.calls.last.$1, 'B2');
      await h.controller.remove(id);
      expect(h.engine.playing, isFalse);
      expect(h.player.state.queue.length, 2);
      expect(h.player.state.position.inSeconds, 43);
      expect(h.player.state.preferredQuality, AudioQuality.lossless);
      await h.player.play();
      expect(h.calls.last.$1, 'A');
    },
  );

  // A song change during asynchronous persistence must roll back the stale global selection on disk as well as in memory.
  test('stale fallback save cannot overwrite a newer song selection', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    await h.prepare();
    h.respond = (name, _, info) async {
      if (name == 'A' && info['songmid'] == '1') {
        throw const MusicFailure('unavailable');
      }
      return Uri.parse('https://audio.example/$name.mp3');
    };
    final reached = Completer<void>(), resume = Completer<void>();
    h.store.writeStarted = reached;
    h.store.releaseWrite = resume;
    final old = h.player.playSongs(qualitySongs);
    await reached.future;
    await h.player.next();
    resume.complete();
    await old;
    expect(h.controller.selectedId, 'builtin');
    expect(jsonDecode(h.store.value!)['selectedId'], 'builtin');
    expect(h.player.state.song?.id, '2');
  });

  // A disk failure after a backup loads must keep the playable session and expose the persistence failure.
  test('automatic fallback survives a configuration write failure', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    final id = await h.prepare();
    h.respond = (name, _, _) async {
      if (name == 'A') throw const MusicFailure('unavailable');
      return Uri.parse('https://audio.example/B.mp3');
    };
    h.store.failWrite = true;
    await h.player.playSongs(qualitySongs);
    expect(h.controller.selectedId, id);
    expect(h.engine.playing, isTrue);
    expect(h.player.state.error, isNull);
    expect(h.controller.notice, contains('保存失败'));
  });

  // A stream can break after loading succeeded; resume on the backup at the same position and persist it globally.
  test(
    'midstream error resumes on another source and preserves queue progress',
    () async {
      final h = MultiHarness();
      addTearDown(h.dispose);
      final id = await h.prepare();
      await h.player.playSongs(qualitySongs);
      await h.player.seek(const Duration(seconds: 57));
      h.engine.controller.addError(StateError('stream interrupted'));
      await settleQuality();
      expect(h.controller.selectedId, id);
      expect(h.engine.playing, isTrue);
      expect(h.player.state.position.inSeconds, 57);
      expect(h.player.state.queue.length, 2);
      expect(h.player.state.preferredQuality, AudioQuality.lossless);
      expect(h.calls, [('A', 'flac', '1'), ('B', 'flac', '1')]);
      await h.player.next();
      expect(h.calls.last, ('B', 'flac', '2'));
    },
  );

  // A source that loads but throws on play must fail over too; exhausting all sources terminates rather than looping.
  test('play errors exhaust each source at most once', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    await h.prepare();
    h.engine.failOnPlay.addAll(['A', 'B']);
    await h.player.playSongs(qualitySongs);
    await settleQuality();
    expect(h.calls.map((c) => c.$1), ['A', 'B']);
    expect(h.player.state.error, isNotNull);
    expect(h.engine.playing, isFalse);
  });

  // After several midstream failures, a paused session must stay paused and previously failed sources must not be retried.
  test('paused stream errors preserve intent and terminate after backup exhaustion', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    await h.prepare();
    await h.player.playSongs(qualitySongs);
    h.engine.controller.addError(StateError('A interrupted'));
    await settleQuality();
    await h.player.pause();
    await h.player.seek(const Duration(seconds: 29));
    h.engine.controller.addError(StateError('B interrupted'));
    await settleQuality();
    expect(h.calls.map((c) => c.$1), ['A', 'B']);
    expect(h.player.state.position.inSeconds, 29);
    expect(h.engine.playing, isFalse);
    expect(h.player.state.error, isNotNull);
  });

  // Switching off fallback while audio is active must prevent a later stream error from selecting a backup.
  test('stream error honors the live automatic switch setting', () async {
    final h = MultiHarness();
    addTearDown(h.dispose);
    await h.prepare();
    await h.player.playSongs(qualitySongs);
    await h.controller.setAutoSwitch(false);
    h.engine.controller.addError(StateError('stream interrupted'));
    await settleQuality();
    expect(h.controller.selectedId, 'builtin');
    expect(h.calls.map((c) => c.$1), ['A']);
    expect(h.player.state.error, isNotNull);
  });
}
