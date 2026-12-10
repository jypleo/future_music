import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/models/music.dart';
import '../../core/models/radio.dart';
import '../../core/playback/playback_coordinator.dart';

final radioRepositoryProvider = Provider<RadioRepository>(
  (ref) => ref.watch(repositoryProvider) as RadioRepository,
  dependencies: [repositoryProvider],
);

final radioActionsProvider = Provider<RadioActions>(
  (ref) => RadioActions(ref),
  dependencies: [
    accountProvider,
    radioRepositoryProvider,
    likedSongsProvider,
    userPlaylistsProvider,
    libraryRepositoryProvider,
  ],
);

class RadioActions {
  RadioActions(this.ref);
  final Ref ref;

  Future<void> start(RadioMode mode) {
    final player = ref.read(playerProvider);
    final accountFuture = ref.read(accountProvider.future);
    final repository = ref.read(radioRepositoryProvider);
    return player.startRadio(mode, () async {
      final account = await accountFuture;
      if (!ref.mounted) throw const MusicFailure('页面已关闭，请重新操作');
      if (account == null) throw const MusicFailure('请先登录音乐账号');
      if (mode.isFm) {
        return RadioStart(
          songs: await repository.personalFm(mode),
          feed: (_) => repository.personalFm(mode),
          trash: repository.trashFm,
        );
      }
      final likes = await ref.read(likedSongsProvider.future);
      if (likes.isEmpty) throw const MusicFailure('先收藏一些喜欢的歌曲，再开启心动模式');
      final playlists = await ref.read(userPlaylistsProvider.future);
      final liked = playlists
          .where(
            (playlist) =>
                playlist.isLikedSongs &&
                (playlist.creatorId.isEmpty ||
                    playlist.creatorId == account.id),
          )
          .firstOrNull;
      if (liked == null) throw const MusicFailure('未找到喜欢的音乐歌单，请刷新我的音乐后重试');
      final current = player.state.song;
      Song? seed = current != null && likes.contains(current.id)
          ? current
          : null;
      if (seed == null) {
        final ids = likes.toList();
        final first = Random().nextInt(ids.length);
        final candidates = [
          for (var i = 0; i < min(10, ids.length); i++)
            ids[(first + i) % ids.length],
        ];
        final songs = await ref
            .read(libraryRepositoryProvider)
            .songDetails(candidates);
        seed = songs.firstOrNull;
      }
      if (seed == null) throw const MusicFailure('喜欢的歌曲暂不可用，请稍后重试');
      final start = seed.id;
      final more = await repository.heartSongs(
        songId: start,
        startSongId: start,
        playlistId: liked.id,
      );
      return RadioStart(
        songs: [seed, ...more],
        continueSongId: current?.id == start ? start : null,
        feed: (last) => repository.heartSongs(
          songId: last.isEmpty ? start : last,
          startSongId: start,
          playlistId: liked.id,
        ),
      );
    });
  }
}
