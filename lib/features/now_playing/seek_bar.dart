import 'package:flutter/material.dart';

import '../../core/playback/playback_coordinator.dart';

/// A drag previews locally; only releasing it sends a command to the engine.
class PlaybackSeekBar extends StatefulWidget {
  const PlaybackSeekBar(this.snapshot, {super.key, required this.onSeek});
  final ValueChanged<Duration> onSeek;
  final PlaybackSnapshot snapshot;
  @override
  State<PlaybackSeekBar> createState() => _PlaybackSeekBarState();
}

class _PlaybackSeekBarState extends State<PlaybackSeekBar> {
  double? _preview;
  int? _entry;
  int? get _currentEntry => widget.snapshot.index < 0
      ? null
      : widget.snapshot.queue[widget.snapshot.index].entryId;
  @override
  void didUpdateWidget(covariant PlaybackSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry != _currentEntry) _preview = null;
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.snapshot.duration?.inMilliseconds.toDouble() ?? 0;
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 2,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      ),
      child: Slider(
        semanticFormatterCallback: (value) => '${value ~/ 1000} 秒',
        max: duration > 0 ? duration : 1,
        value: (_preview ?? widget.snapshot.position.inMilliseconds.toDouble())
            .clamp(0, duration > 0 ? duration : 1),
        onChangeStart: duration <= 0
            ? null
            : (_) {
                _entry = _currentEntry;
              },
        onChanged: duration <= 0
            ? null
            : (value) => setState(() => _preview = value),
        onChangeEnd: duration <= 0
            ? null
            : (value) {
                final entry = _entry;
                setState(() => _preview = null);
                if (entry == _currentEntry) {
                  widget.onSeek(Duration(milliseconds: value.round()));
                }
              },
      ),
    );
  }
}
