import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

class _Repository implements MusicRepository {
  final requests = <String, Completer<StreamSource>>{};
  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) => (requests[songId] ??= Completer<StreamSource>()).future;
  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async =>
      const DiscoverFeed();
  @override
  Future<SongLyrics> lyrics(String songId) async => const SongLyrics();
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async =>
      const PlaylistPage(Playlist(id: 'p', name: 'p'), [], total: 0);
  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async => const SearchPage();
}

class _Engine implements PlaybackEngine {
  final eventsController = StreamController<EngineEvent>.broadcast();
  final loaded = <Uri>[];
  int plays = 0;
  @override
  Stream<EngineEvent> get events => eventsController.stream;
  @override
  Future<Duration?> load(Uri uri, {Map<String, String>? headers}) async {
    loaded.add(uri);
    return const Duration(minutes: 3);
  }

  @override
  Future<void> play() async {
    plays++;
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() => eventsController.close();
}

void main() {
  test(
    'a late stream lookup cannot replace the song selected afterwards',
    () async {
      final repository = _Repository();
      final engine = _Engine();
      final coordinator = PlaybackCoordinator(repository, engine);
      final songs = [
        const Song(id: 'slow', name: 'slow', artist: 'artist'),
        const Song(id: 'latest', name: 'latest', artist: 'artist'),
      ];

      final firstSelection = coordinator.playSongs(songs);
      await Future<void>.delayed(Duration.zero);
      final secondSelection = coordinator.select(1);
      await Future<void>.delayed(Duration.zero);
      repository.requests['latest']!.complete(
        StreamSource(Uri.parse('https://audio.example/latest.mp3'), 'exhigh'),
      );
      await secondSelection;
      repository.requests['slow']!.complete(
        StreamSource(Uri.parse('https://audio.example/slow.mp3'), 'exhigh'),
      );
      await firstSelection;

      expect(coordinator.state.song?.id, 'latest');
      expect(engine.loaded.map((uri) => uri.path), ['/latest.mp3']);
      await coordinator.dispose();
    },
  );

  test(
    'natural completion advances only once for one engine completion event',
    () async {
      final repository = _Repository();
      final engine = _Engine();
      final coordinator = PlaybackCoordinator(repository, engine);
      final start = coordinator.playSongs([
        const Song(id: 'one', name: 'one', artist: 'artist'),
        const Song(id: 'two', name: 'two', artist: 'artist'),
      ]);
      await Future<void>.delayed(Duration.zero);
      repository.requests['one']!.complete(
        StreamSource(Uri.parse('https://audio.example/one.mp3'), 'exhigh'),
      );
      await start;
      engine.eventsController.add(const EngineEvent(completed: true));
      engine.eventsController.add(const EngineEvent(completed: true));
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.state.song?.id, 'two');
      expect(repository.requests.keys, containsAll(['one', 'two']));
      await coordinator.dispose();
    },
  );
}
