import 'dart:async';

import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

const qualitySongs = [
  Song(id: '1', name: 'Song one', artist: 'Artist'),
  Song(id: '2', name: 'Song two', artist: 'Artist'),
];

StreamSource qualitySource(AudioQuality quality, {String song = '1'}) =>
    StreamSource(
      Uri.parse('https://audio.example/$song-${quality.level}.mp3'),
      quality.level,
    );

class QualityRepository implements MusicRepository {
  final requests = <(String, AudioQuality)>[];
  Future<StreamSource> Function(String, AudioQuality)? respond;
  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) {
    requests.add((songId, quality));
    return respond?.call(songId, quality) ??
        Future.value(qualitySource(quality, song: songId));
  }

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

class QualityEngine implements PlaybackEngine {
  final controller = StreamController<EngineEvent>.broadcast(sync: true);
  final loaded = <Uri>[];
  final seeks = <Duration>[];
  Future<void> Function(Uri)? beforeLoad;
  Uri? uri;
  bool playing = false;
  Duration position = Duration.zero;
  static const duration = Duration(minutes: 4);
  Duration loadedDuration = duration;
  int playCalls = 0;
  double volume = 1;
  final volumes = <double>[];
  Future<void> Function(double)? beforeVolume;

  @override
  Future<void> setVolume(double next) async {
    volumes.add(next);
    await beforeVolume?.call(next);
    volume = next;
  }

  void publish({bool completed = false}) => controller.add(
    EngineEvent(
      playing: playing,
      position: position,
      duration: loadedDuration,
      completed: completed,
    ),
  );
  @override
  Stream<EngineEvent> get events => controller.stream;
  @override
  Future<Duration?> load(Uri next, {Map<String, String>? headers}) async {
    loaded.add(next);
    await beforeLoad?.call(next);
    uri = next;
    position = Duration.zero;
    playing = false;
    publish();
    return loadedDuration;
  }

  @override
  Future<void> play() async {
    playCalls++;
    playing = true;
    publish();
  }

  @override
  Future<void> pause() async {
    playing = false;
    publish();
  }

  @override
  Future<void> seek(Duration next) async {
    seeks.add(next);
    position = next;
    publish();
  }

  @override
  Future<void> stop() async {
    playing = false;
    uri = null;
    publish();
  }

  @override
  Future<void> dispose() => controller.close();
}

Future<void> settleQuality() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.value();
  }
}
