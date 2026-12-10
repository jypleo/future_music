import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/app/theme.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/now_playing/lyrics_view.dart';

import 'quality_test_support.dart';
import 'catalog_test_support.dart';
import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;

class _TimedRepository extends CatalogFake {
  @override
  Future<SongLyrics> lyrics(String songId) async => const SongLyrics(
    lrc: '[00:03.00]普通歌词',
    yrc:
        '[3000,4000](3000,1000,0)风从(4000,1000,0)山谷(5000,2000,0)吹过\n'
        '[8000,4000](8000,1000,0)让(9000,1000,0)旋律(10000,2000,0)停在这一刻\n'
        '[13000,7000](13000,2000,0)山与海之间的长长旅程 (15000,5000,0)We keep singing along through the mountains and the sea\n'
        '[21000,4000](21000,2000,0)我们继续(23000,2000,0)向山而行',
  );
}

final _lines = List.generate(
  60,
  (i) => LyricLine(Duration(seconds: i * 10), 'Lyric line $i'),
);

Widget _visual({
  required String id,
  required Duration position,
  required PlaybackCoordinator player,
}) => ProviderScope(
  overrides: [
    lyricsProvider(id).overrideWith((_) async => _lines),
    playerProvider.overrideWithValue(player),
  ],
  child: MaterialApp(
    theme: musicTheme(),
    home: Scaffold(
      body: SizedBox(
        height: 450,
        child: PlayerVisual(
          song: Song(id: id, name: 'Song', artist: 'Artist'),
          position: position,
          artwork: const Center(
            child: SizedBox(
              width: 220,
              height: 220,
              child: ColoredBox(color: MusicColors.elevated),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  // Lyrics must stay on the latest reached timestamp and not highlight the first line before it starts.
  test('lyric timeline handles intro, duplicate timestamps and completion', () {
    final lines = [
      const LyricLine(Duration(seconds: 5), 'one'),
      const LyricLine(Duration(seconds: 10), 'two'),
      const LyricLine(Duration(seconds: 10), 'translation'),
    ];
    expect(activeLyricIndex(lines, Duration.zero), -1);
    expect(activeLyricIndex(lines, const Duration(seconds: 5)), 0);
    expect(activeLyricIndex(lines, const Duration(seconds: 10)), 2);
    expect(activeLyricIndex(lines, const Duration(minutes: 5)), 2);
    expect(activeLyricIndex([], Duration.zero), -1);
  });

  // Tapping artwork opens lyrics; text taps and vertical scrolling must not close them, but either margin must.
  testWidgets(
    'artwork and both lyric margins switch views without stealing lyric gestures',
    (tester) async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs([
        const Song(id: 'one', name: 'Song', artist: 'Artist'),
      ]);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        unawaited(player.dispose());
      });
      await tester.pumpWidget(
        _visual(
          id: 'one',
          position: const Duration(seconds: 150),
          player: player,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-artwork')));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPane), findsOneWidget);
      final scroll = tester
          .widget<ListView>(find.byKey(const ValueKey('lyrics-scroll')))
          .controller!;
      expect(scroll.offset, greaterThan(0));
      await tester.tap(find.byKey(const ValueKey('lyric-15')));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPane), findsOneWidget);
      expect(engine.position, const Duration(seconds: 150));
      await tester.drag(
        find.byKey(const ValueKey('lyrics-scroll')),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPane), findsOneWidget);
      expect(find.byKey(const ValueKey('lyrics-follow')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lyrics-follow')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lyrics-follow')), findsNothing);
      final row = tester.getRect(find.byKey(const ValueKey('lyric-row-15')));
      final text = tester.getRect(find.byKey(const ValueKey('lyric-15')));
      await tester.tapAt(Offset(text.left - 12, row.center.dy));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-artwork')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-artwork')));
      await tester.pumpAndSettle();
      final nextRow = tester.getRect(
        find.byKey(const ValueKey('lyric-row-15')),
      );
      final nextText = tester.getRect(find.byKey(const ValueKey('lyric-15')));
      await tester.tapAt(Offset(nextText.right + 12, nextRow.center.dy));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPane), findsNothing);
    },
  );

  // Playback seeking must move the lyric viewport to the reached line instead of leaving the intro visible.
  testWidgets(
    'playback positions recenter lyrics and a new song resets its viewport',
    (tester) async {
      Widget pane(String id, Duration position) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: LyricsPane(
              key: ValueKey(id),
              lines: _lines,
              position: position,
            ),
          ),
        ),
      );
      await tester.pumpWidget(pane('one', Duration.zero));
      await tester.pumpAndSettle();
      var scroll = tester
          .widget<ListView>(find.byKey(const ValueKey('lyrics-scroll')))
          .controller!;
      final original = scroll.offset;
      await tester.pumpWidget(pane('one', const Duration(seconds: 250)));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(original + 500));
      expect(
        find.byKey(const ValueKey('lyric-25')).hitTestable(),
        findsOneWidget,
      );
      await tester.pumpWidget(pane('two', Duration.zero));
      await tester.pumpAndSettle();
      scroll = tester
          .widget<ListView>(find.byKey(const ValueKey('lyrics-scroll')))
          .controller!;
      expect(scroll.offset, lessThan(50));
    },
  );

  // Tapping a manually browsed line seeks through the coordinator, resumes following, and preserves pause/play intent.
  testWidgets('lyric taps seek and restore following while playing and paused', (
    tester,
  ) async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(qualitySongs);
    final container = ProviderContainer(
      overrides: [
        playerProvider.overrideWithValue(player),
        for (final song in qualitySongs)
          lyricsProvider(song.id).overrideWith((_) async => _lines),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      unawaited(player.dispose());
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: SizedBox(
              height: 450,
              child: Consumer(
                builder: (context, ref, _) {
                  final state =
                      ref.watch(playbackProvider).value ?? player.state;
                  return PlayerVisual(
                    song: state.song!,
                    position: state.position,
                    artwork: const SizedBox.expand(),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-artwork')));
    await tester.pumpAndSettle();
    for (final playing in [true, false]) {
      if (!playing) await player.pause();
      await tester.drag(
        find.byKey(const ValueKey('lyrics-scroll')),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lyrics-follow')), findsOneWidget);
      final target = find.byKey(const ValueKey('lyric-3')).hitTestable();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(player.state.position, const Duration(seconds: 30));
      expect(engine.seeks.last, const Duration(seconds: 30));
      expect(engine.playing, playing);
      expect(player.state.playing, playing);
      expect(find.byKey(const ValueKey('lyrics-follow')), findsNothing);
    }
    // A queued gesture from the old song must not seek the newly selected song.
    await player.next();
    final count = engine.seeks.length;
    await tester.tap(find.byKey(const ValueKey('lyric-3')));
    await tester.pumpAndSettle();
    expect(engine.seeks.length, count);
  });

  // Real word timings and mixed-language wrapping must follow playback seeks without starting an idle ticker.
  testWidgets('word lyrics track seeking and remain idle when paused', (
    tester,
  ) async {
    final repository = _TimedRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    final container = await mountLibrary(
      tester,
      player,
      LibraryFake(),
      repository: repository,
      catalog: repository,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    });
    await player.playSongs(catalogSongs);
    await player.pause();
    await player.seek(const Duration(milliseconds: 4500));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-artwork')));
    await tester.pumpAndSettle();
    var timed = tester.widget<WordTimedLyric>(find.byType(WordTimedLyric));
    expect(timed.line.words[1].progress(timed.position), .5);
    await saveLibraryFrame(tester, 'lyrics-word-progress');
    await player.seek(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    timed = tester.widget<WordTimedLyric>(find.byType(WordTimedLyric));
    expect(timed.line.time, const Duration(seconds: 13));
    expect(timed.line.words.last.progress(timed.position), .2);
    await saveLibraryFrame(tester, 'lyrics-wrapped');
    await player.seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(WordTimedLyric), findsNothing);
    await tester.tap(find.byKey(const ValueKey('lyric-0')));
    await tester.pumpAndSettle();
    expect(engine.position, const Duration(seconds: 3));
    expect(engine.playing, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(container.read(playerProvider), same(player));
  });
}
