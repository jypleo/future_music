import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';

import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';

String sourceCode([String name = 'Test source']) =>
    '/*!\n * @name $name\n * @version 1\n */\n';

class SourceRuntimeFake implements MusicSourceRuntime {
  @override
  final capabilities = SourceCapabilities({
    for (final source in ['wy', 'tx'])
      source: {
        'type': 'music',
        'actions': ['musicUrl'],
        'qualitys': ['128k', '320k', 'flac', 'flac24bit'],
      },
  });
  final requests = <(String, String, Map<String, Object?>)>[];
  Future<Uri> Function(String, String, Map<String, Object?>)? respond;
  bool disposed = false;
  @override
  Future<Uri> musicUrl(String source, String type, Map<String, Object?> info) {
    requests.add((source, type, info));
    return respond?.call(source, type, info) ??
        Future.value(Uri.parse('https://audio.example/$source-$type.mp3'));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class SourceOfficialFake extends QualityRepository
    implements SourceTrackRepository {
  @override
  Future<SourceTrack> sourceTrack(String songId) async =>
      SourceTrack(id: songId);
}

class SourceHarness {
  SourceHarness() {
    controller = MusicSourceController(
      store: store,
      script: SourceScript(sourceCode()),
      createRuntime: (_) async {
        final runtime = SourceRuntimeFake();
        runtimes.add(runtime);
        return runtime;
      },
    );
  }
  final store = MemoryPlaybackStore();
  final runtimes = <SourceRuntimeFake>[];
  late final MusicSourceController controller;
}
