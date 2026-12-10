import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/theme_controller.dart';
import 'package:mygo_music_mobile/core/storage/theme_preferences.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/features/library/music_source_setting.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/library/library_songs_screen.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_screen.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_editor.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';
import 'package:mygo_music_mobile/core/models/charts.dart';
import 'package:mygo_music_mobile/core/models/radio.dart';
import 'package:mygo_music_mobile/features/radio/radio_providers.dart';
import 'package:mygo_music_mobile/features/charts/charts_providers.dart';
import 'package:mygo_music_mobile/features/catalog/catalog_providers.dart';

import 'library_test_support.dart';
import 'quality_test_support.dart';
import 'recent_history_test.dart' show RecentHarness;

class _MusicFake extends QualityRepository {
  final playlistIds = <String>[];
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    playlistIds.add(id);
    return PlaylistPage(
      Playlist(id: id, name: 'Playlist $id'),
      qualitySongs,
      total: 2,
    );
  }
}

Future<ProviderContainer> mountLibrary(
  WidgetTester tester,
  PlaybackCoordinator player,
  LibraryFake library, {
  ThemePreferenceStore? themeStore,
  PlatformController? platforms,
  MusicSourceController? sources,
  Future<String?> Function()? sourcePicker,
  QualityRepository? repository,
  NeteaseRepository? netease,
  PlaylistEditingRepository? editor,
  CatalogRepository? catalog,
  ChartsRepository? charts,
  RadioRepository? radio,
  DiscoverFeed feed = const DiscoverFeed(),
  Profile? profile = const Profile('user', 'Listener', null),
  double textScale = 1,
  Size size = const Size(430, 932),
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final reviewFont = Platform.environment['MOBILE_REVIEW_FONT'];
  if (reviewFont != null) {
    await tester.runAsync(() async {
      final font = ByteData.sublistView(await File(reviewFont).readAsBytes());
      for (final family in [
        'Roboto',
        '.SF Pro Text',
        '.SF Pro Display',
        '.AppleSystemUIFont',
        'CupertinoSystemText',
        'CupertinoSystemDisplay',
      ]) {
        await (FontLoader(family)..addFont(Future.value(font))).load();
      }
      final icons = Platform.environment['MOBILE_REVIEW_ICONS'];
      if (icons != null) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(
                ByteData.sublistView(await File(icons).readAsBytes()),
              ),
            ))
            .load();
      }
    });
  }
  final container = ProviderContainer(
    overrides: [
      playerProvider.overrideWithValue(player),
      themeStoreProvider.overrideWithValue(themeStore),
      if (platforms != null)
        platformControllerProvider.overrideWithValue(platforms),
      if (sources != null)
        musicSourceControllerProvider.overrideWithValue(sources),
      if (sourcePicker != null)
        sourceFilePickerProvider.overrideWithValue(sourcePicker),
      if (platforms == null)
        repositoryProvider.overrideWithValue(repository ?? QualityRepository()),
      if (netease != null) neteaseProvider.overrideWithValue(netease),
      if (platforms == null)
        libraryRepositoryProvider.overrideWithValue(library),
      if (editor != null)
        playlistEditingRepositoryProvider.overrideWithValue(editor),
      if (catalog != null) catalogRepositoryProvider.overrideWithValue(catalog),
      if (charts != null) chartsRepositoryProvider.overrideWithValue(charts),
      if (radio != null) radioRepositoryProvider.overrideWithValue(radio),
      if (platforms == null) accountProvider.overrideWith((_) async => profile),
      if (platforms == null) discoverProvider.overrideWith((_) async => feed),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: const ValueKey('library-review-frame'),
        child: const MusicApp(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('我的'));
  await tester.pumpAndSettle();
  return container;
}

Future<void> saveLibraryFrame(WidgetTester tester, String name) async {
  final path = Platform.environment['MOBILE_FRAMES'];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('library-review-frame')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$path/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  // Tapping a collection group and its row must navigate to the matching playlist and play its songs through the existing coordinator.
  testWidgets(
    'created and collected playlist navigation retains the right source',
    (tester) async {
      final library = LibraryFake();
      final repository = _MusicFake();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await mountLibrary(tester, player, library, repository: repository);
      await saveLibraryFrame(tester, 'library-created');
      await tester.tap(find.text('收藏歌单 1'));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'library-collected');
      await tester.tap(find.byKey(const ValueKey('library-playlist-saved')));
      await tester.pumpAndSettle();
      expect(repository.playlistIds.single, 'saved');
      expect(find.byType(PlaylistScreen), findsOneWidget);
      await tester.tap(find.byType(SongTile).first);
      await tester.pumpAndSettle();
      expect(player.state.queue.map((e) => e.song.id), ['1', '2']);
      expect(engine.playing, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建歌单 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-playlist-made')));
      await tester.pumpAndSettle();
      expect(repository.playlistIds.last, 'made');
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );

  // Removing a like from a song menu must update the library while its playing queue stays intact, and the player heart must share that state.
  testWidgets('liked library menus and player heart share confirmed state', (
    tester,
  ) async {
    final library = LibraryFake();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    final container = await mountLibrary(tester, player, library);
    await tester.tap(find.byKey(const ValueKey('library-liked')));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'library-liked');
    await tester.tap(find.byKey(const ValueKey('play-library-songs')));
    await tester.pumpAndSettle();
    expect(player.state.queue.length, 2);
    await tester.tap(find.byKey(const ValueKey('song-actions-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('song-toggle-like')));
    await tester.pumpAndSettle();
    expect(container.read(likedSongsProvider).requireValue, {'1'});
    expect(library.liked, {'1'});
    expect(player.state.queue.length, 2);
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消喜欢'));
    await tester.pumpAndSettle();
    expect(container.read(likedSongsProvider).requireValue, isEmpty);
    expect(library.liked, isEmpty);
    expect(player.state.playing, isTrue);
    await tester.tap(find.byTooltip('收起播放器'));
    await tester.pumpAndSettle();
    expect(find.byType(SongTile).hitTestable(), findsNothing);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Guest users can open/play real local history and cancel/confirm clearing it without stopping audio or making personal API calls.
  testWidgets('guest history plays and clears independently of the queue', (
    tester,
  ) async {
    final h = RecentHarness();
    await h.player.playSongs(qualitySongs);
    h.advance(5);
    final library = LibraryFake();
    await mountLibrary(tester, h.player, library, profile: null);
    await tester.tap(find.byKey(const ValueKey('library-recent')));
    await tester.pumpAndSettle();
    expect(find.byType(LibrarySongsScreen), findsOneWidget);
    await saveLibraryFrame(tester, 'library-recent');
    await tester.tap(find.byType(SongTile).hitTestable());
    await tester.pumpAndSettle();
    expect(h.player.state.queue.length, 1);
    expect(h.engine.playing, isTrue);
    await tester.tap(find.byTooltip('清空最近播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(h.history.state.entries.length, 1);
    await tester.tap(find.byTooltip('清空最近播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-clear-history')));
    await tester.pumpAndSettle();
    expect(h.history.state.entries, isEmpty);
    expect(h.player.state.queue.length, 1);
    expect(h.engine.playing, isTrue);
    expect(library.playlistRequests, isEmpty);
    expect(library.likedRequests, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(h.dispose());
  });

  // Pull-to-refresh must fetch new library data and recover a failed playlist request without clearing a paused queue.
  testWidgets(
    'library refresh retries its sections and keeps playback unchanged',
    (tester) async {
      final library = LibraryFake()
        ..onPlaylists = (_) => Future.error(const MusicFailure('offline'));
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(qualitySongs);
      await player.pause();
      await player.seek(const Duration(seconds: 31));
      await mountLibrary(tester, player, library);
      library.onPlaylists = null;
      final scroll = find
          .descendant(
            of: find.byType(RefreshIndicator).hitTestable(),
            matching: find.byType(CustomScrollView),
          )
          .hitTestable();
      await tester.drag(scroll, const Offset(0, 500));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(library.playlistRequests.length, 2);
      expect(library.likedRequests.length, 2);
      expect(player.state.position.inSeconds, 31);
      expect(player.state.playing, isFalse);
      expect(engine.loaded.length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );
  // Large-text shortcuts and native iOS edge-back must remain reachable without changing a paused song or its progress.
  testWidgets('large text library routes support iOS interactive back', (
    tester,
  ) async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    await player.playSongs(qualitySongs);
    await player.pause();
    await player.seek(const Duration(seconds: 26));
    final container = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      textScale: 1.6,
      size: const Size(390, 844),
    );
    await saveLibraryFrame(tester, 'library-large-text');
    for (final key in ['library-liked', 'library-recent']) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(find.byType(LibrarySongsScreen), findsOneWidget);
      await tester.dragFrom(const Offset(1, 320), const Offset(350, 0));
      await tester.pumpAndSettle();
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/library',
      );
      expect(player.state.playing, isFalse);
      expect(player.state.position.inSeconds, 26);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  // 在播放器点击喜欢新歌曲后，进入“喜欢的音乐”页面应立即在第一行看到该歌曲。
  testWidgets('liking a song from player places it at the top of liked songs', (
    tester,
  ) async {
    final library = LibraryFake()..liked = {'2'};
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    await player.playSongs(qualitySongs);
    await mountLibrary(tester, player, library);
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('喜欢音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起播放器'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-liked')));
    await tester.pumpAndSettle();
    final tiles = tester.widgetList<SongTile>(find.byType(SongTile)).toList();
    expect(tiles.map((tile) => tile.song.id), ['1', '2']);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
