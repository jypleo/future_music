import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_editor.dart';

import 'playlist_edit_test_support.dart';

void main() {
  late PlaylistEditFake repository;
  late ProviderContainer container;
  Profile? profile;
  setUp(() async {
    repository = PlaylistEditFake();
    profile = const Profile('user', 'Listener', null);
    container = ProviderContainer(
      overrides: [
        playlistEditingRepositoryProvider.overrideWithValue(repository),
        libraryRepositoryProvider.overrideWithValue(repository),
        accountProvider.overrideWith((_) async => profile),
      ],
    );
    await container.read(accountProvider.future);
    container.listen(playlistEditorProvider, (_, _) {});
  });
  tearDown(() => container.dispose());

  // Only an authenticated owner may change a normal playlist; liked, saved and unknown ownership are rejected before sending requests.
  test('write permissions reject guests and noneditable playlists', () async {
    final editor = container.read(playlistEditorProvider.notifier);
    for (final p in [
      repository.playlists[1],
      repository.playlists[2],
      const Playlist(id: 'unknown', name: 'Unknown'),
    ]) {
      await expectLater(editor.rename(p, 'New'), throwsA(isA<MusicFailure>()));
      await expectLater(
        editor.songs(p, ['1'], add: true),
        throwsA(isA<MusicFailure>()),
      );
      await expectLater(editor.delete(p), throwsA(isA<MusicFailure>()));
    }
    await expectLater(
      editor.subscribe(repository.made, true),
      throwsA(isA<MusicFailure>()),
    );
    profile = null;
    container.invalidate(accountProvider);
    await container.read(accountProvider.future);
    await expectLater(editor.create('New'), throwsA(isA<MusicFailure>()));
    expect(repository.writes, isEmpty);
  });

  // A failed confirmed write leaves displayed data and revisions intact, clears its lock, and permits explicit retry without modifying the player queue.
  test(
    'failed rename preserves data and explicit retry publishes revision',
    () async {
      await container.read(userPlaylistsProvider.future);
      repository.onWrite = (_) => Future.error(const MusicFailure('offline'));
      final editor = container.read(playlistEditorProvider.notifier);
      await expectLater(
        editor.rename(repository.made, ' Updated '),
        throwsA(isA<MusicFailure>()),
      );
      expect(container.read(playlistEditorProvider).busy, isEmpty);
      expect(container.read(playlistEditorProvider).revisions, isEmpty);
      expect(
        (await container.read(userPlaylistsProvider.future)).first.name,
        'My playlist',
      );
      repository.onWrite = null;
      await editor.rename(repository.made, ' Updated ');
      expect(container.read(playlistEditorProvider).revisions['made'], 1);
      expect(
        (await container.read(userPlaylistsProvider.future)).first.name,
        'Updated',
      );
    },
  );

  // A second command for a busy playlist must not send another request, while another playlist remains independent.
  test(
    'playlist lock prevents duplicate writes and releases after completion',
    () async {
      final blocked = Completer<void>();
      repository.onWrite = (value) =>
          value.startsWith('rename') ? blocked.future : Future.value();
      final editor = container.read(playlistEditorProvider.notifier);
      final pending = editor.rename(repository.made, 'New');
      await container.pump();
      await expectLater(
        editor.delete(repository.made),
        throwsA(isA<MusicFailure>()),
      );
      await editor.subscribe(repository.playlists[1], false);
      expect(repository.writes, ['rename:made:New', 'subscribe:saved:false']);
      blocked.complete();
      await pending;
      expect(container.read(playlistEditorProvider).busy, isEmpty);
    },
  );

  // A write completing after logout must not publish a playlist revision, success or deletion into the new account state.
  test('late account write cannot affect new session state', () async {
    final blocked = Completer<void>();
    repository.onWrite = (_) => blocked.future;
    final editor = container.read(playlistEditorProvider.notifier);
    final pending = editor.delete(repository.made);
    final assertion = expectLater(pending, throwsA(isA<MusicFailure>()));
    await container.pump();
    profile = const Profile('other', 'Other', null);
    container.invalidate(accountProvider);
    await container.read(accountProvider.future);
    await container.pump();
    blocked.complete();
    await assertion;
    expect(container.read(playlistEditorProvider).deleted, isEmpty);
    expect(container.read(playlistEditorProvider).revisions, isEmpty);
    expect(container.read(playlistEditorProvider).busy, isEmpty);
  });

  // Creating must trim names, reject empty input locally and prevent a second creation while its result is unknown.
  test('create validates input and serializes requests', () async {
    final blocked = Completer<void>();
    repository.onWrite = (_) => blocked.future;
    final editor = container.read(playlistEditorProvider.notifier);
    await expectLater(editor.create('  '), throwsA(isA<MusicFailure>()));
    final first = editor.create(' New ');
    await container.pump();
    await expectLater(editor.create('New'), throwsA(isA<MusicFailure>()));
    blocked.complete();
    final created = await first;
    expect(created.name, 'New');
    expect(created.creatorId, 'user');
    expect(repository.creates, 1);
    expect(repository.writes, ['create:New']);
  });
}
