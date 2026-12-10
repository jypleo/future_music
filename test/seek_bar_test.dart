import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/now_playing/seek_bar.dart';

void main() {
  // Releasing the progress thumb commits one seek; dragging alone stays local.
  testWidgets('seeking previews a drag and submits only after release', (
    tester,
  ) async {
    final seeks = <Duration>[];
    const snapshot = PlaybackSnapshot(
      queue: [QueueEntry(1, Song(id: '1', name: 'song', artist: 'artist'))],
      index: 0,
      duration: Duration(minutes: 3),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: PlaybackSeekBar(snapshot, onSeek: seeks.add),
            ),
          ),
        ),
      ),
    );
    final start = tester.getTopLeft(find.byType(Slider)) + const Offset(30, 24);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();
    expect(seeks, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(seeks.single, greaterThan(const Duration(seconds: 30)));
  });

  // A drag belonging to the previous entry must not seek the replacement song.
  testWidgets('changing songs during a drag cancels its pending seek', (
    tester,
  ) async {
    final seeks = <Duration>[];
    var entry = 1;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Center(
                child: SizedBox(
                  width: 300,
                  child: PlaybackSeekBar(
                    PlaybackSnapshot(
                      queue: [
                        QueueEntry(
                          entry,
                          Song(id: '$entry', name: 'song', artist: 'artist'),
                        ),
                      ],
                      index: 0,
                      duration: const Duration(minutes: 3),
                    ),
                    onSeek: seeks.add,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    final start = tester.getTopLeft(find.byType(Slider)) + const Offset(30, 24);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    rebuild(() => entry = 2);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(seeks, isEmpty);
  });
}
