import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';

int activeLyricIndex(List<LyricLine> lines, Duration position) {
  var low = 0;
  var high = lines.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (lines[mid].time <= position) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low - 1;
}

class PlayerVisual extends ConsumerStatefulWidget {
  const PlayerVisual({
    super.key,
    required this.song,
    required this.position,
    required this.artwork,
  });
  final Song song;
  final Duration position;
  final Widget artwork;
  @override
  ConsumerState<PlayerVisual> createState() => _PlayerVisualState();
}

class _PlayerVisualState extends ConsumerState<PlayerVisual> {
  bool _showLyrics = false;
  @override
  Widget build(BuildContext context) {
    final lyrics = ref.watch(lyricsProvider(widget.song.id));
    if (MediaQuery.sizeOf(context).width >= 1000) {
      return Row(
        key: const ValueKey('wide-player-visual'),
        children: [
          Expanded(child: widget.artwork),
          const VerticalDivider(width: 32, indent: 32, endIndent: 32),
          Expanded(
            child: lyrics.when(
              skipLoadingOnReload: false,
              data: (lines) => lines.isEmpty
                  ? const Center(child: Text('暂无歌词'))
                  : LyricsPane(
                      key: ValueKey(widget.song.id),
                      lines: lines,
                      position: widget.position,
                      onSeek: (position) async {
                        final player = ref.read(playerProvider);
                        if (player.state.song?.id == widget.song.id) {
                          await player.seek(position);
                        }
                      },
                    ),
              loading: () => const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              error: (_, _) => Center(
                child: TextButton.icon(
                  onPressed: () =>
                      ref.invalidate(lyricsProvider(widget.song.id)),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('歌词加载失败，点击重试'),
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (_showLyrics) {
      return Stack(
        key: const ValueKey('lyrics-view'),
        fit: StackFit.expand,
        children: [
          Semantics(
            label: '返回唱片',
            button: true,
            child: GestureDetector(
              key: const ValueKey('lyrics-return-layer'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _showLyrics = false),
              child: const SizedBox.expand(),
            ),
          ),
          lyrics.when(
            skipLoadingOnReload: false,
            data: (lines) => lines.isEmpty
                ? IgnorePointer(
                    child: Center(
                      child: Text(
                        '暂无歌词',
                        style: TextStyle(color: context.musicColors.muted),
                      ),
                    ),
                  )
                : LyricsPane(
                    key: ValueKey(widget.song.id),
                    lines: lines,
                    position: widget.position,
                    onSeek: (position) async {
                      final player = ref.read(playerProvider);
                      if (player.state.song?.id != widget.song.id) return;
                      await player.seek(position);
                    },
                  ),
            loading: () => const IgnorePointer(
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, _) => Center(
              child: TextButton.icon(
                onPressed: () => ref.invalidate(lyricsProvider(widget.song.id)),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('歌词加载失败，点击重试'),
              ),
            ),
          ),
        ],
      );
    }

    final lines = lyrics.value ?? const <LyricLine>[];
    final current = activeLyricIndex(lines, widget.position);
    return Column(
      children: [
        Expanded(
          child: Semantics(
            label: '查看完整歌词',
            button: true,
            child: GestureDetector(
              key: const ValueKey('player-artwork'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _showLyrics = true),
              child: widget.artwork,
            ),
          ),
        ),
        SizedBox(
          height: 76,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Text(
                current >= 0 ? lines[current].text : '♪',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.musicColors.accent,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class LyricsPane extends StatefulWidget {
  const LyricsPane({
    super.key,
    required this.lines,
    required this.position,
    this.onSeek,
  });
  final List<LyricLine> lines;
  final Duration position;
  final Future<void> Function(Duration)? onSeek;
  @override
  State<LyricsPane> createState() => _LyricsPaneState();
}

class _LyricsPaneState extends State<LyricsPane> {
  final _scroll = ScrollController();
  bool _following = true;
  int _centered = -2;
  List<LyricLine>? _measuredLines;
  double? _measuredWidth;
  double? _measuredScale;
  TextStyle? _measuredStyle;
  TextDirection? _measuredDirection;
  final _heights = <double>[];
  final _offsets = <double>[];

  Future<void> _seek(LyricLine line) async {
    final lines = widget.lines;
    await widget.onSeek?.call(line.time);
    if (!mounted || !identical(lines, widget.lines)) return;
    setState(() {
      _following = true;
      _centered = -2;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScaler = MediaQuery.textScalerOf(context);
      final style = DefaultTextStyle.of(context).style.merge(
        const TextStyle(fontSize: 18, height: 1.5, fontWeight: FontWeight.w500),
      );
      final direction = Directionality.of(context);
      final width = constraints.maxWidth - 64;
      final scale = textScaler.scale(18);
      if (!identical(_measuredLines, widget.lines) ||
          width != _measuredWidth ||
          scale != _measuredScale ||
          style != _measuredStyle ||
          direction != _measuredDirection) {
        _heights.clear();
        _offsets.clear();
        var offset = 0.0;
        for (final line in widget.lines) {
          final painter = TextPainter(
            text: TextSpan(text: line.text, style: style),
            textDirection: direction,
            textAlign: TextAlign.center,
            textScaler: textScaler,
          )..layout(maxWidth: math.max(1, width));
          _offsets.add(offset);
          final height = math.max(46.0, painter.height + 18);
          _heights.add(height);
          offset += height;
          painter.dispose();
        }
        _measuredLines = widget.lines;
        _measuredWidth = width;
        _measuredScale = scale;
        _measuredStyle = style;
        _measuredDirection = direction;
        _centered = -2;
      }
      final current = activeLyricIndex(widget.lines, widget.position);
      final padding = constraints.maxHeight * .42;
      if (_following && _centered != current) {
        final first = _centered == -2;
        _centered = current;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_following ||
              !_scroll.hasClients ||
              _centered != current) {
            return;
          }
          final target = current < 0
              ? 0.0
              : (padding +
                        _offsets[current] +
                        _heights[current] / 2 -
                        constraints.maxHeight / 2)
                    .clamp(0.0, _scroll.position.maxScrollExtent);
          if (first) {
            _scroll.jumpTo(target);
          } else {
            _scroll.animateTo(
              target,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            );
          }
        });
      }
      return Stack(
        children: [
          NotificationListener<UserScrollNotification>(
            onNotification: (notification) {
              if (notification.direction != ScrollDirection.idle &&
                  _following) {
                setState(() => _following = false);
              }
              return false;
            },
            child: ListView.builder(
              key: const ValueKey('lyrics-scroll'),
              hitTestBehavior: HitTestBehavior.translucent,
              controller: _scroll,
              padding: EdgeInsets.symmetric(vertical: padding),
              itemCount: widget.lines.length,
              itemExtentBuilder: (index, _) => _heights[index],
              itemBuilder: (context, index) => Semantics(
                selected: index == current,
                button: widget.onSeek != null,
                label: widget.lines[index].text,
                hint: '跳转到 ${formatTime(widget.lines[index].time)}',
                onTap: widget.onSeek == null
                    ? null
                    : () => _seek(widget.lines[index]),
                excludeSemantics: true,
                child: Padding(
                  key: ValueKey('lyric-row-$index'),
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Center(
                    child: GestureDetector(
                      key: ValueKey('lyric-$index'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _seek(widget.lines[index]),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 9,
                        ),
                        child:
                            index == current &&
                                widget.lines[index].words.isNotEmpty
                            ? WordTimedLyric(
                                line: widget.lines[index],
                                position: widget.position,
                                style: style,
                              )
                            : Text(
                                widget.lines[index].text,
                                textAlign: TextAlign.center,
                                textWidthBasis: TextWidthBasis.longestLine,
                                style: style.copyWith(
                                  color: index == current
                                      ? context.musicColors.text
                                      : context.musicColors.muted.withValues(
                                          alpha: context.musicColors.isLight
                                              ? .8
                                              : .52,
                                        ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!_following)
            Positioned(
              bottom: 4,
              left: 0,
              right: 0,
              child: Center(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('lyrics-follow'),
                  onPressed: () => setState(() {
                    _following = true;
                    _centered = -2;
                  }),
                  icon: const Icon(Icons.my_location_rounded, size: 16),
                  label: const Text('回到当前歌词'),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Paints the original paragraph twice, clipping its highlight to each word's
/// actual shaped boxes. Wrapped words, spaces and surrogate pairs keep the
/// same layout as ordinary lyrics. Only playback positions trigger updates.
class WordTimedLyric extends StatelessWidget {
  const WordTimedLyric({
    super.key,
    required this.line,
    required this.position,
    required this.style,
  });
  final LyricLine line;
  final Duration position;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = _lyricPainter(
          line.text,
          effectiveStyle,
          scaler,
          direction,
        )..layout(maxWidth: constraints.maxWidth);
        final size = painter.size;
        painter.dispose();
        return CustomPaint(
          size: size,
          painter: _WordHighlightPainter(
            line,
            position,
            effectiveStyle,
            scaler,
            direction,
            constraints.maxWidth,
            context.musicColors,
          ),
        );
      },
    );
  }
}

TextPainter _lyricPainter(
  String text,
  TextStyle style,
  TextScaler scaler,
  TextDirection direction,
) => TextPainter(
  text: TextSpan(text: text, style: style),
  textAlign: TextAlign.center,
  textWidthBasis: TextWidthBasis.longestLine,
  textDirection: direction,
  textScaler: scaler,
);

class _WordHighlightPainter extends CustomPainter {
  _WordHighlightPainter(
    this.line,
    this.position,
    this.style,
    this.scaler,
    this.direction,
    this.maxWidth,
    this.colors,
  );
  final LyricLine line;
  final Duration position;
  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;
  final double maxWidth;
  final MusicPalette colors;

  @override
  void paint(Canvas canvas, Size size) {
    final base = _lyricPainter(
      line.text,
      style.copyWith(color: colors.text.withValues(alpha: .6)),
      scaler,
      direction,
    )..layout(maxWidth: maxWidth);
    final highlight = _lyricPainter(
      line.text,
      style.copyWith(color: colors.accent),
      scaler,
      direction,
    )..layout(maxWidth: maxWidth);
    base.paint(canvas, Offset.zero);
    final clip = Path();
    var offset = 0;
    for (final word in line.words) {
      final end = offset + word.text.length;
      final progress = word.progress(position);
      if (progress > 0) {
        final boxes = base.getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: end),
        );
        var remaining =
            boxes.fold<double>(0, (sum, box) => sum + box.right - box.left) *
            progress;
        for (final box in boxes) {
          final width = math.min(remaining, box.right - box.left);
          if (width <= 0) break;
          clip.addRect(
            Rect.fromLTWH(
              box.direction == TextDirection.rtl ? box.right - width : box.left,
              box.top,
              width,
              box.bottom - box.top,
            ),
          );
          remaining -= width;
        }
      }
      offset = end;
    }
    canvas.save();
    canvas.clipPath(clip);
    highlight.paint(canvas, Offset.zero);
    canvas.restore();
    base.dispose();
    highlight.dispose();
  }

  @override
  bool shouldRepaint(_WordHighlightPainter old) =>
      old.line != line ||
      old.position != position ||
      old.style != style ||
      old.scaler != scaler ||
      old.direction != direction ||
      old.maxWidth != maxWidth ||
      old.colors.scheme != colors.scheme;
}
