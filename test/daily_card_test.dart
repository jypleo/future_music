import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/features/discover/discover_screen.dart';

void main() {
  // The nested play button must start playback once without also opening the daily list.
  testWidgets('daily play and card navigation are separate gestures', (
    tester,
  ) async {
    var plays = 0;
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 350,
              child: DailyRecommendationCard(
                songs: const [Song(id: '1', name: 'Song', artist: 'Artist')],
                onOpen: () => opens++,
                onPlay: () => plays++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('daily-play')));
    await tester.pump();
    expect(plays, 1);
    expect(opens, 0);
    await tester.tap(find.byType(DailyRecommendationCard));
    await tester.pump();
    expect(opens, 1);
    expect(plays, 1);
  });
}
