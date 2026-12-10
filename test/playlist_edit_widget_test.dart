import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_screen.dart';

import 'library_widget_test.dart' show mountLibrary, saveLibraryFrame;
import 'playlist_edit_test_support.dart';
import 'quality_test_support.dart';

Future<void> openAddMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('library-liked')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('song-actions-1')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('song-add-to-playlist')));
  await tester.pumpAndSettle();
}

void main() {
  // Selecting an owned playlist from a song menu adds the exact song without selecting or replacing the active queue; saved and liked lists are not targets.
  testWidgets('song menu adds to owned playlist without changing playback', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await player.playSongs(qualitySongs);
    await player.pause();
    final before = player.state;
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    await openAddMenu(tester);
    await saveLibraryFrame(tester, 'playlist-add-picker');
    expect(find.byKey(const ValueKey('add-to-playlist-saved')), findsNothing);
    expect(find.byKey(const ValueKey('add-to-playlist-likes')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('add-to-playlist-made')));
    await tester.pumpAndSettle();
    expect(library.writes, ['add:made:1']);
    expect(player.state.queue, same(before.queue));
    expect(player.state.playing, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // After a successful create and failed song add, retry must reuse the new playlist rather than creating a second one.
  testWidgets('create with song retries only the failed add', (tester) async {
    final library = PlaylistEditFake();
    var failed = false;
    library.onWrite = (write) async {
      if (write.startsWith('add:') && !failed) {
        failed = true;
        throw const MusicFailure('offline');
      }
    };
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    await openAddMenu(tester);
    await tester.tap(find.byKey(const ValueKey('add-to-new-playlist')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('playlist-name-input')),
      ' New collection ',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
    await tester.pumpAndSettle();
    expect(library.creates, 1);
    expect(library.writes, ['create:New collection', 'add:created-1:1']);
    await saveLibraryFrame(tester, 'playlist-create-partial-failure');
    await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
    await tester.pumpAndSettle();
    expect(library.creates, 1);
    expect(library.writes.last, 'add:created-1:1');
    expect(library.writes.length, 3);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Rename refreshes the displayed playlist and a delete confirmation sends nothing when canceled, then leaves the deleted page after confirmation.
  testWidgets('rename and confirmed deletion refresh library and detail', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    await tester.tap(find.byKey(const ValueKey('library-playlist-made')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('playlist-actions-made')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名歌单'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('playlist-name-input')),
      'Renamed',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
    await tester.pumpAndSettle();
    expect(library.made.name, 'Renamed');
    expect(repository.reads, greaterThan(1));
    await saveLibraryFrame(tester, 'playlist-renamed');
    await tester.tap(find.byKey(const ValueKey('playlist-actions-made')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('playlist-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(library.writes, ['rename:made:Renamed']);
    await tester.tap(find.byKey(const ValueKey('playlist-actions-made')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('playlist-confirm-remove')));
    await tester.pumpAndSettle();
    expect(library.writes.last, 'delete:made');
    expect(library.playlists.any((p) => p.id == 'made'), isFalse);
    expect(find.byType(PlaylistScreen), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Removing from a source playlist requires confirmation and refreshes its rows while preserving an independently playing queue.
  testWidgets('confirmed source song removal preserves player queue', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await player.playSongs(qualitySongs);
    final queue = player.state.queue;
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    await tester.tap(find.byKey(const ValueKey('library-playlist-made')));
    await tester.pumpAndSettle();
    for (final confirm in [false, true]) {
      await tester.tap(find.byKey(const ValueKey('song-actions-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-remove-from-playlist')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          ValueKey(
            confirm ? 'playlist-confirm-remove' : 'playlist-confirm-cancel',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(library.writes, confirm ? ['remove:made:1'] : isEmpty);
    }
    expect(find.byKey(const ValueKey('song-actions-1')), findsNothing);
    expect(player.state.queue, same(queue));
    expect(player.state.playing, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Large text must leave the create action usable with a keyboard, and canceling must not send a write.
  testWidgets('large text create dialog supports cancel without writes', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
      textScale: 1.6,
      size: const Size(390, 844),
    );
    final create = find.byKey(const ValueKey('library-create-playlist'));
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('playlist-name-input')),
      'New collection',
    );
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await saveLibraryFrame(tester, 'playlist-create-large-text');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(library.writes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
  // An uncertain creation must offer refresh/close rather than repeating a create request that may already have reached the server.
  testWidgets('uncertain creation refreshes instead of creating twice', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    library.onWrite = (_) =>
        Future.error(const MusicFailure('connection lost'));
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    final create = find.byKey(const ValueKey('library-create-playlist'));
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('playlist-name-input')),
      'New',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
    await tester.pumpAndSettle();
    expect(library.creates, 1);
    final reads = library.playlistRequests.length;
    await tester.tap(find.byKey(const ValueKey('playlist-name-save')));
    await tester.pumpAndSettle();
    expect(library.creates, 1);
    expect(library.playlistRequests.length, greaterThan(reads));
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
  // A failed edit refresh previously retried at offset 100 and could append stale data; the retry must request the first page again.
  testWidgets(
    'edit refresh failure retries first page and replaces stale songs',
    (tester) async {
      final library = PlaylistEditFake();
      final repository = EditableMusicFake(library);
      final player = PlaybackCoordinator(repository, QualityEngine());
      await mountLibrary(
        tester,
        player,
        library,
        repository: repository,
        editor: library,
      );
      await tester.tap(find.byKey(const ValueKey('library-playlist-made')));
      await tester.pumpAndSettle();
      repository.onPlaylist = (_, _) =>
          Future.error(const MusicFailure('offline'));
      await tester.tap(find.byKey(const ValueKey('song-actions-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-remove-from-playlist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('playlist-confirm-remove')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playlist-load-error')), findsOneWidget);
      repository.onPlaylist = null;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('playlist-load-error')),
          matching: find.byType(OutlinedButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(repository.offsets, [0, 0, 0]);
      expect(
        tester
            .widgetList<SongTile>(find.byType(SongTile))
            .map((tile) => tile.song.id),
        ['2'],
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );

  // A failed unsubscribe keeps its confirmed state and allows a later explicit retry to send the same desired operation.
  testWidgets('subscription failure preserves saved state and retry succeeds', (
    tester,
  ) async {
    final library = PlaylistEditFake();
    final repository = EditableMusicFake(library);
    final player = PlaybackCoordinator(repository, QualityEngine());
    await mountLibrary(
      tester,
      player,
      library,
      repository: repository,
      editor: library,
    );
    await tester.tap(find.text('收藏歌单 1'));
    await tester.pumpAndSettle();
    library.onWrite = (_) => Future.error(const MusicFailure('offline'));
    await tester.tap(find.byKey(const ValueKey('playlist-actions-saved')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏歌单'));
    await tester.pumpAndSettle();
    expect(
      library.playlists.firstWhere((p) => p.id == 'saved').subscribed,
      isTrue,
    );
    library.onWrite = null;
    await tester.tap(find.byKey(const ValueKey('playlist-actions-saved')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏歌单'));
    await tester.pumpAndSettle();
    expect(library.writes, ['subscribe:saved:false', 'subscribe:saved:false']);
    expect(
      library.playlists.firstWhere((p) => p.id == 'saved').subscribed,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
