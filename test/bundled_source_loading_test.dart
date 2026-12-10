import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/sources/bundled_sources.dart';

import 'music_source_test_support.dart';
import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';

class _SourceBundle extends CachingAssetBundle {
  _SourceBundle(this.files);
  final Map<String, String> files;
  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage({
        for (final path in files.keys)
          path: [
            {'asset': path},
          ],
      })!;
    }
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(files[key]!)));
  }
}

void main() {
  // Previously missing private assets prevented source management from starting in a clean checkout.
  test(
    'empty bundle keeps official playback and supports importing a source',
    () async {
      final entries = await loadBundledSources(_SourceBundle({}));
      final store = MemoryPlaybackStore();
      final controller = MusicSourceController(
        store: store,
        bundledSources: entries,
        createRuntime: (_) async => SourceRuntimeFake(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.entries, isEmpty);
      final official = SourceOfficialFake();
      await controller.resolve(
        official,
        qualitySongs.first,
        AudioQuality.lossless,
      );
      expect(official.requests, hasLength(1));
      await expectLater(
        controller.setEnabled(true),
        throwsA(isA<MusicFailure>()),
      );
      expect(store.value, isNull);
      final id = await controller.add(sourceCode('Imported'));
      await controller.setEnabled(true);
      final restored = MusicSourceController(
        store: store,
        createRuntime: (_) async => SourceRuntimeFake(),
      );
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.selectedId, id);
      expect(restored.enabled, isTrue);
      await restored.resolve(
        official,
        qualitySongs.first,
        AudioQuality.lossless,
      );
      expect(official.requests, hasLength(1));
    },
  );

  // Asset discovery must load only top-level JS sources and retain the old IDs across directory migration.
  test(
    'discovery retains legacy IDs and stable IDs for new filenames',
    () async {
      final files = {
        '${bundledSourceDirectory}xinghai-music-sourcev2.3.18.js': sourceCode(
          'Second',
        ),
        '${bundledSourceDirectory}lx-music-source-paid-1794297286273.js':
            sourceCode('First'),
        '${bundledSourceDirectory}custom.js': sourceCode('Custom'),
        '${bundledSourceDirectory}nested/hidden.js': sourceCode('Nested'),
        '${bundledSourceDirectory}notes.txt': 'not a source',
        'assets/other.js': sourceCode('Other'),
      };
      final entries = await loadBundledSources(_SourceBundle(files));
      expect(entries.map((e) => e.script.name), ['Custom', 'First', 'Second']);
      expect(entries[1].id, 'builtin');
      expect(entries[2].id, 'builtin-xinghai');
      final reordered = await loadBundledSources(
        _SourceBundle(Map.fromEntries(files.entries.toList().reversed)),
      );
      expect(reordered.map((e) => e.id), entries.map((e) => e.id));
      final controller = MusicSourceController(
        store: MemoryPlaybackStore(),
        bundledSources: entries,
      );
      addTearDown(controller.dispose);
      expect(controller.selectedId, entries.first.id);
    },
  );

  // A later private build may add sources to an empty installation, but deleted sources must stay deleted.
  test(
    'new bundled source is installed once after an empty public build',
    () async {
      final store = MemoryPlaybackStore();
      final empty = MusicSourceController(store: store);
      addTearDown(empty.dispose);
      await empty.setAutoSwitch(true);
      final entries = await loadBundledSources(
        _SourceBundle({
          '${bundledSourceDirectory}custom.js': sourceCode('Local'),
        }),
      );
      MusicSourceController create() =>
          MusicSourceController(store: store, bundledSources: entries);
      final upgraded = create();
      addTearDown(upgraded.dispose);
      await upgraded.initialize();
      expect(upgraded.selectedId, entries.single.id);
      await upgraded.remove(entries.single.id);
      final restarted = create();
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(restarted.entries, isEmpty);
      expect(restarted.enabled, isFalse);
      expect(restarted.autoSwitch, isTrue);
    },
  );

  // Existing imported credentials and selection must survive upgrading to a build without private assets.
  test('saved source still works when built-in assets are absent', () async {
    final store = MemoryPlaybackStore();
    final old = MusicSourceController(
      store: store,
      script: SourceScript(sourceCode('Old builtin')),
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(old.dispose);
    await old.setEnabled(true);
    final public = MusicSourceController(
      store: store,
      createRuntime: (_) async => SourceRuntimeFake(),
    );
    addTearDown(public.dispose);
    await public.initialize();
    expect(public.selectedId, 'builtin');
    expect(public.selected?.script.script, old.script.script);
    expect(public.enabled, isTrue);
  });
}
