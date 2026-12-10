import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/sources/lx_http.dart';
import 'package:mygo_music_mobile/core/sources/lx_runtime.dart';

import 'music_source_test_support.dart';
import 'playback_restore_test_support.dart';
import 'qq_test_support.dart';

const xinghaiId = 'builtin-xinghai';
MusicSourceEntry bundledEntry() {
  final source = SourceScript(sourceCode('Xinghai'));
  return MusicSourceEntry(id: xinghaiId, name: source.name, script: source);
}

MusicSourceController bundledController(MemoryPlaybackStore store) =>
    MusicSourceController(
      store: store,
      script: SourceScript(sourceCode('Original')),
      bundledSources: [bundledEntry()],
      createRuntime: (_) async => SourceRuntimeFake(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Upgrading a saved list must add the new built-in once without changing the selected source or playback switches.
  test(
    'upgrade adds new builtin and retains existing source settings',
    () async {
      final store = MemoryPlaybackStore();
      final old = MusicSourceController(
        store: store,
        script: SourceScript(sourceCode('User edited source')),
        createRuntime: (_) async => SourceRuntimeFake(),
      );
      addTearDown(old.dispose);
      final selected = await old.add(sourceCode('Custom'));
      await old.select(selected);
      await old.setEnabled(true);
      await old.setAutoSwitch(true);
      // Simulate the previous app version, which did not track installed built-ins.
      final legacy = jsonDecode(store.value!) as Map<String, dynamic>;
      legacy.remove('installedBuiltinIds');
      store.value = jsonEncode(legacy);
      final upgraded = bundledController(store);
      addTearDown(upgraded.dispose);
      await upgraded.initialize();
      expect(upgraded.entries.map((e) => e.script.name), [
        'User edited source',
        'Custom',
        'Xinghai',
      ]);
      expect(upgraded.selectedId, selected);
      expect(upgraded.enabled, isTrue);
      expect(upgraded.autoSwitch, isTrue);
      expect(
        jsonDecode(store.value!)['installedBuiltinIds'],
        contains(xinghaiId),
      );
      final restarted = bundledController(store);
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(restarted.entries.length, 3);
      expect(restarted.selectedId, selected);
    },
  );

  // An old single-script configuration must gain the new source while keeping the user's replacement active.
  test('legacy single source migration appends builtin', () async {
    final store = MemoryPlaybackStore()
      ..value = jsonEncode({
        'schemaVersion': 1,
        'enabled': true,
        'script': sourceCode('Legacy custom'),
      });
    final controller = bundledController(store);
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.entries.map((e) => e.script.name), [
      'Legacy custom',
      'Xinghai',
    ]);
    expect(controller.selectedId, 'legacy');
    expect(controller.enabled, isTrue);
    expect(jsonDecode(store.value!)['schemaVersion'], 2);
  });

  // Deleting a built-in is a user choice; it must stay deleted after restarting even when its asset is still bundled.
  test('deleted builtin is not resurrected on restart', () async {
    final store = MemoryPlaybackStore();
    final controller = bundledController(store);
    addTearDown(controller.dispose);
    await controller.remove(xinghaiId);
    final restarted = bundledController(store);
    addTearDown(restarted.dispose);
    await restarted.initialize();
    expect(restarted.entries.map((e) => e.id), ['builtin']);
    expect(restarted.enabled, isFalse);
    await restarted.remove('builtin');
    final empty = bundledController(store);
    addTearDown(empty.dispose);
    await empty.initialize();
    expect(empty.entries, isEmpty);
    expect(empty.selectedId, isNull);
  });

  // Built-in edits belong to the user and must not be overwritten by the packaged copy at startup.
  test(
    'edited builtin survives restart without script or name replacement',
    () async {
      final store = MemoryPlaybackStore();
      final controller = bundledController(store);
      addTearDown(controller.dispose);
      await controller.update(
        xinghaiId,
        name: 'My source',
        code: sourceCode('Edited script'),
      );
      await controller.select(xinghaiId);
      final restarted = bundledController(store);
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(restarted.selected?.name, 'My source');
      expect(restarted.selected?.script.name, 'Edited script');
      expect(restarted.entries.length, 2);
    },
  );

  // An identical script manually imported before upgrading must not become a duplicate built-in entry.
  test('upgrade deduplicates previously imported exact script', () async {
    final store = MemoryPlaybackStore();
    final old = MusicSourceController(
      store: store,
      script: SourceScript(sourceCode('Original')),
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(old.dispose);
    final id = await old.add(
      bundledEntry().script.script,
      name: 'Imported myself',
    );
    await old.select(id);
    final upgraded = bundledController(store);
    addTearDown(upgraded.dispose);
    await upgraded.initialize();
    expect(upgraded.entries.length, 2);
    expect(upgraded.selectedId, id);
    expect(upgraded.selected?.name, 'Imported myself');
  });

  // A full user list must never be truncated to make room for a new default; a freed slot can be filled at the next startup.
  test('full source list is preserved during builtin upgrade', () async {
    final store = MemoryPlaybackStore();
    final old = MusicSourceController(
      store: store,
      script: SourceScript(sourceCode('Original')),
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(old.dispose);
    for (var i = 0; i < 19; i++) {
      await old.add(sourceCode('Custom $i'));
    }
    final upgraded = bundledController(store);
    addTearDown(upgraded.dispose);
    await upgraded.initialize();
    expect(upgraded.entries.length, 20);
    expect(upgraded.entries.any((e) => e.id == xinghaiId), isFalse);
    await upgraded.remove(upgraded.entries.last.id);
    final restarted = bundledController(store);
    addTearDown(restarted.dispose);
    await restarted.initialize();
    expect(restarted.entries.length, 20);
    expect(restarted.entries.last.id, xinghaiId);
  });

  // The actual packaged script must initialize and resolve both supported platforms through the existing token and HTTP bridge.
  test(
    'bundled Xinghai script resolves QQ and NetEase through LX runtime',
    () async {
      final code = await rootBundle.loadString(
        'assets/music_sources/xinghai-music-sourcev2.3.18.js',
      );
      final fake = QqHttpFake()
        ..respond = (request) {
          if (request.uri.path.endsWith('token.php')) {
            return QqHttpFake.json({
              'data': {'token': 'synthetic-xinghai-token'},
            });
          }
          expect(request.headers['X-Token'], 'synthetic-xinghai-token');
          expect(
            request.headers.keys.any((k) => k.toLowerCase() == 'cookie'),
            isFalse,
          );
          if (request.uri.path == '/lx/api/') {
            expect(request.uri.queryParameters['source'], anyOf('wy', 'qq'));
            expect(request.uri.queryParameters['songmid'], 'example-mid');
            expect(request.uri.queryParameters['quality'], 'flac');
            return QqHttpFake.json({
              'code': 200,
              'url': 'https://audio.example/xinghai.flac',
            });
          }
          return QqHttpFake.json({});
        };
      final runtime = await LxRuntime.load(
        SourceScript(code),
        http: LxHttp(client: Dio()..httpClientAdapter = fake),
      );
      addTearDown(runtime.dispose);
      expect(
        runtime.capabilities.qualities.keys,
        unorderedEquals(['wy', 'tx']),
      );
      for (final source in ['wy', 'tx']) {
        expect(
          (await runtime.musicUrl(source, 'flac', {
            'songmid': 'example-mid',
          })).host,
          'audio.example',
        );
      }
      expect(fake.requests.where((r) => r.uri.path == '/lx/api/').length, 2);
    },
    skip:
        Platform.environment['PRIVATE_MUSIC_SOURCE_TESTS'] != '1' ||
        !File('assets/music_sources/xinghai-music-sourcev2.3.18.js')
            .existsSync(),
  );
}
