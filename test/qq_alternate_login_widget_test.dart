import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';
import 'qq_alternate_login_test_support.dart';
import 'qq_test_support.dart';

Future<void> mountQq(
  WidgetTester tester,
  QqAppLoginHarness h, {
  double textScale = 1,
}) async {
  final player = PlaybackCoordinator(h.repo, QualityEngine());
  final platforms = PlatformController(
    repositories: {
      MusicPlatform.qq: h.repo,
      MusicPlatform.netease: NeteaseRepository(storage: QqMemorySession()),
    },
    player: player,
    current: MusicPlatform.qq,
    playback: {},
  );
  addTearDown(() async {
    await platforms.dispose();
    unawaited(player.dispose());
  });
  await mountLibrary(
    tester,
    player,
    LibraryFake(),
    platforms: platforms,
    profile: null,
    textScale: textScale,
    size: const Size(390, 844),
  );
}

void main() {
  // Selecting WeChat must create that QR, refresh its request, and prevent further polling after cancellation on either platform.
  testWidgets(
    'WeChat selection refreshes and cancels its own QR',
    (tester) async {
      final h = QqAppLoginHarness();
      await mountQq(tester, h);
      await tester.tap(find.text('登录 QQ 音乐'));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'qq-login-methods');
      await tester.tap(find.byKey(const ValueKey('qq-login-wechat')));
      await tester.pumpAndSettle();
      expect(
        h.http.requests.any((r) => r.uri.host == 'open.weixin.qq.com'),
        isTrue,
      );
      expect(
        h.http.requests.any((r) => r.uri.path.endsWith('ptqrshow')),
        isFalse,
      );
      await saveLibraryFrame(tester, 'qq-wechat-login');
      await tester.tap(find.byKey(const ValueKey('refresh-login-qr')));
      await tester.pumpAndSettle();
      expect(
        h.http.requests.where((r) => r.uri.path == '/connect/qrconnect'),
        hasLength(2),
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      final requests = h.http.requests.length;
      await tester.pump(const Duration(seconds: 4));
      expect(h.http.requests, hasLength(requests));
      expect(h.store.writes, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  // A missing QQ Music App previously showed feedback behind the modal; its launch failure must remain visible and retryable inside authorization.
  testWidgets(
    'QQ Music app button launches the prepared authorization',
    (tester) async {
      final h = QqAppLoginHarness();
      final launched = <String>[];
      var launchResult = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('futuremusic/qq_music_auth'),
        (call) async {
          launched.add((call.arguments as Map)['url'] as String);
          return launchResult;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('futuremusic/qq_music_auth'),
          null,
        ),
      );
      await mountQq(tester, h, textScale: 1.4);
      await tester.tap(find.text('登录 QQ 音乐'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qq-login-app')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'qq-app-login');
      await tester.ensureVisible(find.byKey(const ValueKey('open-qq-music')));
      await tester.tap(find.byKey(const ValueKey('open-qq-music')));
      await tester.pumpAndSettle();
      expect(launched, hasLength(1));
      expect(Uri.parse(launched.single).scheme, 'qqmusic');
      expect(h.socket.closed, isFalse);
      expect(h.store.writes, 0);
      expect(find.textContaining('无法打开 QQ 音乐').hitTestable(), findsOneWidget);
      await saveLibraryFrame(tester, 'qq-app-launch-notice');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.textContaining('无法打开 QQ 音乐').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('open-qq-music')))
            .onPressed,
        isNotNull,
      );
      launchResult = true;
      await tester.ensureVisible(find.byKey(const ValueKey('open-qq-music')));
      await tester.tap(find.byKey(const ValueKey('open-qq-music')));
      await tester.pumpAndSettle();
      expect(launched, hasLength(2));
      expect(find.textContaining('无法打开 QQ 音乐'), findsNothing);
      expect(h.socket.closed, isFalse);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(h.socket.closed, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  // Expiration must close the push socket and disable same-phone authorization without persisting a session.
  testWidgets('QQ App authorization expires and releases transport', (
    tester,
  ) async {
    final h = QqAppLoginHarness();
    await mountQq(tester, h);
    await tester.tap(find.text('登录 QQ 音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qq-login-app')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 121));
    await tester.pump();
    expect(h.socket.closed, isTrue);
    expect(h.store.writes, 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('open-qq-music')),
    );
    expect(button.onPressed, isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  // Removing the login page must close the App authorization socket and leave the account unsigned.
  testWidgets('closing an App authorization releases its push connection', (
    tester,
  ) async {
    final h = QqAppLoginHarness();
    await mountQq(tester, h);
    await tester.tap(find.text('登录 QQ 音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qq-login-app')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(h.socket.closed, isTrue);
    expect(h.store.writes, 0);
    expect(tester.takeException(), isNull);
  });
}
