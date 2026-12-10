import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/catalog/artist_screen.dart';
import 'package:mygo_music_mobile/features/now_playing/player_screen.dart';

import 'back_navigation_test.dart' show edgeBack;
import 'catalog_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';

Finder key(String value) => find.byKey(ValueKey(value));
Future<void> tap(WidgetTester tester, String value) async {
  final target = key(value).hitTestable();
  if (target.evaluate().isEmpty) {
    await tester.ensureVisible(key(value).last);
    await tester.pumpAndSettle();
  }
  await tester.tap(key(value).hitTestable().last);
  await tester.pumpAndSettle();
}

void main() {
  // Song menus, album credits and artist album rows must navigate to real IDs and return one level without disturbing playback.
  testWidgets('catalog navigation and iOS edge back retain playing queue', (
    tester,
  ) async {
    final repo = CatalogFake();
    final player = PlaybackCoordinator(repo, QualityEngine());
    await player.playSongs(catalogSongs);
    final c = await mountLibrary(tester, player, LibraryFake(), catalog: repo);
    unawaited(c.read(routerProvider).push('/album/21'));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'album');
    await tap(tester, 'song-actions-102');
    await tap(tester, 'song-view-artist');
    await tap(tester, 'choose-artist-12');
    expect(repo.artistReads.last, '12');
    expect(find.byType(ArtistScreen), findsOneWidget);
    await edgeBack(tester);
    expect(find.byType(ArtistScreen), findsNothing);
    await tap(tester, 'artist-credit-11');
    expect(repo.artistReads.last, '11');
    await saveLibraryFrame(tester, 'artist');
    await tap(tester, 'artist-albums-tab');
    await saveLibraryFrame(tester, 'artist-albums');
    await tap(tester, 'artist-album-21');
    expect(repo.albumReads.last, '21');
    await edgeBack(tester);
    expect(find.byType(ArtistScreen), findsOneWidget);
    await edgeBack(tester);
    expect(find.byType(ArtistScreen), findsNothing);
    expect(player.state.queue.map((e) => e.song.id), ['101', '102']);
    expect(player.state.song?.id, '101');
    expect(player.state.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  // Playing a selected hot/latest/album row must replace the queue with that displayed source, while liking does not start playback.
  testWidgets('catalog play sources and likes use shared player and library', (
    tester,
  ) async {
    final repo = CatalogFake();
    final library = LibraryFake();
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(tester, player, library, catalog: repo);
    unawaited(c.read(routerProvider).push('/artist/11'));
    await tester.pumpAndSettle();
    await tap(tester, 'catalog-like-101');
    expect(library.liked.contains('101'), isTrue);
    expect(player.state.queue, isEmpty);
    await tap(tester, 'catalog-song-102');
    expect(player.state.song?.id, '102');
    expect(player.state.queue.map((e) => e.song.id), ['101', '102']);
    await tap(tester, 'artist-latest-songs');
    await tap(tester, 'catalog-play-all');
    expect(player.state.queue.single.song.id, '103');
    await tap(tester, 'artist-hot-songs');
    await tap(tester, 'artist-latest-songs');
    expect(repo.latestReads.length, 1);
    unawaited(c.read(routerProvider).push('/album/21'));
    await tester.pumpAndSettle();
    await tap(tester, 'catalog-play-all');
    expect(player.state.song?.id, '101');
    await tap(tester, 'catalog-song-102');
    expect(player.state.song?.id, '102');
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // A failed album page must retain earlier albums and retry the same offset from the load-more control.
  testWidgets('album pagination failure retries without losing earlier rows', (
    tester,
  ) async {
    final repo = CatalogFake();
    var fail = true;
    repo.onAlbums = (_, offset) async {
      if (offset == 0) {
        return AlbumListPage([catalogAlbum], hasMore: true, nextOffset: 30);
      }
      if (fail) throw const MusicFailure('分页失败');
      return const AlbumListPage(
        [AlbumProfile(id: '22', name: '第二张专辑')],
        hasMore: false,
        nextOffset: 31,
      );
    };
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(tester, player, LibraryFake(), catalog: repo);
    unawaited(c.read(routerProvider).push('/artist/11'));
    await tester.pumpAndSettle();
    await tap(tester, 'artist-albums-tab');
    await tap(tester, 'artist-albums-more');
    expect(key('artist-album-21'), findsOneWidget);
    fail = false;
    await tap(tester, 'artist-albums-more');
    expect(repo.albumOffsets, [0, 30, 30]);
    await tap(tester, 'artist-album-22');
    expect(repo.albumReads.last, '22');
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Follow writes stay locked through repeated taps and pull-to-refresh; a rejected write must leave the retry target unchanged.
  testWidgets('follow serializes writes and keeps failed state retryable', (
    tester,
  ) async {
    final repo = CatalogFake();
    var pending = Completer<void>();
    repo.onFollow = (_, _) => pending.future;
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(tester, player, LibraryFake(), catalog: repo);
    unawaited(c.read(routerProvider).push('/artist/11'));
    await tester.pumpAndSettle();
    await tester.tap(key('artist-follow'));
    await tester.pump();
    await tester.tap(key('artist-follow'));
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 400));
    await tester.pump(const Duration(seconds: 1));
    expect(repo.follows, [('11', true)]);
    expect(repo.artistReads.length, 1);
    pending.completeError(const MusicFailure('关注失败'));
    await tester.pumpAndSettle();
    pending = Completer<void>();
    await tester.tap(key('artist-follow'));
    await tester.pump();
    expect(repo.follows, [('11', true), ('11', true)]);
    pending.complete();
    await tester.pumpAndSettle();
    repo.onFollow = (_, _) async {};
    await tap(tester, 'artist-follow');
    expect(repo.follows.last, ('11', false));
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Legacy restored tracks hydrate missing catalog IDs only on demand before opening the selected artist, without altering their queue.
  testWidgets('old playback song resolves artist links on demand', (
    tester,
  ) async {
    final repo = CatalogFake();
    final library = LibraryFake()
      ..onDetails = (_) async => [catalogSongs.first];
    final player = PlaybackCoordinator(repo, QualityEngine());
    await player.playSongs(const [
      Song(id: '101', name: '旧歌曲', artist: '北山乐队'),
    ]);
    await mountLibrary(tester, player, library, catalog: repo);
    expect(library.detailRequests, isEmpty);
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await tap(tester, 'player-view-artist');
    expect(library.detailRequests, [
      ['101'],
    ]);
    expect(repo.artistReads, ['11']);
    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(player.state.song?.artists, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  // An account reload during legacy-link lookup must prevent the old callback from opening a page in the refreshed session.
  testWidgets('late legacy links do not navigate across account reload', (
    tester,
  ) async {
    final pending = Completer<List<Song>>();
    final repo = CatalogFake();
    final library = LibraryFake()..onDetails = (_) => pending.future;
    final player = PlaybackCoordinator(repo, QualityEngine());
    await player.playSongs(const [
      Song(id: '101', name: '旧歌曲', artist: '北山乐队'),
    ]);
    final c = await mountLibrary(tester, player, library, catalog: repo);
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(key('player-view-artist'));
    await tester.pump();
    c.invalidate(accountProvider);
    await tester.pumpAndSettle();
    pending.complete([catalogSongs.first]);
    await tester.pumpAndSettle();
    expect(repo.artistReads, isEmpty);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // A late successful follow from an invalidated account must not flip the refreshed page to followed.
  testWidgets('late follow success cannot alter refreshed account state', (
    tester,
  ) async {
    final pending = Completer<void>();
    final repo = CatalogFake()..onFollow = (_, _) => pending.future;
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(tester, player, LibraryFake(), catalog: repo);
    unawaited(c.read(routerProvider).push('/artist/11'));
    await tester.pumpAndSettle();
    await tester.tap(key('artist-follow'));
    await tester.pump();
    c.invalidate(accountProvider);
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    repo.onFollow = (_, _) async {};
    await tap(tester, 'artist-follow');
    expect(repo.follows, [('11', true), ('11', true)]);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Large text and long names must keep descriptions scrollable and song controls usable on a narrow screen.
  testWidgets('large catalog text and descriptions remain usable', (
    tester,
  ) async {
    final repo = CatalogFake()..name = '一个名字非常非常长的独立音乐乐队与合作伙伴';
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      catalog: repo,
      textScale: 1.6,
      size: const Size(375, 812),
    );
    unawaited(c.read(routerProvider).push('/artist/11'));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'artist-large');
    await tap(tester, 'artist-description');
    final scroll = find.ancestor(
      of: find.byType(SelectableText),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(scroll, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      tester
          .state<ScrollableState>(
            find
                .descendant(of: scroll, matching: find.byType(Scrollable))
                .first,
          )
          .position
          .pixels,
      greaterThan(0),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'catalog-song-101');
    expect(player.state.song?.id, '101');
    unawaited(c.read(routerProvider).push('/album/21'));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'album-large');
    await tap(tester, 'album-description');
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
