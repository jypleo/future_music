import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/adaptive_frame.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/now_playing/lyrics_view.dart';
import 'package:mygo_music_mobile/features/now_playing/player_screen.dart';

import 'back_navigation_test.dart' show startApp;

Future<void> wideSize(WidgetTester tester, Size size) async {
  final reviewFont = Platform.environment['MOBILE_REVIEW_FONT'];
  if (reviewFont != null) {
    await tester.runAsync(() async {
      final font = ByteData.sublistView(await File(reviewFont).readAsBytes());
      for (final family in [
        'Roboto',
        '.AppleSystemUIFont',
        '.SF Pro Text',
        '.SF Pro Display',
        'CupertinoSystemText',
        'CupertinoSystemDisplay',
        'Segoe UI',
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
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
}

Future<void> frame(WidgetTester tester, String name) async {
  final dir = Platform.environment['MOBILE_FRAMES'];
  if (dir == null) return;
  final element = find.byType(Overlay).first;
  final boundary = tester
      .element(element)
      .findAncestorRenderObjectOfType<RenderRepaintBoundary>();
  if (boundary == null) return;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$dir/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  // Resizing across navigation breakpoints must keep search input, navigation history, queue and playback position.
  testWidgets(
    'resizing preserves search and player state across navigation layouts',
    (tester) async {
      final app = await startApp(
        tester,
        captureFrames: Platform.environment.containsKey('MOBILE_FRAMES'),
      );
      await wideSize(tester, const Size(1440, 900));
      await tester.tap(find.text('搜索').hitTestable());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'draft search');
      final text = tester.widget<TextField>(find.byType(TextField)).controller!;
      await wideSize(tester, const Size(430, 932));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller,
        same(text),
      );
      expect(text.text, 'draft search');
      await wideSize(tester, const Size(1024, 768));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller,
        same(text),
      );
      expect(app.player.state.position.inSeconds, 42);
      expect(app.player.state.queue.length, 2);
      expect(app.engine.loaded.length, 1);
      expect(app.engine.playing, isTrue);
      await frame(tester, 'desktop-search');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  // Playback shortcuts must work after opening the player and leave text editing and popup routes untouched.
  testWidgets(
    'desktop shortcuts play seek skip and ignore text input',
    (tester) async {
      final app = await startApp(
        tester,
        captureFrames: Platform.environment.containsKey('MOBILE_FRAMES'),
      );
      await wideSize(tester, const Size(1280, 800));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(app.player.state.position.inSeconds, 47);
      final modifier =
          Theme.of(tester.element(find.byType(AdaptiveFrame))).platform ==
              TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(app.player.state.song?.id, '2');
      // Skipping starts the new song even when the previous one was paused.
      expect(app.engine.playing, isTrue);
      app.container.read(routerProvider).push('/player');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.container.read(routerProvider).canPop(), isFalse);
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);
      expect(app.player.state.position, Duration.zero);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);
      expect(app.player.state.position, Duration.zero);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  // Wide-player lyrics must remain seekable while desktop controls and nested routes share the one audio engine.
  testWidgets(
    'wide player lyrics seek and sidebar navigation retain playback',
    (tester) async {
      final app = await startApp(
        tester,
        captureFrames: Platform.environment.containsKey('MOBILE_FRAMES'),
      );
      await wideSize(tester, const Size(1440, 900));
      app.container.read(routerProvider).push('/player');
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPane), findsOneWidget);
      final row = find.byKey(const ValueKey('lyric-5'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(app.player.state.position.inSeconds, 50);
      expect(app.engine.playing, isTrue);
      await frame(tester, 'desktop-player');
      await tester.tap(find.text('我的').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(app.player.state.position.inSeconds, 50);
      expect(app.engine.loaded.length, 1);
      await wideSize(tester, const Size(800, 600));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  // Clicking desktop transport controls must drive the coordinator and preserve the queue when returning from a detail route.
  testWidgets(
    'desktop transport survives detail routes and window minimization size',
    (tester) async {
      final app = await startApp(
        tester,
        captureFrames: Platform.environment.containsKey('MOBILE_FRAMES'),
      );
      await wideSize(tester, const Size(1280, 800));
      app.container.read(routerProvider).push('/daily');
      await tester.pumpAndSettle();
      // 宽屏详情页已展示底部常驻 DesktopTransport，不应重复显示手机版 MiniPlayer。
      expect(tester.getSize(find.byType(MiniPlayer)).height, 0);
      final controls = find.byType(DesktopTransport);
      await tester.tap(
        find.descendant(of: controls, matching: find.byTooltip('下一首')),
      );
      await tester.pumpAndSettle();
      expect(app.player.state.song?.id, '2');
      await tester.tap(
        find.descendant(of: controls, matching: find.byTooltip('暂停')),
      );
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);
      await wideSize(tester, const Size(760, 600));
      app.container.read(routerProvider).push('/player');
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      expect(app.player.state.queue.length, 2);
      expect(app.engine.playing, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
