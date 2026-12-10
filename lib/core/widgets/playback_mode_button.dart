import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../playback/playback_coordinator.dart' as playback;

IconData _icon(playback.RepeatMode mode) => switch (mode) {
  playback.RepeatMode.sequence => Icons.format_list_numbered_rounded,
  playback.RepeatMode.queue => Icons.repeat_rounded,
  playback.RepeatMode.one => Icons.repeat_one_rounded,
  playback.RepeatMode.shuffle => Icons.shuffle_rounded,
};

class PlaybackModeButton extends ConsumerWidget {
  const PlaybackModeButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    if (state.radio.mode case final mode?) {
      return IconButton(
        key: const ValueKey('playback-mode'),
        tooltip: '退出${mode.title}',
        icon: Icon(
          mode.isFm ? Icons.sensors_rounded : Icons.favorite_rounded,
          color: context.musicColors.accent,
        ),
        onPressed: ref.read(playerProvider).exitRadio,
      );
    }
    return IconButton(
      key: const ValueKey('playback-mode'),
      tooltip: '播放模式：${state.repeat.label}',
      icon: Icon(_icon(state.repeat), color: context.musicColors.accent),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const _PlaybackModeSheet(),
      ),
    );
  }
}

class _PlaybackModeSheet extends ConsumerWidget {
  const _PlaybackModeSheet();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 4, 24, 16),
                child: Text(
                  '播放模式',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
              for (final mode in [
                playback.RepeatMode.sequence,
                playback.RepeatMode.queue,
                playback.RepeatMode.one,
                playback.RepeatMode.shuffle,
              ])
                ListTile(
                  key: ValueKey('mode-${mode.name}'),
                  autofocus: mode == state.repeat,
                  selected: mode == state.repeat,
                  selectedColor: context.musicColors.accent,
                  leading: Icon(_icon(mode)),
                  title: Text(mode.label),
                  subtitle: Text(mode.description),
                  trailing: mode == state.repeat
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    ref.read(playerProvider).setRepeat(mode);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
