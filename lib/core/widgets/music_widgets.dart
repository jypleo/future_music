import 'desktop_volume_button.dart';
import '../models/music_platform.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/adaptive_frame.dart' show AdaptiveFrame, wideLayoutBreakpoint;
import '../../app/providers.dart';
import '../../app/tv_mode_controller.dart';
import 'queue_sheet.dart';
import 'song_actions.dart';

export 'queue_sheet.dart';
import '../../app/theme.dart';
import '../models/music.dart';
import '../network/artwork_image.dart';

class Cover extends StatelessWidget {
  const Cover(this.uri, {super.key, this.size = 56, this.radius = 12});
  final Uri? uri;
  final double size;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: context.musicColors.elevated,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          color: context.musicColors.accent,
          size: size * .35,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: uri == null
            ? placeholder
            : Image(
                key: ValueKey('cover:$uri'),
                image: ResizeImage.resizeIfNeeded(
                  (size * 3).round(),
                  null,
                  ArtworkImage(
                    uri!.replace(
                      queryParameters: {
                        ...uri!.queryParameters,
                        'param': '${(size * 3).round()}y${(size * 3).round()}',
                      },
                    ),
                  ),
                ),
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class PageMessage extends StatelessWidget {
  const PageMessage(
    this.message, {
    super.key,
    this.icon = Icons.graphic_eq_rounded,
    this.retry,
  });
  final String message;
  final IconData icon;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 38, color: context.musicColors.accent),
        const SizedBox(height: 16),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.musicColors.muted, height: 1.6),
        ),
        if (retry != null) ...[
          const SizedBox(height: 16),
          OutlinedButton(onPressed: retry, child: const Text('重试')),
        ],
      ],
    ),
  );
}

class SongTile extends ConsumerStatefulWidget {
  const SongTile(
    this.song, {
    super.key,
    required this.onTap,
    this.number,
    this.playlist,
    this.showPlatform = false,
  });
  final Song song;
  final VoidCallback onTap;
  final int? number;
  final Playlist? playlist;
  final bool showPlatform;

  @override
  ConsumerState<SongTile> createState() => _SongTileState();
}

class _SongTileState extends ConsumerState<SongTile> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused && mounted) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.35,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final active =
        ref.watch(playbackProvider.select((s) => s.value?.song?.id)) ==
        widget.song.id;
    final tvMode = ref.watch(isTvModeProvider);
    final colors = context.musicColors;
    final highlight = _focused && tvMode;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      margin: tvMode
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 2)
          : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: highlight
            ? colors.accent.withValues(alpha: 0.2)
            : (_focused ? colors.accent.withValues(alpha: 0.1) : null),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlight
              ? colors.accent
              : (_focused
                    ? colors.accent.withValues(alpha: 0.5)
                    : Colors.transparent),
          width: highlight ? 2.5 : 1.5,
        ),
        boxShadow: highlight
            ? [
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.22),
                  blurRadius: 12,
                ),
              ]
            : const [],
      ),
      child: ListTile(
        onTap: widget.onTap,
        onFocusChange: _onFocusChange,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        contentPadding: EdgeInsets.symmetric(
          horizontal: tvMode ? 12 : 20,
          vertical: 4,
        ),
        leading: widget.number == null
            ? Cover(widget.song.artwork, size: 50)
            : SizedBox(
                width: 28,
                child: Center(
                  child: active
                      ? Icon(Icons.graphic_eq, color: colors.accent, size: 22)
                      : Text(
                          '${widget.number}',
                          style: TextStyle(
                            color: highlight ? colors.accent : colors.muted,
                            fontWeight: highlight ? FontWeight.w700 : null,
                          ),
                        ),
                ),
              ),
        title: Text(
          widget.song.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: active || highlight ? colors.accent : colors.text,
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        subtitle: Text(
          '${widget.showPlatform || platformForId(widget.song.id) != ref.watch(currentPlatformProvider) ? '${platformForId(widget.song.id).label} · ' : ''}${widget.song.artist}${widget.song.album.isEmpty ? '' : ' · ${widget.song.album}'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.muted, fontSize: 12),
        ),
        trailing: SongActionsButton(widget.song, playlist: widget.playlist),
      ),
    );
  }
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 大屏或 TV 模式下外层 AdaptiveFrame 已展示底部常驻播放器，详情页不再重复显示 MiniPlayer。
    final hasDesktopTransport =
        context.findAncestorWidgetOfExactType<AdaptiveFrame>() != null &&
        (ref.watch(isTvModeProvider) ||
            MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint);
    if (hasDesktopTransport) return const SizedBox.shrink();
    final state =
        ref.watch(playbackProvider).value ?? ref.read(playerProvider).state;
    final song = state.song;
    if (song == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Material(
        color: context.musicColors.elevated,
        borderRadius: BorderRadius.circular(36),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/player'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
                child: Row(
                  children: [
                    Cover(song.artwork, size: 46, radius: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            state.error ??
                                state.persistenceError ??
                                '${platformForId(song.id).label} · ${song.artist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: state.error == null
                                  ? context.musicColors.muted
                                  : Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (state.loading)
                      const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: state.playing ? '暂停' : '播放',
                        onPressed: () => ref.read(playerProvider).toggle(),
                        icon: Icon(
                          state.playing
                              ? Icons.pause_circle_outline
                              : Icons.play_circle_outline,
                          size: 32,
                        ),
                      ),
                    IconButton(
                      tooltip: '播放队列',
                      onPressed: () => showQueue(context),
                      icon: const Icon(Icons.queue_music_rounded),
                    ),
                    if (isDesktopPlatform(context)) const DesktopVolumeButton(),
                  ],
                ),
              ),
              LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: Colors.transparent,
                value:
                    state.duration == null ||
                        state.duration!.inMilliseconds == 0
                    ? 0
                    : (state.position.inMilliseconds /
                              state.duration!.inMilliseconds)
                          .clamp(0, 1),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AuroraBackground extends StatelessWidget {
  const AuroraBackground({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: Alignment(-.8, -1),
        radius: 1.5,
        colors: [context.musicColors.glow, context.musicColors.background],
        stops: [0, .7],
      ),
    ),
    child: child,
  );
}

String failureText(Object error) =>
    error is MusicFailure ? error.message : '暂时无法加载，请稍后重试';
