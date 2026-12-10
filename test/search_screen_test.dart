import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/features/catalog/artist_screen.dart';
import 'package:mygo_music_mobile/features/catalog/album_screen.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_screen.dart';
import 'package:mygo_music_mobile/features/search/search_user_screen.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'catalog_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';
import 'search_test_support.dart';

void main() {
  // Submitting a query and switching tabs searches each kind; results navigate by ID and back retains the search and playback.
  testWidgets('search category results navigate without changing playback', (
    tester,
  ) async {
    final repo = SearchFake();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repo, engine);
    final library = LibraryFake();
    final c = await mountLibrary(
      tester,
      player,
      library,
      repository: repo,
      catalog: repo,
    );
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  山  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(repo.searches.single, ('山', SearchCategory.songs, 0));
    await tester.tap(find.text(catalogSongs[1].name));
    await tester.pumpAndSettle();
    expect(
      player.state.queue.map((s) => s.song.id),
      catalogSongs.map((s) => s.id),
    );
    expect(player.state.index, 1);
    await player.pause();
    await saveLibraryFrame(tester, 'search-songs');
    for (final (category, key, screen) in [
      (SearchCategory.artists, 'search-artist-11', ArtistScreen),
      (SearchCategory.albums, 'search-album-21', AlbumScreen),
      (SearchCategory.playlists, 'search-playlist-31', PlaylistScreen),
      (SearchCategory.users, 'search-user-41', SearchUserScreen),
    ]) {
      await tester.tap(
        find.byKey(ValueKey('search-category-${category.name}')),
      );
      await tester.pumpAndSettle();
      expect(repo.searches.last, ('山', category, 0));
      await saveLibraryFrame(tester, 'search-${category.name}');
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(find.byType(screen), findsOneWidget);
      if (category == SearchCategory.artists) {
        expect(repo.artistReads.last, '11');
      }
      if (category == SearchCategory.albums) expect(repo.albumReads.last, '21');
      if (category == SearchCategory.playlists) {
        expect(repo.playlistReads.last, '31');
      }
      if (category == SearchCategory.users) {
        expect(library.playlistRequests, contains('41'));
        await tester.tap(find.byKey(const ValueKey('user-playlist-made')));
        await tester.pumpAndSettle();
        expect(repo.playlistReads.last, 'made');
        c.read(routerProvider).pop();
        await tester.pumpAndSettle();
      }
      c.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(c.read(searchProvider).category, category);
      expect(c.read(searchProvider).query, '山');
      expect(player.state.song?.id, catalogSongs[1].id);
    }
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(c.read(searchProvider).page.length, 0);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // A failing category can be retried, and large text keeps the last tab reachable by horizontal scrolling.
  testWidgets('category failures retry with same kind at large text size', (
    tester,
  ) async {
    final repo = SearchFake();
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      repository: repo,
      catalog: repo,
      size: const Size(390, 844),
      textScale: 1.6,
    );
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '山');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    repo.onSearch = (_, _, _) async => throw const MusicFailure('offline');
    final users = find.byKey(const ValueKey('search-category-users'));
    await tester.ensureVisible(users);
    await tester.tap(users);
    await tester.pumpAndSettle();
    expect(c.read(searchProvider).category, SearchCategory.users);
    expect(c.read(searchProvider).error, 'offline');
    repo.onSearch = (_, _, _) async =>
        const SearchPage(users: [Profile('41', '听众', null)], total: 1);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(repo.searches.last, ('山', SearchCategory.users, 0));
    expect(c.read(searchProvider).page.users.single.id, '41');
    await saveLibraryFrame(tester, 'search-large-text');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
