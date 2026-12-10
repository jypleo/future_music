import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/content_scope.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';
import 'playlist_editor.dart';

Future<Playlist?> showPlaylistNameDialog(
  BuildContext context, {
  Playlist? playlist,
  Song? song,
}) => showDialog<Playlist>(
  context: context,
  barrierDismissible: false,
  builder: (_) => inheritContentScope(
    context,
    _PlaylistNameDialog(playlist: playlist, song: song),
  ),
);

class _PlaylistNameDialog extends ConsumerStatefulWidget {
  const _PlaylistNameDialog({this.playlist, this.song});
  final Playlist? playlist;
  final Song? song;
  @override
  ConsumerState<_PlaylistNameDialog> createState() =>
      _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends ConsumerState<_PlaylistNameDialog> {
  late final _name = TextEditingController(text: widget.playlist?.name ?? '');
  late final _profile = ref.read(accountProvider).value;
  Playlist? _created;
  String? _error;
  bool _busy = false;
  bool _uncertain = false;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _name.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final editor = ref.read(playlistEditorProvider.notifier);
      if (widget.playlist != null) {
        await editor.rename(widget.playlist!, _name.text);
        if (mounted) {
          Navigator.pop(
            context,
            widget.playlist!.copyWith(name: _name.text.trim()),
          );
        }
      } else {
        // A failed add must retry the add, never create a second playlist.
        _created ??= await editor.create(_name.text);
        if (widget.song != null) {
          await editor.songs(_created!, [widget.song!.id], add: true);
        }
        if (mounted) Navigator.pop(context, _created);
      }
    } catch (error) {
      if (_created != null && error is MusicFailure && error.code == 502) {
        if (mounted) Navigator.pop(context, _created);
        return;
      }
      if (mounted) {
        setState(() {
          _uncertain =
              widget.playlist == null &&
              _created == null &&
              (error is! MusicFailure || error.code == null);
          _error = _uncertain
              ? '创建结果尚未确认，请刷新个人歌单检查后再新建。${failureText(error)}'
              : '${_created == null ? '' : '歌单已创建，歌曲未添加。'}${failureText(error)}';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider);
    final active =
        _profile != null &&
        identical(account.value, _profile) &&
        !account.isLoading;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.playlist == null ? '新建歌单' : '重命名歌单'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('playlist-name-input'),
                controller: _name,
                autofocus: true,
                enabled: !_busy && !_uncertain && _created == null && active,
                maxLength: 40,
                decoration: const InputDecoration(labelText: '歌单名称'),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => active && !_uncertain ? _save() : null,
              ),
              if (!active) const Text('请登录原账号后重新打开此窗口'),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('playlist-name-save'),
            onPressed: _busy || !active || _name.text.trim().isEmpty
                ? null
                : _uncertain
                ? () {
                    ref.invalidate(userPlaylistsProvider);
                    Navigator.pop(context);
                  }
                : _save,
            child: Text(
              _busy
                  ? '正在保存…'
                  : _uncertain
                  ? '刷新歌单并关闭'
                  : _created != null
                  ? '重试添加歌曲'
                  : widget.playlist == null
                  ? '创建'
                  : '保存',
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool> confirmPlaylistRemoval(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确认移除',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            key: const ValueKey('playlist-confirm-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('playlist-confirm-remove'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;

Future<void> showAddToPlaylist(
  BuildContext context,
  Song song, {
  String? sourceId,
}) async {
  await showContentBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _AddToPlaylist(song: song, sourceId: sourceId),
  );
}

class _AddToPlaylist extends ConsumerStatefulWidget {
  const _AddToPlaylist({required this.song, this.sourceId});
  final Song song;
  final String? sourceId;
  @override
  ConsumerState<_AddToPlaylist> createState() => _AddToPlaylistState();
}

class _AddToPlaylistState extends ConsumerState<_AddToPlaylist> {
  late final _profile = ref.read(accountProvider).value;
  String? _error;
  bool _busy = false;
  Future<void> _add(Playlist playlist) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(playlistEditorProvider.notifier).songs(playlist, [
        widget.song.id,
      ], add: true);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已添加到歌单')));
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider);
    final profile = account.value;
    final active =
        profile != null && identical(profile, _profile) && !account.isLoading;
    final playlists = ref.watch(userPlaylistsProvider);
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  '添加到歌单',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
              if (!active)
                const PageMessage('请登录后重新打开歌单选择器')
              else ...[
                ListTile(
                  key: const ValueKey('add-to-new-playlist'),
                  leading: const Icon(Icons.add_rounded),
                  title: const Text('新建歌单'),
                  onTap: _busy
                      ? null
                      : () async {
                          final created = await showPlaylistNameDialog(
                            context,
                            song: widget.song,
                          );
                          if (!mounted || !context.mounted) return;
                          if (created != null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('歌单已创建，歌曲已添加')),
                            );
                            Navigator.pop(context);
                          }
                        },
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                Expanded(
                  child: playlists.when(
                    skipLoadingOnRefresh: false,
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => PageMessage(
                      failureText(error),
                      retry: () => ref.invalidate(userPlaylistsProvider),
                    ),
                    data: (items) {
                      final owned = items
                          .where(
                            (p) =>
                                canEditPlaylist(p, profile) &&
                                p.id != widget.sourceId,
                          )
                          .toList();
                      if (owned.isEmpty) {
                        return const PageMessage('还没有可添加的歌单，试试新建一个');
                      }
                      return ListView.builder(
                        itemCount: owned.length,
                        itemBuilder: (_, index) {
                          final playlist = owned[index];
                          return ListTile(
                            key: ValueKey('add-to-playlist-${playlist.id}'),
                            leading: Cover(playlist.artwork, size: 48),
                            title: Text(
                              playlist.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text('${playlist.count} 首'),
                            enabled: !_busy,
                            onTap: () => _add(playlist),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

enum _PlaylistAction { rename, delete, subscribe }

class PlaylistActionsButton extends ConsumerWidget {
  const PlaylistActionsButton(this.playlist, {super.key});
  final Playlist playlist;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(accountProvider).value;
    final editable = canEditPlaylist(playlist, profile);
    final canSubscribe =
        ref.watch(contentPlatformProvider).playlistSubscription &&
        playlist.creatorId.isNotEmpty &&
        playlist.creatorId != profile?.id;
    if (!editable && !canSubscribe) return const SizedBox.shrink();
    final busy = ref.watch(
      playlistEditorProvider.select((s) => s.busy.contains(playlist.id)),
    );
    final mine = ref.watch(userPlaylistsProvider).value;
    final subscribed = mine == null
        ? playlist.subscribed
        : mine.any((p) => p.id == playlist.id && p.subscribed);
    return PopupMenuButton<_PlaylistAction>(
      key: ValueKey('playlist-actions-${playlist.id}'),
      tooltip: '歌单操作',
      enabled: !busy,
      icon: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.more_horiz_rounded),
      itemBuilder: (_) => [
        if (editable) ...[
          const PopupMenuItem(
            value: _PlaylistAction.rename,
            child: Text('重命名歌单'),
          ),
          const PopupMenuItem(
            value: _PlaylistAction.delete,
            child: Text('删除歌单'),
          ),
        ],
        if (canSubscribe)
          PopupMenuItem(
            value: _PlaylistAction.subscribe,
            child: Text(subscribed ? '取消收藏歌单' : '收藏歌单'),
          ),
      ],
      onSelected: (action) async {
        try {
          if (action == _PlaylistAction.rename) {
            await showPlaylistNameDialog(context, playlist: playlist);
            return;
          }
          final editor = ref.read(playlistEditorProvider.notifier);
          if (action == _PlaylistAction.delete) {
            if (!await confirmPlaylistRemoval(
              context,
              title: '删除歌单？',
              confirmLabel: '删除歌单',
              message:
                  '“${playlist.name}”将从${ref.read(contentPlatformProvider).label}账号中永久删除。当前播放队列不受影响。',
            )) {
              return;
            }
            if (!context.mounted) return;
            await editor.delete(playlist);
          } else {
            await editor.subscribe(playlist, !subscribed);
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  action == _PlaylistAction.delete
                      ? '歌单已删除'
                      : subscribed
                      ? '已取消收藏歌单'
                      : '已收藏歌单',
                ),
              ),
            );
          }
        } catch (error) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(failureText(error))));
          }
        }
      },
    );
  }
}
