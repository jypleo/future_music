import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/content_scope.dart';
import '../../app/theme.dart';
import '../models/music.dart';
import '../../features/playlist/playlist_actions.dart';
import '../../features/playlist/playlist_editor.dart';
import '../../features/catalog/catalog_navigation.dart';

enum _SongAction {
  next,
  append,
  like,
  addToPlaylist,
  removeFromPlaylist,
  artist,
  album,
}

class SongActionsButton extends StatelessWidget {
  const SongActionsButton(this.song, {super.key, this.playlist});
  final Song song;
  final Playlist? playlist;
  @override
  Widget build(BuildContext context) => ContentScope(
    id: song.id,
    child: _SongActionsButton(song, playlist: playlist),
  );
}

class _SongActionsButton extends ConsumerWidget {
  const _SongActionsButton(this.song, {this.playlist});
  final Song song;
  final Playlist? playlist;

  Future<void> _show(BuildContext context, WidgetRef ref) async {
    final player = ref.read(playerProvider);
    final action = await showContentBottomSheet<_SongAction>(
      context: context,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final liked =
              ref.watch(likedSongsProvider).value?.contains(song.id) ?? false;
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: Text(
                      '${song.name} · ${song.artist}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.musicColors.muted),
                    ),
                  ),
                  ListTile(
                    key: const ValueKey('song-play-next'),
                    autofocus: true,
                    leading: const Icon(Icons.playlist_play_rounded),
                    title: const Text('下一首播放'),
                    onTap: () => Navigator.pop(context, _SongAction.next),
                  ),
                  ListTile(
                    key: const ValueKey('song-append'),
                    leading: const Icon(Icons.playlist_add_rounded),
                    title: const Text('加入播放队列'),
                    onTap: () => Navigator.pop(context, _SongAction.append),
                  ),
                  ListTile(
                    key: const ValueKey('song-toggle-like'),
                    leading: Icon(
                      liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: liked
                          ? context.musicColors.rose
                          : context.musicColors.muted,
                    ),
                    title: Text(liked ? '取消喜欢' : '喜欢这首歌'),
                    onTap: () => Navigator.pop(context, _SongAction.like),
                  ),
                  ListTile(
                    key: const ValueKey('song-add-to-playlist'),
                    leading: const Icon(Icons.library_add_outlined),
                    title: const Text('添加到歌单'),
                    onTap: () =>
                        Navigator.pop(context, _SongAction.addToPlaylist),
                  ),
                  if (playlist != null &&
                      canEditPlaylist(
                        playlist!,
                        ref.watch(accountProvider).value,
                      ))
                    ListTile(
                      key: const ValueKey('song-remove-from-playlist'),
                      leading: const Icon(Icons.playlist_remove_rounded),
                      title: const Text('从歌单中移除'),
                      onTap: () => Navigator.pop(
                        context,
                        _SongAction.removeFromPlaylist,
                      ),
                    ),
                  const SizedBox(height: 12),
                  ListTile(
                    key: const ValueKey('song-view-artist'),
                    leading: const Icon(Icons.person_outline),
                    title: const Text('查看歌手'),
                    onTap: () => Navigator.pop(context, _SongAction.artist),
                  ),
                  ListTile(
                    key: const ValueKey('song-view-album'),
                    leading: const Icon(Icons.album_outlined),
                    title: const Text('查看专辑'),
                    onTap: () => Navigator.pop(context, _SongAction.album),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (action == null || !context.mounted) return;
    try {
      if (action == _SongAction.artist || action == _SongAction.album) {
        await openSongCatalog(
          context,
          ref,
          song,
          artist: action == _SongAction.artist,
        );
        return;
      }
      if (action == _SongAction.addToPlaylist) {
        await showAddToPlaylist(context, song, sourceId: playlist?.id);
        return;
      }
      if (action == _SongAction.removeFromPlaylist) {
        final confirmed = await confirmPlaylistRemoval(
          context,
          title: '从歌单中移除歌曲？',
          message: '将“${song.name}”从“${playlist!.name}”中移除。当前播放队列不受影响。',
        );
        if (!confirmed || !context.mounted) return;
      }
      await switch (action) {
        _SongAction.next => player.addNext(song),
        _SongAction.append => player.appendSongs([song]),
        _SongAction.like =>
          ref.read(likedSongsProvider.notifier).toggle(song.id),
        _SongAction.removeFromPlaylist =>
          ref.read(playlistEditorProvider.notifier).songs(playlist!, [
            song.id,
          ], add: false),
        _SongAction.addToPlaylist => Future<void>.value(),
        _SongAction.artist || _SongAction.album => Future<void>.value(),
      };
      if (!context.mounted) return;
      if (action == _SongAction.like) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(switch (action) {
              _SongAction.next => '已设为下一首播放',
              _SongAction.removeFromPlaylist => '已从歌单中移除',
              _ => '已加入播放队列',
            }),
          ),
        );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is MusicFailure ? error.message : '暂时无法完成操作，请稍后重试',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    key: ValueKey('song-actions-${song.id}'),
    tooltip: '${song.name}的歌曲操作',
    onPressed: () => _show(context, ref),
    icon: Icon(Icons.more_horiz_rounded, color: context.musicColors.muted),
  );
}
