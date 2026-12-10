import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/models/music.dart';

final playlistEditingRepositoryProvider = Provider<PlaylistEditingRepository>(
  (ref) => ref.watch(repositoryProvider) as PlaylistEditingRepository,
  dependencies: [repositoryProvider],
);

class PlaylistEdits {
  const PlaylistEdits({
    this.busy = const {},
    this.revisions = const {},
    this.deleted = const {},
  });
  final Set<String> busy;
  final Map<String, int> revisions;
  final Set<String> deleted;
}

final playlistEditorProvider = NotifierProvider<PlaylistEditor, PlaylistEdits>(
  PlaylistEditor.new,
  dependencies: [
    accountProvider,
    userPlaylistsProvider,
    playlistEditingRepositoryProvider,
  ],
);

/// Writes are confirmed before changing visible lists; one write per playlist.
class PlaylistEditor extends Notifier<PlaylistEdits> {
  int _epoch = 0;
  @override
  PlaylistEdits build() {
    ref.watch(accountProvider);
    _epoch++;
    ref.onDispose(() => _epoch++);
    return const PlaylistEdits();
  }

  Future<T> _write<T>(
    String key,
    Future<T> Function(Profile profile) action,
  ) async {
    final epoch = _epoch;
    void check() {
      if (!ref.mounted || epoch != _epoch) {
        throw const MusicFailure('会话已更改，请重新操作');
      }
    }

    if (state.busy.contains(key)) throw const MusicFailure('操作正在进行，请稍候');
    state = PlaylistEdits(
      busy: {...state.busy, key},
      revisions: state.revisions,
      deleted: state.deleted,
    );
    try {
      final profile = await ref.read(accountProvider.future);
      check();
      if (profile == null) throw const MusicFailure('请先登录音乐账号');
      final result = await action(profile);
      check();
      ref.invalidate(userPlaylistsProvider);
      return result;
    } finally {
      if (ref.mounted && epoch == _epoch) {
        state = PlaylistEdits(
          busy: {...state.busy}..remove(key),
          revisions: state.revisions,
          deleted: state.deleted,
        );
      }
    }
  }

  void _changed(String id, {bool deleted = false}) {
    state = PlaylistEdits(
      busy: state.busy,
      revisions: {...state.revisions, id: (state.revisions[id] ?? 0) + 1},
      deleted: {...state.deleted, if (deleted) id},
    );
  }

  void _requireOwned(Playlist playlist, Profile profile) {
    if (!canEditPlaylist(playlist, profile)) {
      throw const MusicFailure('只能编辑自己创建的普通歌单');
    }
  }

  Future<Playlist> create(String input) async {
    final name = input.trim();
    if (name.isEmpty || name.runes.length > 40) {
      throw const MusicFailure('请输入 1–40 字的歌单名称');
    }
    return _write('create', (profile) async {
      final epoch = _epoch;
      final playlist = await ref
          .read(playlistEditingRepositoryProvider)
          .createPlaylist(name);
      if (!ref.mounted || epoch != _epoch) {
        throw const MusicFailure('会话已更改，请重新操作');
      }
      _changed(playlist.id);
      return playlist.copyWith(creatorId: profile.id);
    });
  }

  Future<void> rename(Playlist playlist, String input) async {
    final name = input.trim();
    if (name.isEmpty || name.runes.length > 40) {
      throw const MusicFailure('请输入 1–40 字的歌单名称');
    }
    await _edit(
      playlist,
      (repository) => repository.renamePlaylist(playlist.id, name),
    );
  }

  Future<void> delete(Playlist playlist) => _edit(
    playlist,
    (repository) => repository.deletePlaylist(playlist.id),
    deleted: true,
  );

  Future<void> songs(
    Playlist playlist,
    List<String> ids, {
    required bool add,
  }) => _edit(
    playlist,
    (repository) => repository.changePlaylistSongs(playlist.id, ids, add: add),
  );

  Future<void> _edit(
    Playlist playlist,
    Future<void> Function(PlaylistEditingRepository) action, {
    bool deleted = false,
  }) => _write(playlist.id, (profile) async {
    _requireOwned(playlist, profile);
    final epoch = _epoch;
    await action(ref.read(playlistEditingRepositoryProvider));
    if (!ref.mounted || epoch != _epoch) {
      throw const MusicFailure('会话已更改，请重新操作');
    }
    _changed(playlist.id, deleted: deleted);
  });

  Future<void> subscribe(Playlist playlist, bool subscribed) =>
      _write(playlist.id, (profile) async {
        if (playlist.creatorId.isEmpty || playlist.creatorId == profile.id) {
          throw const MusicFailure('不能收藏自己的歌单或归属未知的歌单');
        }
        final epoch = _epoch;
        await ref
            .read(playlistEditingRepositoryProvider)
            .setPlaylistSubscribed(playlist.id, subscribed);
        if (!ref.mounted || epoch != _epoch) {
          throw const MusicFailure('会话已更改，请重新操作');
        }
        _changed(playlist.id);
      });
}
