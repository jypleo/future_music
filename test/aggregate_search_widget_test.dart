import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/adaptive_frame.dart';
import 'package:mygo_music_mobile/app/content_scope.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/catalog/catalog_providers.dart';
import 'package:mygo_music_mobile/features/now_playing/player_screen.dart';
import 'package:mygo_music_mobile/features/now_playing/comments_screen.dart';
import 'package:mygo_music_mobile/features/now_playing/quality_sheet.dart';

import 'aggregate_search_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';

void main() {
  // The desktop player uses the active song's platform for quality choices and switches lyrics and likes when a mixed queue advances.
  testWidgets('desktop mixed queue changes content context with the song', (
    tester,
  ) async {
    final wy = AggregateRepository(MusicPlatform.netease);
    final qq = AggregateRepository(MusicPlatform.qq);
    final player = PlaybackCoordinator(wy, QualityEngine());
    final runtime = PlatformController(
      repositories: {MusicPlatform.netease: wy, MusicPlatform.qq: qq},
      player: player,
      current: MusicPlatform.netease,
      playback: {},
    );
    addTearDown(() async {
      await runtime.dispose();
      unawaited(player.dispose());
    });
    final root = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      platforms: runtime,
      size: const Size(1280, 800),
    );
    await player.playSongs([qq.song('1'), wy.song('2')]);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(DesktopTransport),
        matching: find.byType(QualityButton),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quality-lossless')));
    await tester.pumpAndSettle();
    expect(qq.calls.where((c) => c == 'stream:qq:1'), hasLength(2));
    expect(wy.calls.where((c) => c.startsWith('stream:')), isEmpty);
    await tester.tap(find.byTooltip('关闭音质选择'));
    await tester.pumpAndSettle();
    root.read(routerProvider).push('/player');
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'aggregate-desktop-player');
    expect(qq.calls, contains('lyrics:qq:1'));
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byTooltip('下一首'),
      ),
    );
    await tester.pumpAndSettle();
    expect(player.state.song!.id, '2');
    expect(wy.calls, containsAll(['stream:2', 'lyrics:2']));
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byTooltip('喜欢音乐'),
      ),
    );
    await tester.pumpAndSettle();
    expect(wy.likes, contains('2'));
    expect(qq.likes, isEmpty);
    expect(runtime.current, MusicPlatform.netease);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  // Opening and playing a QQ playlist from aggregate results keeps global navigation, account and repository on NetEase, including after returning.
  testWidgets(
    'foreign playlist playback preserves global platform and routes interactions',
    (tester) async {
      final wy = AggregateRepository(MusicPlatform.netease);
      final qq = AggregateRepository(MusicPlatform.qq);
      final player = PlaybackCoordinator(wy, QualityEngine());
      final runtime = PlatformController(
        repositories: {MusicPlatform.netease: wy, MusicPlatform.qq: qq},
        player: player,
        current: MusicPlatform.netease,
        playback: {},
      );
      addTearDown(() async {
        await runtime.dispose();
        unawaited(player.dispose());
      });
      final root = await mountLibrary(
        tester,
        player,
        LibraryFake(),
        platforms: runtime,
      );
      await tester.tap(find.text('搜索').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '音乐');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'aggregate-search-songs');
      await tester.tap(find.byKey(const ValueKey('search-category-playlists')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'aggregate-search-playlists');
      await tester.tap(find.byKey(const ValueKey('search-playlist-qq:31')));
      await tester.pumpAndSettle();
      expect(qq.calls, contains('playlist:qq:31'));
      expect(wy.calls, isNot(contains('playlist:qq:31')));
      await saveLibraryFrame(tester, 'aggregate-foreign-playlist');
      await tester.tap(find.byType(SongTile).first);
      await tester.pumpAndSettle();
      expect(player.state.song!.id, 'qq:1');
      expect(qq.calls, contains('stream:qq:1'));
      expect(root.read(repositoryProvider), same(wy));
      expect(root.read(accountProvider).value!.id, '123');
      expect(runtime.current, MusicPlatform.netease);

      // Overlay scopes must use the QQ account for both the picker and its nested create dialog.
      await tester.tap(find.byKey(const ValueKey('song-actions-qq:1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-toggle-like')));
      await tester.pumpAndSettle();
      expect(qq.likes, contains('qq:1'));
      expect(wy.likes, isEmpty);
      await tester.tap(find.byKey(const ValueKey('song-actions-qq:1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-add-to-playlist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-to-new-playlist')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('playlist-name-input')),
        'Collection',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
      await tester.pumpAndSettle();
      expect(qq.calls, containsAll(['create:Collection', 'add:qq:new:qq:1']));
      expect(
        wy.calls.any((c) => c.startsWith('create:') || c.startsWith('add:')),
        isFalse,
      );
      final content = root.read(contentContainerProvider(MusicPlatform.qq));
      expect(content.read(accountProvider).value!.id, 'qq:123');
      await content.read(artistPageProvider('qq:11').future);
      await content.read(albumPageProvider('qq:21').future);
      expect(qq.calls, containsAll(['artist:qq:11', 'album:qq:21']));

      root.read(routerProvider).push('/player');
      await tester.pumpAndSettle();
      expect(qq.calls, contains('lyrics:qq:1'));
      // The player and the song menus share one foreign-platform like controller.
      expect(
        find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.byTooltip('取消喜欢'),
        ),
        findsOneWidget,
      );
      await saveLibraryFrame(tester, 'aggregate-foreign-player');
      await tester.tap(find.byTooltip('查看评论'));
      await tester.pumpAndSettle();
      expect(find.byType(CommentsScreen), findsOneWidget);
      expect(qq.calls, contains('comments:qq:1'));
      expect(wy.calls.any((c) => c.contains('qq:')), isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      root.read(routerProvider).pop();
      await tester.pumpAndSettle();
      root.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(root.read(searchProvider).query, '音乐');
      expect(runtime.current, MusicPlatform.netease);
      expect(player.state.song!.id, 'qq:1');
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(root.read(accountProvider).value!.id, '123');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  // Filtering QQ and retrying a partial failure works on a narrow large-text screen without affecting the app mode.
  testWidgets(
    'platform filters and partial retry remain usable at large text',
    (tester) async {
      final wy = AggregateRepository(MusicPlatform.netease);
      final qq = AggregateRepository(MusicPlatform.qq)
        ..onSearch = (_, _, _) async => throw const MusicFailure('offline');
      final player = PlaybackCoordinator(wy, QualityEngine());
      final runtime = PlatformController(
        repositories: {MusicPlatform.netease: wy, MusicPlatform.qq: qq},
        player: player,
        current: MusicPlatform.netease,
        playback: {},
      );
      addTearDown(() async {
        await runtime.dispose();
        unawaited(player.dispose());
      });
      final root = await mountLibrary(
        tester,
        player,
        LibraryFake(),
        platforms: runtime,
        size: const Size(390, 844),
        textScale: 1.6,
      );
      await tester.tap(find.text('搜索').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'query');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(root.read(searchProvider).songs, hasLength(2));
      qq.onSearch = null;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(root.read(searchProvider).songs, hasLength(4));
      final filter = find.byKey(const ValueKey('search-platform-qq'));
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(
        root.read(searchProvider).songs.every((s) => s.id.startsWith('qq:')),
        isTrue,
      );
      expect(runtime.current, MusicPlatform.netease);
      expect(wy.searches.length, 1);
      await saveLibraryFrame(tester, 'aggregate-search-large-text');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
