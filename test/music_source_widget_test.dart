import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'music_source_test_support.dart';
import 'quality_test_support.dart';

void main() {
  // My Library's source switch and file import must change playback routing while retaining the queue and seek position on both platforms.
  testWidgets(
    'source switch and replacement retain paused playback',
    (tester) async {
      final h = SourceHarness();
      addTearDown(() {
        unawaited(h.controller.dispose());
      });
      final engine = QualityEngine();
      final player = PlaybackCoordinator(
        SourceOfficialFake(),
        engine,
        streamResolver: h.controller.resolve,
      );
      h.controller.beforeChange = player.pauseForSourceChange;
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 31));
      await mountLibrary(
        tester,
        player,
        LibraryFake(),
        sources: h.controller,
        sourcePicker: () async => sourceCode('Imported source'),
      );
      await tester.tap(find.byKey(const ValueKey('external-source-toggle')));
      await tester.pumpAndSettle();
      expect(h.controller.enabled, isTrue);
      expect(player.state.queue, hasLength(2));
      expect(player.state.position.inSeconds, 31);
      expect(engine.playing, isFalse);
      await player.play();
      await tester.pumpAndSettle();
      expect(h.runtimes.single.requests.single.$1, 'wy');
      await saveLibraryFrame(tester, 'external-source-library');
      await tester.tap(find.byKey(const ValueKey('external-source-manage')));
      await tester.pumpAndSettle();
      await saveLibraryFrame(tester, 'external-source-manager');
      await tester.tap(find.byKey(const ValueKey('source-edit-builtin')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source-import-file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source-save')));
      await tester.pumpAndSettle();
      expect(h.controller.script.name, 'Imported source');
      expect(h.controller.enabled, isTrue);
      expect(player.state.position.inSeconds, 31);
      expect(engine.playing, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  // Cancelling or rejecting a file selection must leave the chosen source and enabled state untouched.
  testWidgets('cancelled and invalid source imports preserve selection', (
    tester,
  ) async {
    final h = SourceHarness();
    addTearDown(() {
      unawaited(h.controller.dispose());
    });
    final player = PlaybackCoordinator(SourceOfficialFake(), QualityEngine());
    String? selected;
    await mountLibrary(
      tester,
      player,
      LibraryFake(),
      sources: h.controller,
      sourcePicker: () async => selected,
      profile: null,
      textScale: 1.5,
      size: const Size(390, 844),
    );
    await tester.tap(find.byKey(const ValueKey('external-source-manage')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('source-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('source-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('source-import-file')));
    await tester.pumpAndSettle();
    expect(h.controller.script.name, 'Test source');
    selected = 'not a source';
    await tester.tap(find.byKey(const ValueKey('source-import-file')));
    await tester.pumpAndSettle();
    expect(h.controller.script.name, 'Test source');
    expect(h.controller.enabled, isFalse);
    expect(h.runtimes, isEmpty);
    expect(find.textContaining('请选择带 LX 音源信息').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Adding used to emit an unchanged playback generation and leave the list stale; CRUD input must refresh and persist the actual selection.
  testWidgets(
    'source management CRUD and automatic switch control',
    (tester) async {
      final h = SourceHarness();
      addTearDown(() {
        unawaited(h.controller.dispose());
      });
      final player = PlaybackCoordinator(SourceOfficialFake(), QualityEngine());
      await mountLibrary(
        tester,
        player,
        LibraryFake(),
        sources: h.controller,
        sourcePicker: () async => sourceCode('Backup'),
      );
      await tester.tap(find.byKey(const ValueKey('external-source-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source-auto-switch')));
      await tester.pumpAndSettle();
      expect(h.controller.autoSwitch, isTrue);
      await tester.ensureVisible(find.byKey(const ValueKey('source-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('source-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source-import-file')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('source-name')),
        'My backup',
      );
      await tester.tap(find.byKey(const ValueKey('source-save')));
      await tester.pumpAndSettle();
      final id = h.controller.entries.last.id;
      expect(h.controller.entries.last.name, 'My backup');
      expect(h.controller.selectedId, 'builtin');
      await tester.tap(find.byKey(ValueKey('source-select-$id')));
      await tester.pumpAndSettle();
      expect(h.controller.selectedId, id);
      await tester.tap(find.byKey(ValueKey('source-edit-$id')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('source-name')),
        'Renamed',
      );
      await tester.tap(find.byKey(const ValueKey('source-save')));
      await tester.pumpAndSettle();
      expect(h.controller.selected?.name, 'Renamed');
      await saveLibraryFrame(tester, 'multi-source-manager');
      await tester.tap(find.byKey(ValueKey('source-delete-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source-delete-confirm')));
      await tester.pumpAndSettle();
      expect(h.controller.entries.length, 1);
      expect(h.controller.selectedId, 'builtin');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  // 在音乐源管理页面单独开启 QQ 音乐第三方音源时，网易云保持官方音源并在“我的”页正确展示状态。
  testWidgets('source manager allows enabling third-party source for qq only', (
    tester,
  ) async {
    final h = SourceHarness();
    addTearDown(() {
      unawaited(h.controller.dispose());
    });
    final player = PlaybackCoordinator(SourceOfficialFake(), QualityEngine());
    await mountLibrary(tester, player, LibraryFake(), sources: h.controller);
    await tester.tap(find.byKey(const ValueKey('external-source-manage')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('source-platform-qq')));
    await tester.pumpAndSettle();

    expect(h.controller.isEnabledFor(MusicPlatform.qq), isTrue);
    expect(h.controller.isEnabledFor(MusicPlatform.netease), isFalse);
    expect(h.controller.enabled, isTrue);

    Navigator.of(
      tester.element(find.byKey(const ValueKey('source-platform-qq'))),
    ).pop();
    await tester.pumpAndSettle();

    expect(find.text('QQ 音乐使用第三方音源，其余平台使用官方音源'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
