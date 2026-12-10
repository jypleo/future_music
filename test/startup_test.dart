import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/startup.dart';

void main() {
  // Initialization must run once through parent rebuilds, block home input until ready, and hand off as soon as it completes.
  testWidgets('startup waits for initialization without adding a delay', (
    tester,
  ) async {
    final pending = Completer<Widget>();
    var starts = 0;
    var clicks = 0;
    final visual = Completer<void>();
    Future<Widget> initialize() {
      starts++;
      return pending.future;
    }

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(() async {
      await precacheImage(
        const AssetImage('assets/branding/mark.png'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/branding/wordmark.png'),
        context,
      );
    });
    await tester.pumpWidget(
      StartupApp(initialize: initialize, onVisualReady: visual.complete),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BrandSplash), findsOneWidget);
    await tester.pumpWidget(StartupApp(initialize: initialize));
    expect(starts, 1);
    expect(visual.isCompleted, isTrue);
    expect(find.byKey(const ValueKey('home-action')), findsNothing);
    pending.complete(
      MaterialApp(
        home: Scaffold(
          body: TextButton(
            key: const ValueKey('home-action'),
            onPressed: () => clicks++,
            child: const Text('Play'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BrandSplash), findsNothing);
    await tester.tap(find.byKey(const ValueKey('home-action')));
    expect(clicks, 1);
  });

  // FutureBuilder retains its previous error while retrying; the retry action must disappear immediately so it cannot start concurrent initialization.
  testWidgets(
    'startup failure retries once and clears old error while pending',
    (tester) async {
      final first = Completer<Widget>();
      final second = Completer<Widget>();
      var starts = 0;
      await tester.pumpWidget(
        StartupApp(
          initialize: () => ++starts == 1 ? first.future : second.future,
        ),
      );
      first.completeError(StateError('fake initialization failure'));
      await tester.pumpAndSettle();
      final retry = find.byKey(const ValueKey('startup-retry'));
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(starts, 2);
      expect(retry, findsNothing);
      expect(find.byType(BrandSplash), findsOneWidget);
      second.complete(
        const MaterialApp(
          home: Scaffold(body: SizedBox(key: ValueKey('home-ready'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-ready')), findsOneWidget);
      expect(find.byType(BrandSplash), findsNothing);
    },
  );

  // A large-font startup failure on a short landscape display must keep its recovery button reachable by scrolling.
  testWidgets('short landscape startup error can recover with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(812, 320);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var starts = 0;
    await tester.pumpWidget(
      StartupApp(
        initialize: () async {
          if (++starts == 1) throw StateError('fake failure');
          return const MaterialApp(
            home: Scaffold(body: SizedBox(key: ValueKey('home-ready'))),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    final retry = find.byKey(const ValueKey('startup-retry'));
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(starts, 2);
    expect(find.byKey(const ValueKey('home-ready')), findsOneWidget);
  });
}
