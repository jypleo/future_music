import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/tv_mode_controller.dart';

/// “我的”页面中的客户端模式（Android TV）设置项。
class TvModeSetting extends ConsumerWidget {
  const TvModeSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(tvModeChoiceProvider);
    final activeTv = ref.watch(isTvModeProvider);
    final status = choice == TvModeChoice.auto
        ? '${choice.label} · 当前为${activeTv ? '电视模式' : '标准模式'}'
        : choice.label;
    return Material(
      color: context.musicColors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: const ValueKey('library-tv-mode'),
        leading: Icon(
          activeTv ? Icons.tv_rounded : Icons.devices_rounded,
          color: context.musicColors.accent,
        ),
        title: const Text('客户端模式'),
        subtitle: Text(status),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const _TvModeSheet(),
        ),
      ),
    );
  }
}

class _TvModeSheet extends ConsumerWidget {
  const _TvModeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(tvModeChoiceProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Text(
                '客户端模式',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
            ),
            for (final choice in TvModeChoice.values)
              ListTile(
                key: ValueKey('tv-mode-option-${choice.name}'),
                autofocus: selected == choice,
                selected: selected == choice,
                selectedColor: context.musicColors.accent,
                leading: Icon(choice.icon),
                title: Text(choice.label),
                subtitle: Text(choice.subtitle),
                trailing: selected == choice
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final controller = ref.read(tvModeChoiceProvider.notifier);
                  Navigator.pop(context);
                  try {
                    await controller.select(choice);
                  } catch (_) {
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('客户端模式保存失败，请重试')),
                      );
                    }
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}
