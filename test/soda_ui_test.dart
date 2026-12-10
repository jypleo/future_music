import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';
import 'package:mygo_music_mobile/core/models/charts.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/models/radio.dart';
import 'package:mygo_music_mobile/core/models/soda_discover.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_login.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/discover/discover_screen.dart';
import 'package:mygo_music_mobile/features/library/library_screen.dart';

import 'quality_test_support.dart';

class _FakeSodaRepo
    implements PlatformRepository, SodaDiscoverRepository, SodaCookieLogin {
  int moreCalls = 0;
  String? playedSceneId;
  String? playedRadioId;
  String? loggedInCookie;
  Profile? _profile;

  @override
  MusicPlatform get platform => MusicPlatform.soda;
  @override
  Future<void> initialize() async {}
  @override
  String get playbackScope => _profile == null ? 'soda:guest' : 'soda:u1';
  @override
  set onPlaybackScopeChanged(void Function(String scope)? callback) {}
  @override
  Future<Profile?> account() async => _profile;
  @override
  Future<LoginQr> createLoginQr() async =>
      const LoginQr(key: 'k', instruction: '扫码', url: 'https://example.com');
  @override
  Future<int> pollLoginQr(String key) async => 801;
  @override
  void cancelLogin() {}
  @override
  Future<void> logout() async => _profile = null;

  @override
  Future<Profile> loginWithCookie(String cookie) async {
    loggedInCookie = cookie;
    _profile = const Profile('soda:u1', '汽水用户', null);
    return _profile!;
  }

  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async =>
      const DiscoverFeed(
        dailySongs: [Song(id: 'soda:1', name: '推荐曲一', artist: '歌手甲')],
        recommendedPlaylists: [],
        charts: [],
        featuredPlaylists: [],
        personalized: false,
      );

  @override
  Future<List<SodaSceneMode>> fetchSodaScenes() async => const [
    SodaSceneMode(
      id: 'local:familiar',
      name: '熟悉模式',
      preferenceMode: 'familiar',
    ),
    SodaSceneMode(id: 'scene:42', name: '深夜 EMO', sceneModeId: 42),
  ];

  @override
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCards() async =>
      const SodaDiscoverCardPage(
        cards: [
          SodaDiscoverCard(
            id: 'soda:p1',
            title: '夜间律动歌单',
            subtitle: '20 首',
            trackCount: 20,
          ),
          SodaDiscoverCard(
            id: 'soda:radio:r1',
            title: '城市夜色电台',
            subtitle: '电台',
            isRadio: true,
            rawRadioId: 'r1',
          ),
        ],
        hasMore: true,
        exposedRadioIds: ['r1'],
      );

  @override
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCardsMore(
    List<String> exposedRadioIds,
  ) async {
    moreCalls++;
    return const SodaDiscoverCardPage(
      cards: [
        SodaDiscoverCard(
          id: 'soda:p2',
          title: '第二页精选歌单',
          subtitle: '18 首',
          trackCount: 18,
        ),
      ],
      hasMore: false,
    );
  }

  @override
  Future<List<Song>> fetchSodaSceneTracks(SodaSceneMode mode) async {
    playedSceneId = mode.id;
    return const [Song(id: 'soda:100', name: '场景曲目', artist: '歌手乙')];
  }

  @override
  Future<List<Song>> fetchSodaRadioTracks(String radioId) async {
    playedRadioId = radioId;
    return const [Song(id: 'soda:200', name: '电台曲目', artist: '歌手丙')];
  }

  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async =>
      StreamSource(Uri.parse('https://example.com/$songId.m4a'), quality.level);

  @override
  Future<SongLyrics> lyrics(String songId) async => const SongLyrics();
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async =>
      PlaylistPage(Playlist(id: id, name: '歌单'), const [], total: 0);
  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async => const SearchPage();
  @override
  Future<List<Playlist>> userPlaylists(String userId) async => const [];
  @override
  Future<Set<String>> likedSongIds(String userId) async => const {};
  @override
  Future<List<Song>> songDetails(List<String> ids) async => const [];
  @override
  Future<void> setSongLiked(String songId, bool liked) async {}
  @override
  Future<Playlist> createPlaylist(String name) async =>
      Playlist(id: 'soda:new', name: name);
  @override
  Future<void> renamePlaylist(String id, String name) async {}
  @override
  Future<void> deletePlaylist(String id) async {}
  @override
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  }) async {}
  @override
  Future<void> setPlaylistSubscribed(String id, bool subscribed) async {}
  @override
  Future<ArtistPage> artist(String id) async =>
      ArtistPage(ArtistProfile(id: id, name: '歌手'), const []);
  @override
  Future<List<Song>> artistLatestSongs(String id) async => const [];
  @override
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0}) async =>
      const AlbumListPage([], hasMore: false, nextOffset: 0);
  @override
  Future<AlbumPage> album(String id) async =>
      AlbumPage(AlbumProfile(id: id, name: '专辑'), const []);
  @override
  Future<void> followArtist(String id, bool follow) async {}
  @override
  Future<List<MusicChart>> charts() async => const [];
  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async => const CommentPage();
  @override
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  }) async => const [];
  @override
  Future<void> likeComment(String songId, String commentId, bool liked) async {}
  @override
  Future<void> publishComment(String songId, String content) async {}
  @override
  Future<void> replyComment(
    String songId,
    String commentId,
    String content,
  ) async {}
  @override
  Future<List<Song>> personalFm(RadioMode mode) async => const [];
  @override
  Future<void> trashFm(String songId) async {}
  @override
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  }) async => const [];
  @override
  Future<SourceTrack> sourceTrack(String songId) async =>
      SourceTrack(id: songId.replaceFirst('soda:', ''));
}

void main() {
  // 汽水首页展示常用听歌模式与探索新模式卡片，点击模式或电台可启动播放并支持加载更多分页。
  testWidgets(
    'Soda discover screen plays scene modes, radios and loads more cards',
    (tester) async {
      final repo = _FakeSodaRepo();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repo, engine);
      addTearDown(() => unawaited(player.dispose()));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentPlatformProvider.overrideWithValue(MusicPlatform.soda),
            platformRepositoryProvider.overrideWithValue(repo),
            repositoryProvider.overrideWithValue(repo),
            playerProvider.overrideWithValue(player),
          ],
          child: const MaterialApp(home: Scaffold(body: DiscoverScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('soda-scenes-section')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('soda-explore-section')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('soda-scene-scene:42')), findsOneWidget);

      // 点击听歌模式播放
      await tester.tap(find.byKey(const ValueKey('soda-scene-scene:42')));
      await tester.pumpAndSettle();
      expect(repo.playedSceneId, 'scene:42');
      expect(player.state.song?.id, 'soda:100');

      // 点击探索电台卡播放
      final radioCard = find.byKey(const ValueKey('soda-card-soda:radio:r1'));
      await tester.ensureVisible(radioCard);
      await tester.pumpAndSettle();
      await tester.tap(radioCard);
      await tester.pumpAndSettle();
      expect(repo.playedRadioId, 'r1');
      expect(player.state.song?.id, 'soda:200');

      // 点击加载更多追加第二页歌单卡
      final moreBtn = find.byKey(const ValueKey('soda-explore-more'));
      await tester.ensureVisible(moreBtn);
      await tester.pumpAndSettle();
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();
      expect(repo.moreCalls, 1);
      expect(find.byKey(const ValueKey('soda-card-soda:p2')), findsOneWidget);
    },
  );

  // 汽水“我的”页提供 Cookie 导入登录入口，验证后更新账号态。
  testWidgets('Soda library screen supports cookie login flow', (tester) async {
    final repo = _FakeSodaRepo();
    final player = PlaybackCoordinator(repo, QualityEngine());
    addTearDown(() => unawaited(player.dispose()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentPlatformProvider.overrideWithValue(MusicPlatform.soda),
          platformRepositoryProvider.overrideWithValue(repo),
          repositoryProvider.overrideWithValue(repo),
          libraryRepositoryProvider.overrideWithValue(repo),
          playerProvider.overrideWithValue(player),
        ],
        child: const MaterialApp(home: Scaffold(body: LibraryScreen())),
      ),
    );
    await tester.pumpAndSettle();

    final cookieBtn = find.byKey(const ValueKey('soda-cookie-login'));
    expect(cookieBtn, findsOneWidget);
    await tester.tap(cookieBtn);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('soda-cookie-input')),
      'sessionid=mock-soda-session',
    );
    await tester.tap(find.byKey(const ValueKey('soda-cookie-submit')));
    await tester.pumpAndSettle();

    expect(repo.loggedInCookie, 'sessionid=mock-soda-session');
    expect(find.text('汽水用户'), findsOneWidget);
  });
}
