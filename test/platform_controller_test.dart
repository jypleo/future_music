import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/playback_persistence.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';
import 'package:mygo_music_mobile/core/storage/recent_history.dart';
import 'package:mygo_music_mobile/core/storage/quality_preferences.dart';

import 'playback_restore_test_support.dart';
import 'recent_history_test.dart' show MemoryRecentStore;
import 'quality_test_support.dart';
import 'qq_test_support.dart';

class PlatformHarness {
  PlatformHarness({SharedPreferences? preferences}) {
    final neteaseQuality = preferences == null
        ? null
        : QualityPreferences(preferences);
    final qqQuality = preferences == null
        ? null
        : QualityPreferences(preferences, key: 'qq.playback.preferredQuality');
    netease = NeteaseRepository(storage: QqMemorySession());
    final http = QqHttpFake()
      ..respond = (r) {
        if (QqHttpFake.request(r)['method'] == 'CgiGetTrackInfo') {
          return QqHttpFake.result(r, {
            'tracks': [qqTrack],
          });
        }
        return QqHttpFake.result(r, {
          'midurlinfo': [
            {'purl': 'complete.mp3'},
          ],
          'sip': ['https://audio.example/'],
        });
      };
    qq = http.repository();
    neteasePersistence = PlaybackPersistence(
      neteaseStore,
      netease.playbackScope,
    );
    qqPersistence = PlaybackPersistence(qqStore, qq.playbackScope);
    neteaseHistory = RecentHistory(
      neteaseRecent,
      netease.playbackScope,
      elapsed: () => elapsed,
    );
    qqHistory = RecentHistory(
      qqRecent,
      qq.playbackScope,
      elapsed: () => elapsed,
    );
    player = PlaybackCoordinator(
      netease,
      engine,
      persistence: neteasePersistence,
      recentHistory: neteaseHistory,
      initialQuality: neteaseQuality?.quality ?? AudioQuality.exhigh,
      saveQuality: neteaseQuality?.save,
    );
    controller = PlatformController(
      repositories: {MusicPlatform.netease: netease, MusicPlatform.qq: qq},
      player: player,
      current: MusicPlatform.netease,
      preferences: preferences,
      playback: {
        MusicPlatform.netease: PlatformPlayback(
          persistence: neteasePersistence,
          history: neteaseHistory,
          quality: neteaseQuality,
        ),
        MusicPlatform.qq: PlatformPlayback(
          persistence: qqPersistence,
          history: qqHistory,
          quality: qqQuality,
        ),
      },
    );
  }
  late final NeteaseRepository netease;
  late final PlatformRepository qq;
  late final PlaybackCoordinator player;
  late final PlatformController controller;
  final engine = QualityEngine();
  final neteaseStore = MemoryPlaybackStore(), qqStore = MemoryPlaybackStore();
  final neteaseRecent = MemoryRecentStore(), qqRecent = MemoryRecentStore();
  late final PlaybackPersistence neteasePersistence, qqPersistence;
  late final RecentHistory neteaseHistory, qqHistory;
  Duration elapsed = Duration.zero;
  Future<void> dispose() async {
    await controller.dispose();
    await player.dispose();
    await neteaseHistory.dispose();
    await qqHistory.dispose();
  }
}

void main() {
  // A delayed preference write must finish in its original platform before the target quality is restored.
  test('quality preferences and pending writes stay platform scoped', () async {
    SharedPreferences.setMockInitialValues({
      'playback.preferredQuality': 'hires',
      'qq.playback.preferredQuality': 'standard',
    });
    final prefs = await SharedPreferences.getInstance();
    final h = PlatformHarness(preferences: prefs);
    addTearDown(h.dispose);
    h.player.repository = QualityRepository();
    await h.player.playSongs(qualitySongs);
    expect(h.player.state.preferredQuality, AudioQuality.hires);
    final started = Completer<void>(), finish = Completer<void>();
    h.player.saveQuality = (quality) async {
      started.complete();
      await finish.future;
      await QualityPreferences(prefs).save(quality);
    };
    await h.player.changeQuality(AudioQuality.lossless);
    await started.future;
    final switching = h.controller.select(MusicPlatform.qq);
    await settleQuality();
    expect(h.controller.switching, isTrue);
    expect(h.engine.playing, isFalse);
    finish.complete();
    await switching;
    expect(h.player.state.preferredQuality, AudioQuality.standard);
    expect(prefs.getString('playback.preferredQuality'), 'lossless');
    expect(prefs.getString('qq.playback.preferredQuality'), 'standard');
    await h.player.playSongs([
      const Song(id: 'qq:42', name: 'QQ song', artist: 'Singer'),
    ]);
    await h.player.changeQuality(AudioQuality.higher);
    await settleQuality();
    await h.controller.select(MusicPlatform.netease);
    expect(h.player.state.preferredQuality, AudioQuality.lossless);
    expect(prefs.getString('qq.playback.preferredQuality'), 'higher');
    await h.controller.select(MusicPlatform.qq);
    expect(h.player.state.preferredQuality, AudioQuality.higher);
  });

  // A platform switch must preserve each paused queue, progress and catalog links while keeping the same audio engine.
  test(
    'switching platforms restores separate paused queues and progress',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final h = PlatformHarness(preferences: prefs);
      addTearDown(h.dispose);
      final source = QualityRepository();
      h.player.repository = source;
      await h.player.playSongs(qualitySongs);
      await h.player.seek(const Duration(seconds: 43));
      await h.controller.select(MusicPlatform.qq);
      expect(h.player.state.song, isNull);
      expect(h.engine.playing, isFalse);
      expect(
        PlaybackRecord.decode(h.neteaseStore.value!)
            .snapshot
            .position
            .inSeconds,
        43,
      );
      final qqSong = const Song(
        id: 'qq:42',
        name: 'QQ song',
        artist: 'Singer',
        albumId: 'qq:album-mid',
        artists: [ArtistRef('qq:singer-mid', 'Singer')],
      );
      await h.player.playSongs([qqSong]);
      await h.player.seek(const Duration(seconds: 61));
      final loaded = h.engine.loaded.length;
      await h.controller.select(MusicPlatform.netease);
      expect(identical(h.player.engine, h.engine), isTrue);
      expect(h.player.state.song?.id, '1');
      expect(h.player.state.position.inSeconds, 43);
      expect(h.player.state.playing, isFalse);
      expect(h.engine.loaded.length, loaded);
      await h.controller.select(MusicPlatform.qq);
      expect(h.player.state.song?.id, 'qq:42');
      expect(h.player.state.song?.albumId, 'qq:album-mid');
      expect(h.player.state.song?.artists.single.id, 'qq:singer-mid');
      expect(h.player.state.position.inSeconds, 61);
      expect(h.player.state.playing, isFalse);
      expect(prefs.getString('music.platform'), 'qq');
    },
  );

  // Pending old-platform stream results must not start audio after switching to another platform.
  test(
    'switch cancels a pending source before target-platform playback',
    () async {
      final h = PlatformHarness();
      addTearDown(h.dispose);
      final pending = Completer<StreamSource>(), started = Completer<void>();
      h.player.repository = QualityRepository()
        ..respond = (_, _) {
          started.complete();
          return pending.future;
        };
      final old = h.player.playSongs(qualitySongs);
      await started.future;
      await h.controller.select(MusicPlatform.qq);
      await h.player.playSongs([
        const Song(id: 'qq:42', name: 'QQ song', artist: 'Singer'),
      ]);
      final uri = h.engine.uri;
      pending.complete(qualitySource(AudioQuality.exhigh));
      await old;
      expect(h.engine.uri, uri);
      expect(h.player.state.song?.id, 'qq:42');
      expect(h.player.state.playing, isTrue);
    },
  );

  // Recently played tracks remain private to their platform and reappear when that platform is selected again.
  test(
    'recent history survives switching without mixing platform identities',
    () async {
      final h = PlatformHarness();
      addTearDown(h.dispose);
      h.player.repository = QualityRepository();
      await h.player.playSongs(qualitySongs);
      h.elapsed = const Duration(seconds: 6);
      h.engine.publish();
      await h.player.checkpoint();
      expect(h.neteaseHistory.state.entries.single.song.id, '1');
      await h.controller.select(MusicPlatform.qq);
      expect(h.player.recentHistory?.state.entries, isEmpty);
      await h.player.playSongs([
        const Song(id: 'qq:42', name: 'QQ song', artist: 'Singer'),
      ]);
      h.elapsed = const Duration(seconds: 12);
      h.engine.publish();
      await h.player.checkpoint();
      expect(h.qqHistory.state.entries.single.song.id, 'qq:42');
      await h.controller.select(MusicPlatform.netease);
      expect(h.player.recentHistory?.state.entries.single.song.id, '1');
      expect(h.qqRecent.value, isNotNull);
    },
  );
}
