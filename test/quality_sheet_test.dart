import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/app/theme.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/now_playing/quality_sheet.dart';

import 'quality_test_support.dart';

void main() {
  // Opening the quality entry and tapping an option must replace audio, preserve progress and disclose downgrade.
  testWidgets(
    'quality sheet sends a choice and reports the actual returned quality',
    (tester) async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 42));
      final response = Completer<StreamSource>();
      repository.respond = (_, _) => response.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [playerProvider.overrideWithValue(player)],
          child: MaterialApp(
            theme: musicTheme(),
            home: const Scaffold(body: Center(child: QualityButton())),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('playback-quality')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quality-jymaster')));
      await tester.pump();
      expect(repository.requests.last, ('1', AudioQuality.jymaster));
      expect(player.state.pendingQuality, AudioQuality.jymaster);
      expect(engine.loaded.length, 1);
      // The server can legitimately return a lower-quality source for this account.
      response.complete(qualitySource(AudioQuality.exhigh));
      await tester.pumpAndSettle();
      expect(player.state.preferredQuality, AudioQuality.jymaster);
      expect(player.state.quality, 'exhigh');
      expect(player.state.position.inSeconds, 42);
      expect(player.state.playing, isTrue);
      expect(find.byKey(const ValueKey('quality-notice')), findsOneWidget);
      await tester.tap(find.byTooltip('关闭音质选择'));
      await tester.pumpAndSettle();
      expect(find.byType(QualitySheet), findsNothing);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );

  // Scrolling to the smallest bitrate must still send the correct command while playback is paused.
  testWidgets('scrolling quality choices can change a paused song', (
    tester,
  ) async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(qualitySongs);
    await player.pause();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playerProvider.overrideWithValue(player)],
        child: MaterialApp(
          theme: musicTheme(),
          home: const Scaffold(body: QualitySheet()),
        ),
      ),
    );
    await tester.pump();
    final option = find.byKey(const ValueKey('quality-standard'));
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(repository.requests.last, ('1', AudioQuality.standard));
    expect(player.state.quality, 'standard');
    expect(player.state.playing, isFalse);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
