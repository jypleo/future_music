import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';

class ChartsEntry extends StatelessWidget {
  const ChartsEntry({super.key});

  @override
  Widget build(BuildContext context) => Material(
    color: context.musicColors.elevated,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: const ValueKey('search-charts-entry'),
      onTap: () {
        FocusScope.of(context).unfocus();
        context.push('/charts');
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 12, 20),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              context.musicColors.isLight
                  ? context.musicColors.elevated
                  : const Color(0xFF3A436E),
              context.musicColors.violetSurface,
            ],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '排行榜',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '发现正在流行的好音乐',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.musicColors.text.withValues(alpha: .7),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ExcludeSemantics(
              child: Transform.rotate(
                angle: math.pi / 12,
                child: Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: context.musicColors.blue.withValues(alpha: .18),
                    border: Border.all(
                      color: context.musicColors.violet.withValues(alpha: .4),
                    ),
                  ),
                  child: Icon(
                    Icons.bar_chart_rounded,
                    color: context.musicColors.accent,
                    size: 40,
                  ),
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: context.musicColors.violet,
            ),
          ],
        ),
      ),
    ),
  );
}
