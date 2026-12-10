import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';

bool isDesktopPlatform(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };

IconData _volumeIcon(double volume) => volume == 0
    ? Icons.volume_off_rounded
    : volume < .5
    ? Icons.volume_down_rounded
    : Icons.volume_up_rounded;

class DesktopVolumeButton extends ConsumerWidget {
  const DesktopVolumeButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider);
    final state = ref.watch(playbackProvider).value ?? player.state;
    return IconButton(
      key: const ValueKey('desktop-volume'),
      tooltip: '音量 ${(state.volume * 100).round()}%',
      icon: Icon(_volumeIcon(state.volume)),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => const _VolumeDialog(),
      ),
    );
  }
}

class _VolumeDialog extends ConsumerStatefulWidget {
  const _VolumeDialog();

  @override
  ConsumerState<_VolumeDialog> createState() => _VolumeDialogState();
}

class _VolumeDialogState extends ConsumerState<_VolumeDialog> {
  final _sliderFocus = FocusNode(debugLabel: 'volume-slider');

  @override
  void dispose() {
    _sliderFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = ref.read(playerProvider);
    final state = ref.watch(playbackProvider).value ?? player.state;
    final percent = (state.volume * 100).round();
    return AlertDialog(
      title: const Text('音量'),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('volume-mute'),
                    tooltip: state.volume == 0 ? '恢复音量' : '静音',
                    onPressed: player.toggleMute,
                    icon: Icon(_volumeIcon(state.volume)),
                  ),
                  Expanded(
                    child: Slider(
                      key: const ValueKey('volume-slider'),
                      focusNode: _sliderFocus,
                      autofocus: true,
                      value: state.volume,
                      divisions: 100,
                      label: '$percent%',
                      semanticFormatterCallback: (value) =>
                          '${(value * 100).round()}%',
                      onChanged: player.setVolume,
                      onChangeStart: (_) => _sliderFocus.requestFocus(),
                    ),
                  ),
                  SizedBox(
                    width: 48,
                    child: Text('$percent%', textAlign: TextAlign.end),
                  ),
                ],
              ),
              Text(
                '仅调整应用音量，不影响系统音量',
                style: TextStyle(
                  color: context.musicColors.muted,
                  fontSize: 12,
                ),
              ),
              if (state.volumeError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    state.volumeError!,
                    style: TextStyle(color: context.musicColors.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    );
  }
}
