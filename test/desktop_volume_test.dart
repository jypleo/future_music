import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/core/widgets/desktop_volume_button.dart';
import 'package:mygo_music_mobile/features/now_playing/player_screen.dart';

import 'adaptive_desktop_test.dart' show wideSize, frame;
import 'back_navigation_test.dart' show startApp;

void main() {
  // Desktop slider, mute and keyboard input control the shared engine without seeking or pausing, across both player surfaces and narrow windows.
  testWidgets(
    'desktop volume gestures and mute share state across layouts',
    (tester) async {
      final app = await startApp(
        tester,
        captureFrames: Platform.environment.containsKey('MOBILE_FRAMES'),
      );
      await wideSize(tester, const Size(1280, 800));
      await tester.tap(find.byType(DesktopVolumeButton));
      await tester.pumpAndSettle();
      final slider = find.byKey(const ValueKey('volume-slider'));
      final rect = tester.getRect(slider);
      await tester.dragFrom(
        Offset(rect.right - 24, rect.center.dy),
        Offset(-rect.width * .5, 0),
      );
      await tester.pumpAndSettle();
      final level = app.engine.volume;
      expect(level, greaterThan(.1));
      expect(level, lessThan(.7));
      expect(app.player.state.volume, level);
      expect(app.player.state.position.inSeconds, 42);
      expect(app.engine.playing, isTrue);
      await tester.tap(find.byKey(const ValueKey('volume-mute')));
      await tester.pumpAndSettle();
      expect(app.engine.volume, 0);
      expect(app.engine.playing, isTrue);
      await tester.tap(find.byKey(const ValueKey('volume-mute')));
      await tester.pumpAndSettle();
      expect(app.engine.volume, level);

      // Focus the slider, then arrow keys must adjust volume instead of the global seek shortcut.
      await tester.tap(slider);
      await tester.pumpAndSettle();
      final beforeKey = app.engine.volume;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(app.engine.volume, greaterThan(beforeKey));
      expect(app.player.state.position.inSeconds, 42);
      await frame(tester, 'desktop-volume-dialog');
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      final chosen = app.engine.volume;
      app.container.read(routerProvider).push('/player');
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      await tester.tap(find.byType(DesktopVolumeButton));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, chosen);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      app.container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      await wideSize(tester, const Size(800, 600));
      await frame(tester, 'desktop-volume-compact');
      expect(tester.takeException(), isNull);
      await wideSize(tester, const Size(760, 600));
      await tester.tap(find.byType(DesktopVolumeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('volume-mute')));
      await tester.pumpAndSettle();
      expect(app.engine.volume, 0);
      expect(app.engine.loaded, hasLength(1));
      expect(app.player.state.position.inSeconds, 42);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  // Volume remains adjustable before a queue exists and failed native writes leave the music and dialog usable.
  testWidgets(
    'empty queue volume and recoverable engine failure',
    (tester) async {
      final app = await startApp(tester);
      await app.player.stop();
      await wideSize(tester, const Size(1024, 768));
      await tester.tap(find.byType(DesktopVolumeButton));
      await tester.pumpAndSettle();
      app.engine.beforeVolume = (_) async =>
          throw StateError('native unavailable');
      await tester.tap(find.byKey(const ValueKey('volume-mute')));
      await tester.pumpAndSettle();
      expect(app.player.state.volumeError, isNotNull);
      expect(app.player.state.error, isNull);
      expect(app.engine.volume, 1);
      app.engine.beforeVolume = null;
      await tester.tap(find.byKey(const ValueKey('volume-mute')));
      await tester.pumpAndSettle();
      expect(app.engine.volume, 0);
      expect(app.player.state.volumeError, isNull);
      expect(app.player.state.queue, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
