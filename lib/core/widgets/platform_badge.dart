import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../models/music_platform.dart';

class PlatformBadge extends StatelessWidget {
  const PlatformBadge(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final platform = platformForId(id);
    final color = switch (platform) {
      MusicPlatform.qq => const Color(0xff22a976),
      MusicPlatform.soda => const Color(0xff00c4a7),
      MusicPlatform.netease => context.musicColors.rose,
    };
    return Semantics(
      label: '音乐平台：${platform.label}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          border: Border.all(color: color.withValues(alpha: .25)),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          platform.label,
          style: TextStyle(
            color: color,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
