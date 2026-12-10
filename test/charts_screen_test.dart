import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/charts.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/charts/charts_providers.dart';
import 'package:mygo_music_mobile/features/charts/charts_screen.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_screen.dart';

import 'catalog_test_support.dart';
import 'charts_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';

Future<(ProviderContainer, PlaybackCoordinator)> mountCharts(
  WidgetTester tester,
  ChartsFake repo, {
  double textScale = 1,
  Size size = const Size(430, 932),
}) async {
  final player = PlaybackCoordinator(repo, QualityEngine());
  final c = await mountLibrary(
    tester,
    player,
    LibraryFake(),
    repository: repo,
    catalog: repo,
    charts: repo,
    textScale: textScale,
    size: size,
  );
  await tester.tap(find.text('搜索'));
  await tester.pumpAndSettle();
  return (c, player);
}

void main() {
  // The search entry opens charts; a chart opens the matching playlist and explicit play uses its real songs without navigation interrupting playback.
  testWidgets('search charts entry navigates and plays through playlist', (
    tester,
  ) async {
    final repo = ChartsFake();
    final (c, player) = await mountCharts(tester, repo);
    await player.playSongs(catalogSongs, index: 1);
    await player.pause();
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'charts-search-entry');
    await tester.tap(find.byKey(const ValueKey('search-charts-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(ChartsScreen), findsOneWidget);
    expect(repo.chartReads, 1);
    expect(repo.playlistReads, isEmpty);
    expect(player.state.song?.id, catalogSongs[1].id);
    await saveLibraryFrame(tester, 'charts-official');
    await tester.tap(find.byKey(const ValueKey('chart-official-100')));
    await tester.pumpAndSettle();
    expect(repo.playlistReads.last, '100');
    expect(find.byType(PlaylistScreen), findsOneWidget);
    expect(player.state.song?.id, catalogSongs[1].id);
    await tester.tap(find.text('播放全部'));
    await tester.pumpAndSettle();
    expect(player.state.index, 0);
    expect(
      player.state.queue.map((entry) => entry.song.id),
      catalogSongs.map((s) => s.id),
    );
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('charts-all')));
    await tester.pumpAndSettle();
    expect(repo.chartReads, 1);
    await saveLibraryFrame(tester, 'charts-all');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('chart-grid-108')),
      300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('charts-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chart-grid-108')));
    await tester.pumpAndSettle();
    expect(repo.playlistReads.last, '108');
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-charts-entry')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // An in-progress search survives opening recommended charts and returning from the playlist.
  testWidgets('charts shortcut preserves active search', (tester) async {
    final repo = ChartsFake();
    final (c, player) = await mountCharts(tester, repo);
    await tester.enterText(find.byType(TextField), '山');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('排行榜'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chart-recommend-104')));
    await tester.pumpAndSettle();
    expect(repo.playlistReads.last, '104');
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(c.read(searchProvider).query, '山');
    expect(repo.searches.length, 1);
    expect(find.text(catalogSongs.first.name), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Initial failure retries once, and pull-to-refresh recovers from an empty result without crashing narrow large-text layouts.
  testWidgets('charts retry refresh empty state and large text', (
    tester,
  ) async {
    final repo = ChartsFake()
      ..onCharts = () async => throw const MusicFailure('offline');
    final (_, player) = await mountCharts(
      tester,
      repo,
      textScale: 1.6,
      size: const Size(360, 800),
    );
    await tester.tap(find.byKey(const ValueKey('search-charts-entry')));
    await tester.pumpAndSettle();
    expect(repo.chartReads, 1);
    repo.onCharts = () async => [];
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(repo.chartReads, 2);
    repo.onCharts = () async => sampleCharts;
    await tester.drag(
      find.byKey(const ValueKey('charts-scroll')),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    expect(repo.chartReads, 3);
    await saveLibraryFrame(tester, 'charts-large');
    await tester.tap(find.byKey(const ValueKey('charts-all')));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'charts-all-large');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Changing accounts invalidates pending chart reads so late data cannot replace the current session.
  test('charts ignore late results from a previous account', () async {
    var profile = const Profile('old', '旧账号', null);
    final late = Completer<List<MusicChart>>();
    final repo = ChartsFake()..onCharts = () => late.future;
    final c = ProviderContainer(
      overrides: [
        chartsRepositoryProvider.overrideWithValue(repo),
        accountProvider.overrideWith((_) async => profile),
      ],
    );
    addTearDown(c.dispose);
    await c.read(accountProvider.future);
    c.listen(chartsProvider, (_, _) {});
    c.read(chartsProvider);
    repo.onCharts = () async => [sampleCharts[1]];
    profile = const Profile('new', '新账号', null);
    c.invalidate(accountProvider);
    await c.read(accountProvider.future);
    await c.read(chartsProvider.future);
    late.complete([sampleCharts.first]);
    await c.pump();
    expect(c.read(chartsProvider).requireValue.single.playlist.id, '101');
  });
}
