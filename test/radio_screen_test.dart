import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/radio.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/radio/radio_providers.dart';

import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'quality_test_support.dart';
import 'radio_playback_test.dart' show tracks;

class _Radio implements RadioRepository {
  final modes = <RadioMode>[];
  final cursors = <(String, String, String)>[];
  final trash = <String>[];
  Future<List<Song>> Function(RadioMode)? onFm;
  @override
  Future<List<Song>> personalFm(RadioMode mode) async {
    modes.add(mode);
    return onFm?.call(mode) ?? tracks(10 + modes.length * 10, 3);
  }

  @override
  Future<void> trashFm(String songId) async {
    trash.add(songId);
  }

  @override
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  }) async {
    cursors.add((songId, startSongId, playlistId));
    return tracks(70 + cursors.length * 10, 3);
  }
}

Future<void> closePlayer(
  WidgetTester tester,
  PlaybackCoordinator player,
) async {
  await tester.pumpWidget(const SizedBox());
  unawaited(player.dispose());
}

void main() {
  // Opening the tab must not start audio; FM controls share playback and retain the suspended ordinary queue after exit.
  testWidgets(
    'FM tab plays, changes type, likes, trashes and restores the ordinary queue',
    (tester) async {
      final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
      final radio = _Radio();
      final library = LibraryFake();
      await mountLibrary(tester, player, library, radio: radio);
      addTearDown(() => closePlayer(tester, player));
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 41));
      await tester.tap(find.text('私人 FM').last);
      await tester.pumpAndSettle();
      expect(radio.modes, isEmpty);
      expect(player.state.song!.id, '1');
      await saveLibraryFrame(tester, 'radio-idle');
      await tester.tap(find.byKey(const ValueKey('radio-start')));
      await tester.pumpAndSettle();
      expect(player.state.radio.mode, RadioMode.recommended);
      expect(player.state.song!.id, '20');
      await saveLibraryFrame(tester, 'radio-playing');
      await tester.tap(find.byKey(const ValueKey('radio-toggle')));
      await tester.pumpAndSettle();
      expect(player.state.playing, isFalse);
      await tester.tap(find.byKey(const ValueKey('radio-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radio-like')));
      await tester.pumpAndSettle();
      expect(library.mutations, [('20', true)]);
      await tester.tap(find.byKey(const ValueKey('radio-trash')));
      await tester.pumpAndSettle();
      expect(radio.trash, ['20']);
      expect(player.state.song!.id, '21');
      await tester.tap(find.text('探索'));
      await tester.pumpAndSettle();
      expect(player.state.radio.mode, RadioMode.explore);
      expect(radio.modes.last, RadioMode.explore);
      await tester.tap(find.byKey(const ValueKey('radio-exit')));
      await tester.pumpAndSettle();
      expect(player.state.song!.id, '1');
      expect(player.state.position, const Duration(seconds: 41));
      expect(player.state.playing, isFalse);
    },
  );

  // Heart mode chooses the liked current song as its original seed, preserves its position, and supplies the correct continuation cursor.
  testWidgets(
    'heart mode uses the current liked seed and keeps playing across tab navigation',
    (tester) async {
      final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
      final radio = _Radio();
      await mountLibrary(tester, player, LibraryFake(), radio: radio);
      addTearDown(() => closePlayer(tester, player));
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 32));
      await tester.tap(find.text('私人 FM').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('radio-heart')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radio-heart')));
      await tester.pumpAndSettle();
      expect(radio.cursors.first, ('1', '1', 'likes'));
      expect(player.state.position, const Duration(seconds: 32));
      expect(player.state.radio.mode, RadioMode.heart);
      await saveLibraryFrame(tester, 'radio-heart');
      await player.next();
      await settleQuality();
      await player.next();
      await settleQuality();
      expect(radio.cursors.last, ('82', '1', 'likes'));
      await tester.tap(find.text('搜索').last);
      await tester.pumpAndSettle();
      expect(player.state.radio.mode, RadioMode.heart);
      expect(player.state.playing, isTrue);
      await tester.tap(find.text('私人 FM').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('radio-heart')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radio-heart')));
      await tester.pumpAndSettle();
      expect(player.state.song!.id, '1');
      expect(player.state.position, const Duration(seconds: 32));
      expect(player.state.playing, isFalse);
    },
  );

  // Rapid mode changes discard old recommendations; failures leave the ordinary queue intact and allow a fresh start.
  testWidgets(
    'pending FM can be switched and cancelled without late playback',
    (tester) async {
      final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
      final radio = _Radio();
      final old = Completer<List<Song>>();
      radio.onFm = (mode) => mode == RadioMode.recommended
          ? old.future
          : Future.value(tracks(40, 3));
      await mountLibrary(tester, player, LibraryFake(), radio: radio);
      addTearDown(() => closePlayer(tester, player));
      await tester.tap(find.text('私人 FM').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('radio-start')));
      await tester.pump();
      await tester.tap(find.text('熟悉'));
      await tester.pumpAndSettle();
      old.complete(tracks(20, 3));
      await tester.pumpAndSettle();
      expect(player.state.song!.id, '40');
      expect(player.state.radio.mode, RadioMode.familiar);
      await tester.tap(find.byKey(const ValueKey('radio-exit')));
      await tester.pumpAndSettle();
      expect(player.state.queue, isEmpty);
      radio.onFm = (_) => Future.error(const MusicFailure('offline'));
      await tester.tap(find.byKey(const ValueKey('radio-start')));
      await tester.pumpAndSettle();
      expect(player.state.radio.error, isNotNull);
      expect(player.state.queue, isEmpty);
      radio.onFm = (_) async => tracks(60, 3);
      await tester.tap(find.byKey(const ValueKey('radio-start')));
      await tester.pumpAndSettle();
      expect(player.state.song!.id, '60');
    },
  );

  // Guest actions navigate to login without fetching FM, and empty likes cannot create a heart queue.
  testWidgets('guest and no-liked-song states do not start radio', (
    tester,
  ) async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    final radio = _Radio();
    final library = LibraryFake()..liked = {};
    final container = await mountLibrary(
      tester,
      player,
      library,
      radio: radio,
      profile: null,
    );
    addTearDown(() => closePlayer(tester, player));
    await tester.tap(find.text('私人 FM').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('radio-start')));
    await tester.pumpAndSettle();
    expect(radio.modes, isEmpty);
    expect(player.state.queue, isEmpty);
    expect(
      find.byKey(const ValueKey('radio-start')).hitTestable(),
      findsNothing,
    );
    // Test the domain action's no-likes rejection with a signed-in scope.
    final signedIn = ProviderContainer(
      overrides: [
        playerProvider.overrideWithValue(player),
        radioRepositoryProvider.overrideWithValue(radio),
        accountProvider.overrideWith(
          (_) async => const Profile('user', 'Listener', null),
        ),
        libraryRepositoryProvider.overrideWithValue(library),
      ],
    );
    addTearDown(signedIn.dispose);
    await signedIn.read(radioActionsProvider).start(RadioMode.heart);
    expect(player.state.radio.error, isNotNull);
    expect(radio.cursors, isEmpty);
    expect(container.read(playerProvider), same(player));
  });

  // Narrow screens with large text must keep the start/pause and heart actions reachable through scrolling.
  testWidgets('large text on a small phone keeps radio controls reachable', (
    tester,
  ) async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    final radio = _Radio();
    await mountLibrary(
      tester,
      player,
      LibraryFake(),
      radio: radio,
      size: const Size(390, 844),
      textScale: 1.6,
    );
    addTearDown(() => closePlayer(tester, player));
    await tester.tap(find.text('私人 FM').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('radio-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('radio-start')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('radio-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('radio-toggle')));
    await tester.pumpAndSettle();
    expect(player.state.playing, isFalse);
    await saveLibraryFrame(tester, 'radio-large-text');
    await tester.ensureVisible(find.byKey(const ValueKey('radio-heart')));
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'radio-heart-large-text');
    await tester.tap(find.byKey(const ValueKey('radio-heart')));
    await tester.pumpAndSettle();
    expect(player.state.radio.mode, RadioMode.heart);
  });
}
