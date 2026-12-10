import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/startup.dart';
import 'package:mygo_music_mobile/app/theme.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';

import 'catalog_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';

class _BrandRepo extends CatalogFake {
  @override
  Future<SongLyrics> lyrics(String songId) async => SongLyrics(
    lrc: List.generate(
      20,
      (i) =>
          '[00:${(i * 3).toString().padLeft(2, '0')}.00]${['风从山谷吹过', '带走漫长的夜色', '让旋律停在这一刻', '我们继续向山而行'][i % 4]}',
    ).join('\n'),
  );
}

void main() {
  // Export representative brand screens for visual inspection, without asserting labels or individual color values.
  testWidgets('brand screens visual review', (tester) async {
    final repo = _BrandRepo();
    final player = PlaybackCoordinator(repo, QualityEngine());
    final c = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      catalog: repo,
      repository: repo,
      feed: const DiscoverFeed(
        dailySongs: catalogSongs,
        personalized: true,
        recommendedPlaylists: [
          Playlist(id: '31', name: '山野与晚风', creator: '音乐编辑', count: 24),
          Playlist(id: '32', name: '夜行旋律', count: 18),
        ],
      ),
    );
    await saveLibraryFrame(tester, 'brand-library');
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-discover');
    await player.playSongs(catalogSongs);
    await player.pause();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-player');
    await tester.tap(find.byKey(const ValueKey('player-artwork')));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-lyrics');
    await tester.tapAt(const Offset(15, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('播放队列').last);
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-queue');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('playback-quality')));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-quality');
    await tester.tap(find.byTooltip('关闭音质选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起播放器'));
    await tester.pumpAndSettle();
    unawaited(c.read(routerProvider).push('/album/21'));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-album');
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('library-review-frame'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: musicTheme(),
          home: const BrandSplash(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final context = tester.element(find.byType(BrandSplash));
      await precacheImage(
        const AssetImage('assets/branding/mark.png'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/branding/wordmark.png'),
        context,
      );
    });
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'brand-splash');
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  }, skip: Platform.environment['MOBILE_FRAMES'] == null);
}
