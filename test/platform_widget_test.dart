import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'library_test_support.dart';
import 'quality_test_support.dart';
import 'qq_test_support.dart';

class _PlatformFake extends NeteaseRepository {
  _PlatformFake(this.platform, {this.profile})
    : super(storage: QqMemorySession());
  @override
  final MusicPlatform platform;
  Profile? profile;
  Completer<SearchPage>? searchResult;
  final searches = <String>[];
  @override
  String get playbackScope => '${platform.name}:guest';
  @override
  Future<Profile?> account() async => profile;
  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async =>
      const DiscoverFeed();
  @override
  Future<List<Playlist>> userPlaylists(String id) async => [];
  @override
  Future<Set<String>> likedSongIds(String id) async => {};
  @override
  Future<({Set<String> ids, Map<String, Song> songs})> likedPlaylistSongs(
    String userId,
  ) async => (ids: await likedSongIds(userId), songs: const <String, Song>{});
  @override
  Future<StreamSource> stream(
    String id, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async => qualitySource(quality, song: id);
  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    searches.add(query);
    return searchResult?.future ??
        SearchPage(
          songs: [
            Song(
              id: platform.isQq ? 'qq:42' : '42',
              name: '${platform.name} result',
              artist: 'Artist',
            ),
          ],
          total: 1,
        );
  }

  @override
  Future<LoginQr> createLoginQr() async => LoginQr(
    key: 'synthetic',
    instruction: '请使用 QQ 扫描二维码并确认登录',
    image: Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG1sAAAAASUVORK5CYII=',
      ),
    ),
  );
  @override
  Future<int> pollLoginQr(String key) async => 801;
}

void main() {
  // Choosing a platform through My Music must stop audio, reset navigation while aggregate search continues to include both adapters.
  testWidgets(
    'switching through My Music routes content and keeps accounts separate',
    (tester) async {
      final netease = _PlatformFake(
        MusicPlatform.netease,
        profile: const Profile('123', 'NetEase listener', null),
      );
      final qq = _PlatformFake(
        MusicPlatform.qq,
        profile: const Profile('qq:123', 'QQ listener', null),
      );
      final engine = QualityEngine();
      final player = PlaybackCoordinator(netease, engine);
      final runtime = PlatformController(
        repositories: {MusicPlatform.netease: netease, MusicPlatform.qq: qq},
        player: player,
        current: MusicPlatform.netease,
        playback: {},
      );
      addTearDown(() async {
        await runtime.dispose();
        unawaited(player.dispose());
      });
      final container = await mountLibrary(
        tester,
        player,
        LibraryFake(),
        platforms: runtime,
      );
      await player.playSongs(qualitySongs);
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'platform-netease-library');
      await tester.tap(find.byKey(const ValueKey('music-platform-switch')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'platform-picker');
      await tester.tap(find.byKey(const ValueKey('choose-platform-qq')));
      await tester.pumpAndSettle();
      expect(runtime.current, MusicPlatform.qq);
      expect(identical(player.repository, qq), isTrue);
      expect(engine.playing, isFalse);
      expect(player.state.song, isNull);
      expect(container.read(accountProvider).value?.id, 'qq:123');
      await saveLibraryFrame(tester, 'platform-qq-home');
      await tester.tap(find.text('搜索').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'sample');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(qq.searches, ['sample']);
      expect(netease.searches, ['sample']);
      expect(container.read(searchProvider).songs.map((song) => song.id), [
        '42',
        'qq:42',
      ]);
      await tester.tap(find.byKey(const ValueKey('search-platform-qq')));
      await tester.pumpAndSettle();
      expect(container.read(searchProvider).songs.single.id, 'qq:42');
      expect(runtime.current, MusicPlatform.qq);
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'platform-qq-library');
      await tester.tap(find.byKey(const ValueKey('music-platform-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('choose-platform-netease')));
      await tester.pumpAndSettle();
      expect(container.read(accountProvider).value?.id, '123');
      expect(runtime.current, MusicPlatform.netease);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  // An old search completing after a mode change must not populate the new platform's search controller.
  testWidgets('late search results never enter the selected platform', (
    tester,
  ) async {
    final netease = _PlatformFake(MusicPlatform.netease)
      ..searchResult = Completer<SearchPage>();
    final qq = _PlatformFake(MusicPlatform.qq);
    final player = PlaybackCoordinator(netease, QualityEngine());
    final runtime = PlatformController(
      repositories: {MusicPlatform.netease: netease, MusicPlatform.qq: qq},
      player: player,
      current: MusicPlatform.netease,
      playback: {},
    );
    addTearDown(() async {
      await runtime.dispose();
      unawaited(player.dispose());
    });
    final container = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      platforms: runtime,
    );
    final old = container.read(searchProvider.notifier).search('old');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('music-platform-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('choose-platform-qq')));
    await tester.pumpAndSettle();
    netease.searchResult!.complete(SearchPage(songs: qualitySongs, total: 2));
    await old;
    await tester.pumpAndSettle();
    expect(container.read(searchProvider).songs, isEmpty);
    expect(container.read(searchProvider).query, isEmpty);
    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录 QQ 音乐'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
