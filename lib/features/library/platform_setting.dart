import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/platform_controller.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/widgets/music_widgets.dart';

class PlatformSetting extends ConsumerStatefulWidget {
  const PlatformSetting({super.key});
  @override
  ConsumerState<PlatformSetting> createState() => _PlatformSettingState();
}

class _PlatformSettingState extends ConsumerState<PlatformSetting> {
  bool _switching = false;
  Future<void> _choose() async {
    final current = ref.read(currentPlatformProvider);
    final controller = ref.read(platformControllerProvider);
    if (controller == null || _switching) return;
    final selected = await showModalBottomSheet<MusicPlatform>(
      context: context,
      useSafeArea: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                '音乐平台',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              subtitle: Text('切换后暂停播放，登录状态与音乐库分别保留'),
            ),
            for (final platform in MusicPlatform.values)
              ListTile(
                key: ValueKey('choose-platform-${platform.name}'),
                autofocus: platform == current,
                leading: Icon(switch (platform) {
                  MusicPlatform.qq => Icons.music_note_rounded,
                  MusicPlatform.soda => Icons.local_drink_rounded,
                  MusicPlatform.netease => Icons.album_outlined,
                }),
                title: Text(platform.label),
                trailing: platform == current
                    ? Icon(
                        Icons.check_circle_rounded,
                        color: context.musicColors.accent,
                      )
                    : null,
                onTap: () => Navigator.pop(context, platform),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == current || !mounted) return;
    setState(() => _switching = true);
    try {
      await controller.select(selected);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final platform = ref.watch(currentPlatformProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Material(
        color: context.musicColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: ListTile(
          key: const ValueKey('music-platform-switch'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          leading: Icon(
            Icons.swap_horiz_rounded,
            color: context.musicColors.accent,
          ),
          title: const Text('音乐平台'),
          subtitle: Text(platform.label),
          trailing: _switching
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right),
          onTap: _switching ? null : _choose,
        ),
      ),
    );
  }
}
