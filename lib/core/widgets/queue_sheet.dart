import '../models/music_platform.dart';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import 'playback_mode_button.dart';

void showQueue(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 680),
  builder: (_) => const QueueSheet(),
);

class QueueSheet extends ConsumerWidget {
  const QueueSheet({super.key});

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final player = ref.read(playerProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空播放队列？'),
        content: const Text('将停止播放并移除所有歌曲。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('confirm-clear-queue'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await player.stop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    final player = ref.read(playerProvider);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '播放队列 · ${state.queue.length}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const PlaybackModeButton(),
                  IconButton(
                    tooltip: '清空队列',
                    onPressed: state.queue.isEmpty
                        ? null
                        : () => _clear(context, ref),
                    icon: const Icon(Icons.playlist_remove_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '拖动右侧手柄排序 · 更多操作可设为下一首',
                  style: TextStyle(
                    color: context.musicColors.muted,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
            Expanded(
              child: state.queue.isEmpty
                  ? const Center(child: Text('还没有加入歌曲'))
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: state.queue.length,
                      onReorderItem: (from, to) =>
                          player.moveEntry(state.queue[from].entryId, to),
                      itemBuilder: (context, index) {
                        final entry = state.queue[index];
                        final active = index == state.index;
                        return ListTile(
                          key: ValueKey('queue-entry-${entry.entryId}'),
                          contentPadding: const EdgeInsets.only(
                            left: 20,
                            right: 8,
                          ),
                          leading: SizedBox(
                            width: 24,
                            child: active
                                ? Icon(
                                    Icons.graphic_eq,
                                    color: context.musicColors.accent,
                                  )
                                : Text(
                                    '${index + 1}',
                                    textAlign: TextAlign.center,
                                  ),
                          ),
                          title: Text(
                            entry.song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${platformForId(entry.song.id).label} · ${entry.song.artist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: active,
                          onTap: () => player.selectEntry(entry.entryId),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PopupMenuButton<String>(
                                key: ValueKey('queue-actions-${entry.entryId}'),
                                tooltip: '${entry.song.name}的队列操作',
                                onSelected: (action) => action == 'next'
                                    ? player.moveNext(entry.entryId)
                                    : player.removeEntry(entry.entryId),
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'next',
                                    enabled: !active,
                                    child: const Text('下一首播放'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'remove',
                                    child: Text('从队列移除'),
                                  ),
                                ],
                                icon: const Icon(Icons.more_horiz_rounded),
                              ),
                              ReorderableDragStartListener(
                                index: index,
                                child: Semantics(
                                  label: '拖动排序：${entry.song.name}',
                                  customSemanticsActions: {
                                    if (index > 0)
                                      const CustomSemanticsAction(
                                        label: '上移',
                                      ): () => player.moveEntry(
                                        entry.entryId,
                                        index - 1,
                                      ),
                                    if (index < state.queue.length - 1)
                                      const CustomSemanticsAction(
                                        label: '下移',
                                      ): () => player.moveEntry(
                                        entry.entryId,
                                        index + 1,
                                      ),
                                  },
                                  child: SizedBox(
                                    key: ValueKey(
                                      'queue-drag-${entry.entryId}',
                                    ),
                                    width: 48,
                                    height: 48,
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      color: context.musicColors.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
