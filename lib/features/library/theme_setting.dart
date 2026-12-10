import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/theme_controller.dart';

class ThemeSetting extends ConsumerWidget {
  const ThemeSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(themeChoiceProvider);
    return Material(
      color: context.musicColors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: const ValueKey('library-theme'),
        leading: Icon(
          Icons.palette_outlined,
          color: context.musicColors.accent,
        ),
        title: const Text('外观主题'),
        subtitle: Text(choice.label),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const _ThemeSheet(),
        ),
      ),
    );
  }
}

class _ThemeSheet extends ConsumerWidget {
  const _ThemeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(themeChoiceProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Text(
                '外观主题',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
            ),
            for (final choice in ThemeChoice.values)
              ListTile(
                key: ValueKey('theme-option-${choice.name}'),
                autofocus: selected == choice,
                selected: selected == choice,
                selectedColor: context.musicColors.accent,
                leading: Icon(choice.icon),
                title: Text(choice.label),
                subtitle: choice == ThemeChoice.system
                    ? const Text('随设备的浅色或深色外观自动切换')
                    : null,
                trailing: selected == choice
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final controller = ref.read(themeChoiceProvider.notifier);
                  Navigator.pop(context);
                  try {
                    await controller.select(choice);
                  } catch (_) {
                    if (messenger.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('主题保存失败，请重试')),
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
