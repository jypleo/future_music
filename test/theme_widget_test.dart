import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/theme_controller.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/library/theme_setting.dart';

import 'catalog_test_support.dart';
import 'charts_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';
import 'theme_test.dart' show ThemeStoreFake;

Future<void> chooseTheme(WidgetTester tester, ThemeChoice choice) async {
  final setting = find.byKey(const ValueKey('library-theme'));
  await tester.ensureVisible(setting);
  await tester.pumpAndSettle();
  await tester.tap(setting);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('theme-option-${choice.name}')));
  await tester.pumpAndSettle();
}

Brightness brightness(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(ThemeSetting))).brightness;

class _LyricsRepo extends CatalogFake {
  @override
  Future<SongLyrics> lyrics(String songId) async => const SongLyrics(
    lrc: '[00:00.00]风从山谷吹过\n[00:12.00]带走漫长的夜色\n[00:24.00]让旋律停在这一刻',
  );
}

void main() {
  // Changing appearance in My Library preserves the playing queue, progress and route, and system mode responds to device changes.
  testWidgets('theme selection preserves playback and follows system', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    final store = ThemeStoreFake();
    await player.playSongs(qualitySongs);
    await player.seek(const Duration(seconds: 28));
    final container = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      themeStore: store,
    );
    final queue = player.state.queue;
    await chooseTheme(tester, ThemeChoice.light);
    expect(brightness(tester), Brightness.light);
    expect(store.theme, ThemeChoice.light);
    expect(player.state.queue, queue);
    expect(player.state.song!.id, '1');
    expect(player.state.position.inSeconds, 28);
    expect(player.state.playing, isTrue);
    expect(engine.loaded.length, 1);
    expect(
      container.read(routerProvider).routeInformationProvider.value.uri.path,
      '/library',
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    await chooseTheme(tester, ThemeChoice.dark);
    expect(brightness(tester), Brightness.dark);
    await chooseTheme(tester, ThemeChoice.system);
    expect(brightness(tester), Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(tester), Brightness.dark);
    expect(store.theme, ThemeChoice.system);
    expect(player.state.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Guests can switch themes with large text; failed persistence restores the prior appearance and reports an actionable error.
  testWidgets('guest theme changes recover from failed saves', (tester) async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    final store = ThemeStoreFake()
      ..onSave = (_) => Future.error(StateError('disk unavailable'));
    await mountLibrary(
      tester,
      player,
      LibraryFake(),
      profile: null,
      themeStore: store,
      textScale: 1.6,
      size: const Size(390, 844),
    );
    await chooseTheme(tester, ThemeChoice.light);
    expect(brightness(tester), Brightness.dark);
    expect(find.byType(SnackBar), findsOneWidget);
    store.onSave = null;
    await chooseTheme(tester, ThemeChoice.light);
    expect(brightness(tester), Brightness.light);
    await saveLibraryFrame(tester, 'light-guest-large');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Export both appearances across representative screens for human visual review, without asserting their labels or colors.
  testWidgets('theme visual review', (tester) async {
    final repo = _LyricsRepo();
    final player = PlaybackCoordinator(repo, QualityEngine());
    final container = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      repository: repo,
      catalog: repo,
      charts: ChartsFake(),
      feed: const DiscoverFeed(dailySongs: catalogSongs, personalized: true),
    );
    for (final choice in [ThemeChoice.light, ThemeChoice.dark]) {
      await chooseTheme(tester, choice);
      await saveLibraryFrame(tester, '${choice.name}-library');
      await tester.tap(find.byKey(const ValueKey('library-theme')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, '${choice.name}-sheet');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      for (final tab in ['发现', '搜索', '私人 FM']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        await saveLibraryFrame(tester, '${choice.name}-$tab');
      }
      unawaited(container.read(routerProvider).push('/charts'));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, '${choice.name}-charts');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await player.playSongs(catalogSongs);
      await player.pause();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer).hitTestable());
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, '${choice.name}-player');
      await tester.tap(find.byKey(const ValueKey('player-artwork')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, '${choice.name}-lyrics');
      await tester.tapAt(const Offset(15, 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放队列').last);
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, '${choice.name}-queue');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起播放器'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  }, skip: Platform.environment['MOBILE_FRAMES'] == null);
}
