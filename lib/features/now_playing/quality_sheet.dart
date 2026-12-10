import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/content_scope.dart';
import '../../app/theme.dart';
import '../../core/models/audio_quality.dart';
import '../../core/models/music_platform.dart' show platformForId;

Future<void> showQualitySheet(BuildContext context) =>
    showContentBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const QualitySheet(),
    );

class QualityButton extends ConsumerWidget {
  const QualityButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    return TextButton(
      key: const ValueKey('playback-quality'),
      onPressed: () => showQualitySheet(context),
      style: TextButton.styleFrom(
        minimumSize: const Size(96, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.pendingQuality != null) ...[
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            state.quality == null ? '选择音质' : qualityLabel(state.quality),
            style: const TextStyle(fontSize: 12),
          ),
          if (state.qualityError != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.info_outline_rounded, size: 14),
            ),
          const Icon(Icons.expand_more_rounded, size: 16),
        ],
      ),
    );
  }
}

class QualitySheet extends ConsumerWidget {
  const QualitySheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider);
    final state = ref.watch(playbackProvider).value ?? player.state;
    final platform = state.song == null
        ? ref.watch(contentPlatformProvider)
        : platformForId(state.song!.id);
    final actual = qualityLabel(state.quality);
    final different =
        state.quality != null && state.quality != state.requestedQuality.level;
    final pending = state.pendingQuality;
    Widget option(AudioQuality quality, {bool card = false}) {
      final selected = state.preferredQuality == quality;
      final busy = pending == quality;
      final icon = switch (quality) {
        AudioQuality.sky => Icons.surround_sound_rounded,
        AudioQuality.jymaster => Icons.album_rounded,
        AudioQuality.vivid => Icons.spatial_audio_rounded,
        AudioQuality.jyeffect => Icons.graphic_eq_rounded,
        AudioQuality.hires => Icons.high_quality_rounded,
        AudioQuality.lossless => Icons.multitrack_audio_rounded,
        _ => Icons.audiotrack_rounded,
      };
      final enabled = state.song != null && state.quality != null;
      final color = selected
          ? context.musicColors.accent
          : context.musicColors.text;
      Widget indicator() => busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 22,
              color: selected
                  ? context.musicColors.accent
                  : context.musicColors.muted,
            );
      return Semantics(
        selected: selected,
        child: Material(
          color: card ? context.musicColors.elevated : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: ValueKey('quality-${quality.level}'),
            borderRadius: BorderRadius.circular(18),
            onTap: enabled && !busy
                ? () => player.changeQuality(quality)
                : null,
            child: Padding(
              padding: EdgeInsets.all(card ? 16 : 12),
              child: card
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              icon,
                              color: context.musicColors.accent,
                              size: 30,
                            ),
                            const Spacer(),
                            indicator(),
                          ],
                        ),
                        const SizedBox(height: 15),
                        Text(
                          quality.label,
                          style: TextStyle(
                            color: color,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          quality.description,
                          style: TextStyle(
                            color: context.musicColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: context.musicColors.elevated,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            icon,
                            color: context.musicColors.accent,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                quality.label,
                                style: TextStyle(
                                  color: color,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                quality.description,
                                style: TextStyle(
                                  color: context.musicColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        indicator(),
                      ],
                    ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .78,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '当前歌曲音质',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: '关闭音质选择',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              pending != null
                  ? '正在切换至${pending.label}… 当前播放：$actual'
                  : '当前播放：$actual · 默认选择：${state.preferredQuality.label}',
              style: TextStyle(color: context.musicColors.accent, fontSize: 12),
            ),
          ),
          if (state.qualityError != null || different)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
              child: Text(
                state.qualityError ??
                    '${state.requestedQuality.label}未返回，当前使用$actual；受歌曲音源与账号权益影响',
                key: const ValueKey('quality-notice'),
                style: TextStyle(
                  color: context.musicColors.muted,
                  fontSize: 12,
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, 10, 24, 12),
            child: Text(
              '选择会应用于后续歌曲。高级音质取决于歌曲、账号权益与设备支持。',
              style: TextStyle(color: context.musicColors.muted, fontSize: 12),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              child: Column(
                children: [
                  if (platform.qualities.contains(AudioQuality.sky))
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final cards = [AudioQuality.sky, AudioQuality.jymaster];
                        if (constraints.maxWidth < 320 ||
                            MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                          return Column(
                            children: cards
                                .map(
                                  (q) => Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: option(q),
                                  ),
                                )
                                .toList(),
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final q in cards)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: option(q, card: true),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: 10),
                  for (final q in [
                    AudioQuality.vivid,
                    AudioQuality.jyeffect,
                    AudioQuality.hires,
                    AudioQuality.lossless,
                    AudioQuality.exhigh,
                    AudioQuality.higher,
                    AudioQuality.standard,
                  ].where(platform.qualities.contains))
                    option(q),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
