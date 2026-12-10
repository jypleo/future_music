import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/models/radio.dart';
import '../../core/playback/playback_coordinator.dart';
import '../../core/widgets/music_widgets.dart';
import 'radio_providers.dart';

class RadioScreen extends ConsumerStatefulWidget {
  const RadioScreen({super.key});
  @override
  ConsumerState<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends ConsumerState<RadioScreen> {
  RadioMode _selected = RadioMode.recommended;

  Future<void> _start(RadioMode mode) async {
    final account = ref.read(accountProvider);
    if (!account.isLoading && account.value == null) {
      context.go('/library');
      return;
    }
    await ref.read(radioActionsProvider).start(mode);
  }

  Future<void> _like(Song song) async {
    try {
      await ref.read(likedSongsProvider.notifier).toggle(song.id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final platform = ref.watch(currentPlatformProvider);
    final player = ref.read(playerProvider);
    final state = ref.watch(playbackProvider).value ?? player.state;
    final radio = state.radio;
    final account = ref.watch(accountProvider).value;
    final likes = account == null
        ? <String>{}
        : ref.watch(likedSongsProvider).value ?? <String>{};
    final mode = radio.pending ?? radio.mode;
    final selected = mode?.isFm == true ? mode! : _selected;
    final song = radio.active ? state.song : null;
    final heart = radio.mode == RadioMode.heart;
    return SafeArea(
      bottom: false,
      child: ListView(
        key: const ValueKey('radio-page'),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
        children: [
          Text(
            '无尽推荐',
            style: TextStyle(color: context.musicColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  platform.radioLabel,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (radio.active || radio.pending != null)
                TextButton.icon(
                  key: const ValueKey('radio-exit'),
                  onPressed: player.exitRadio,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('退出模式'),
                ),
            ],
          ),
          const SizedBox(height: 18),
          if (platform.supportsFmModes)
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<RadioMode>(
                showSelectedIcon: false,
                segments: [
                  for (final item in RadioMode.values.where(
                    (item) => item.isFm,
                  ))
                    ButtonSegment(value: item, label: Text(item.label)),
                ],
                selected: {selected},
                onSelectionChanged: (selection) {
                  setState(() => _selected = selection.single);
                  if (radio.active || radio.pending != null) {
                    _start(selection.single);
                  }
                },
              ),
            ),
          const SizedBox(height: 22),
          Container(
            key: const ValueKey('radio-card'),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: context.musicColors.isLight
                    ? [
                        heart
                            ? context.musicColors.violetSurface
                            : context.musicColors.glow,
                        context.musicColors.elevated,
                        context.musicColors.surface,
                      ]
                    : heart
                    ? [
                        Color(0xFF42243F),
                        Color(0xFF241F3D),
                        context.musicColors.surface,
                      ]
                    : [
                        Color(0xFF223E58),
                        Color(0xFF252945),
                        context.musicColors.surface,
                      ],
              ),
              border: Border.all(
                color: context.musicColors.outline.withValues(alpha: .55),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(22, 30, 22, 24),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final size = (constraints.maxWidth * .7).clamp(
                      130.0,
                      240.0,
                    );
                    final next =
                        radio.active && state.index + 1 < state.queue.length
                        ? state.queue[state.index + 1].song
                        : null;
                    return SizedBox(
                      width: size + 28,
                      height: size + 14,
                      child: Stack(
                        children: [
                          Positioned(
                            right: 0,
                            top: 14,
                            child: Transform.rotate(
                              angle: .08,
                              child: Opacity(
                                opacity: .45,
                                child: Cover(
                                  next?.artwork,
                                  size: size - 12,
                                  radius: 18,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            top: 0,
                            child: Material(
                              color: context.musicColors.elevated,
                              elevation: 12,
                              shadowColor: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: const ValueKey('radio-artwork'),
                                onTap: song == null
                                    ? null
                                    : () => context.push('/player'),
                                child: song == null
                                    ? SizedBox(
                                        width: size,
                                        height: size,
                                        child: Icon(
                                          Icons.sensors_rounded,
                                          size: 68,
                                          color: context.musicColors.accent
                                              .withValues(alpha: .8),
                                        ),
                                      )
                                    : Cover(
                                        song.artwork,
                                        size: size,
                                        radius: 20,
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 26),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      heart ? Icons.favorite_rounded : Icons.sensors_rounded,
                      size: 15,
                      color: heart
                          ? context.musicColors.rose
                          : context.musicColors.accent,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        platform.isQq
                            ? (heart ? '歌曲雷达' : '猜你喜欢')
                            : platform.isSoda
                            ? (heart
                                  ? '相似推荐'
                                  : '听歌模式 · ${(mode ?? selected).label}')
                            : mode?.title ?? selected.title,
                        style: TextStyle(
                          color: context.musicColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  song?.name ?? '听见更多好音乐',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  radio.pending != null
                      ? '正在为你挑选歌曲…'
                      : state.loading && radio.active
                      ? '正在缓冲…'
                      : song == null
                      ? '根据你的口味，一首接一首推荐'
                      : song.artist,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.musicColors.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 22),
                if (song == null || !radio.active)
                  FilledButton.icon(
                    key: const ValueKey('radio-start'),
                    onPressed: radio.pending != null
                        ? null
                        : () => _start(selected),
                    icon: radio.pending != null
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded),
                    label: Text(account == null ? '登录后收听' : '开始收听'),
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (!heart && platform.isNetease)
                        IconButton(
                          key: const ValueKey('radio-trash'),
                          tooltip: '不喜欢这首歌',
                          onPressed: radio.busy ? null : player.trashRadioSong,
                          icon: radio.trashing
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.delete_outline_rounded),
                        ),
                      IconButton(
                        key: const ValueKey('radio-like'),
                        tooltip: likes.contains(song.id) ? '取消喜欢' : '喜欢这首歌',
                        onPressed: radio.busy ? null : () => _like(song),
                        icon: Icon(
                          likes.contains(song.id)
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: likes.contains(song.id)
                              ? context.musicColors.rose
                              : context.musicColors.text,
                        ),
                      ),
                      FilledButton(
                        key: const ValueKey('radio-toggle'),
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(16),
                        ),
                        onPressed: radio.pending != null ? null : player.toggle,
                        child: Icon(
                          state.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 30,
                          semanticLabel: state.playing ? '暂停电台' : '播放电台',
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('radio-next'),
                        tooltip: '下一首推荐',
                        onPressed: radio.busy ? null : player.next,
                        icon: const Icon(Icons.skip_next_rounded, size: 30),
                      ),
                    ],
                  ),
                if (radio.fetching)
                  Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text(
                      '正在补充推荐…',
                      style: TextStyle(
                        color: context.musicColors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (radio.error != null ||
                    (radio.active && state.error != null))
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(
                      children: [
                        Text(
                          radio.error ?? state.error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: context.musicColors.error,
                            height: 1.5,
                          ),
                        ),
                        if (radio.active && radio.error != null)
                          TextButton(
                            key: const ValueKey('radio-retry'),
                            onPressed: radio.fetching
                                ? null
                                : player.retryRadioFeed,
                            child: const Text('重试推荐'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Text(
            platform.isQq ? '歌曲雷达' : '心动模式',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: context.musicColors.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: context.musicColors.outline.withValues(alpha: .55),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            context.musicColors.rose,
                            context.musicColors.violet,
                          ],
                        ),
                        borderRadius: BorderRadius.all(Radius.circular(14)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(13),
                        child: Icon(
                          Icons.favorite_rounded,
                          color: Colors.white,
                          size: 25,
                        ),
                      ),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        '从你喜欢的音乐出发',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  platform.isNetease
                      ? '以红心歌曲为起点，发现风格相似的音乐，与你的喜欢穿插播放。'
                      : '以喜欢的歌曲为起点，发现更多相似音乐。',
                  style: TextStyle(
                    color: context.musicColors.muted,
                    height: 1.7,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('radio-heart'),
                    style: FilledButton.styleFrom(
                      backgroundColor: heart
                          ? context.musicColors.elevated
                          : context.musicColors.rose,
                      foregroundColor: heart
                          ? context.musicColors.text
                          : context.musicColors.onAccent,
                    ),
                    onPressed: radio.pending == RadioMode.heart
                        ? null
                        : heart
                        ? player.exitRadio
                        : () => _start(RadioMode.heart),
                    icon: Icon(
                      heart ? Icons.close_rounded : Icons.favorite_rounded,
                    ),
                    label: Text(
                      heart
                          ? (platform.isQq ? '退出歌曲雷达' : '退出心动模式')
                          : radio.pending == RadioMode.heart
                          ? '正在开启…'
                          : account == null
                          ? '登录后开启'
                          : (platform.isQq ? '开启歌曲雷达' : '开启心动模式'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '切换页面可继续收听；退出模式恢复原队列并暂停。',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.musicColors.muted,
              fontSize: 11,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}
