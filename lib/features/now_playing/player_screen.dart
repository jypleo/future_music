import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/content_scope.dart';
import '../../app/tv_mode_controller.dart';
import '../../core/widgets/platform_badge.dart';
import '../../app/theme.dart';
import '../../app/adaptive_frame.dart' show ContentWidth;
import '../../core/models/music.dart';
import '../../core/network/artwork_image.dart';
import '../../core/widgets/music_widgets.dart';
import '../../core/widgets/playback_mode_button.dart';
import 'seek_bar.dart';
import 'quality_sheet.dart';
import '../../core/widgets/song_actions.dart';
import '../../core/widgets/desktop_volume_button.dart';
import 'lyrics_view.dart';
import '../catalog/catalog_navigation.dart';
import 'comments_screen.dart';

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song =
        (ref.watch(playbackProvider).value ?? ref.read(playerProvider).state)
            .song;
    return song == null
        ? const _PlayerContent()
        : ContentScope(id: song.id, child: const _PlayerContent());
  }
}

class _PlayerContent extends ConsumerWidget {
  const _PlayerContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    final song = state.song;
    if (song == null) {
      return Scaffold(
        backgroundColor: context.musicColors.background,
        appBar: AppBar(
          leading: IconButton(
            tooltip: '关闭播放器',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          ),
        ),
        body: const Center(
          child: PageMessage('先选一首音乐，再开始聆听', icon: Icons.album_rounded),
        ),
      );
    }
    final liked =
        ref.watch(likedSongsProvider).value?.contains(song.id) ?? false;
    return Scaffold(
      backgroundColor: context.musicColors.background,
      body: AuroraBackground(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: SizedBox(
              height: math.max(constraints.maxHeight, 640),
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: '收起播放器',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 32,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '正在播放',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                PlatformBadge(song.id),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '播放队列',
                            onPressed: () => showQueue(context),
                            icon: const Icon(Icons.queue_music_rounded),
                          ),
                          if (isDesktopPlatform(context))
                            const DesktopVolumeButton(),
                        ],
                      ),
                    ),
                    Expanded(
                      child: PlayerVisual(
                        song: song,
                        position: state.position,
                        artwork: LayoutBuilder(
                          builder: (context, constraints) {
                            final diameter = math
                                .min(
                                  constraints.maxWidth - 54,
                                  constraints.maxHeight * .69,
                                )
                                .clamp(200.0, 370.0);
                            return Center(
                              child: GestureDetector(
                                onHorizontalDragEnd: (details) {
                                  if ((details.primaryVelocity ?? 0) > 250) {
                                    ref.read(playerProvider).previous();
                                  }
                                  if ((details.primaryVelocity ?? 0) < -250) {
                                    ref.read(playerProvider).next();
                                  }
                                },
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    SizedBox(
                                      width: diameter,
                                      height: diameter,
                                      child: CustomPaint(
                                        painter: VinylPainter(),
                                        child: Center(
                                          child: SizedBox(
                                            width: diameter * .43,
                                            height: diameter * .43,
                                            child: ClipOval(
                                              child: song.artwork == null
                                                  ? ColoredBox(
                                                      color: context
                                                          .musicColors
                                                          .elevated,
                                                      child: Icon(
                                                        Icons
                                                            .music_note_rounded,
                                                        color: context
                                                            .musicColors
                                                            .accent,
                                                        size: 56,
                                                      ),
                                                    )
                                                  : Image(
                                                      image:
                                                          ResizeImage.resizeIfNeeded(
                                                            (diameter * 1.3)
                                                                .round(),
                                                            null,
                                                            ArtworkImage(
                                                              song.artwork!,
                                                            ),
                                                          ),
                                                      key: ValueKey(
                                                        song.artwork,
                                                      ),
                                                      fit: BoxFit.cover,
                                                      errorBuilder: (_, _, _) =>
                                                          ColoredBox(
                                                            color: context
                                                                .musicColors
                                                                .elevated,
                                                            child: Icon(
                                                              Icons
                                                                  .music_note_rounded,
                                                              color: context
                                                                  .musicColors
                                                                  .accent,
                                                            ),
                                                          ),
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      right: diameter * .04,
                                      top: diameter * .03,
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          size: Size(
                                            diameter * .38,
                                            diameter * .53,
                                          ),
                                          painter: ToneArmPainter(
                                            context.musicColors.accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    ContentWidth(
                      maxWidth: 800,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(28, 10, 28, 34),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        song.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 24,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 7),
                                      InkWell(
                                        key: const ValueKey(
                                          'player-view-artist',
                                        ),
                                        onTap: () => openSongCatalog(
                                          context,
                                          ref,
                                          song,
                                          artist: true,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 6,
                                          ),
                                          child: Text(
                                            song.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: context.musicColors.muted,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: '查看评论',
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => inheritContentScope(
                                          context,
                                          CommentsScreen(song: song),
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.mode_comment_outlined),
                                ),
                                IconButton(
                                  tooltip: liked ? '取消喜欢' : '喜欢音乐',
                                  onPressed: () async {
                                    try {
                                      await ref
                                          .read(likedSongsProvider.notifier)
                                          .toggle(song.id);
                                    } catch (error) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(failureText(error)),
                                          ),
                                        );
                                      }
                                    }
                                  },
                                  icon: Icon(
                                    liked
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    color: liked
                                        ? context.musicColors.rose
                                        : context.musicColors.accent,
                                    size: 28,
                                  ),
                                ),
                                SongActionsButton(song),
                              ],
                            ),
                            const SizedBox(height: 14),
                            PlaybackSeekBar(
                              state,
                              onSeek: (value) =>
                                  ref.read(playerProvider).seek(value),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    formatTime(state.position),
                                    style: TextStyle(
                                      color: context.musicColors.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const Spacer(),
                                  const QualityButton(),
                                  const Spacer(),
                                  Text(
                                    formatTime(state.duration ?? Duration.zero),
                                    style: TextStyle(
                                      color: context.musicColors.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const PlaybackModeButton(),
                                IconButton(
                                  tooltip: '上一首',
                                  onPressed: () =>
                                      ref.read(playerProvider).previous(),
                                  icon: const Icon(
                                    Icons.skip_previous_rounded,
                                    size: 38,
                                  ),
                                ),
                                SizedBox(
                                  width: 68,
                                  height: 68,
                                  child: FilledButton(
                                    autofocus: ref.watch(isTvModeProvider),
                                    onPressed: state.loading
                                        ? null
                                        : () =>
                                              ref.read(playerProvider).toggle(),
                                    style: FilledButton.styleFrom(
                                      shape: const CircleBorder(),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: state.loading
                                        ? SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(
                                              color:
                                                  context.musicColors.onAccent,
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Icon(
                                            state.playing
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            size: 38,
                                          ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '下一首',
                                  onPressed: () =>
                                      ref.read(playerProvider).next(),
                                  icon: const Icon(
                                    Icons.skip_next_rounded,
                                    size: 38,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '播放队列',
                                  onPressed: () => showQueue(context),
                                  icon: const Icon(Icons.queue_music_rounded),
                                ),
                              ],
                            ),
                            if (state.error != null ||
                                state.persistenceError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  state.error ?? state.persistenceError!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VinylPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            MusicColors.elevated,
            MusicColors.surface,
            MusicColors.record,
          ],
          stops: [.37, .42, 1],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    for (var i = 0; i < 9; i++) {
      canvas.drawCircle(
        center,
        radius * (.47 + i * .055),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..color = i.isEven
              ? const Color(0x303B4866)
              : const Color(0x18788DAF),
      );
    }
    canvas.drawCircle(
      center,
      radius * .98,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = MusicColors.outline,
    );
  }

  @override
  bool shouldRepaint(covariant VinylPainter oldDelegate) => false;
}

class ToneArmPainter extends CustomPainter {
  ToneArmPainter(this.accent);
  final Color accent;
  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width * .8, size.height * .08);
    final end = Offset(size.width * .2, size.height * .84);
    final paint = Paint()
      ..color = accent.withValues(alpha: .86)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(
      origin,
      size.width * .13,
      Paint()..color = accent.withValues(alpha: .15),
    );
    canvas.drawCircle(
      origin,
      size.width * .08,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      origin,
      end,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: end,
          width: size.width * .2,
          height: size.height * .09,
        ),
        const Radius.circular(4),
      ),
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(covariant ToneArmPainter oldDelegate) =>
      oldDelegate.accent != accent;
}
