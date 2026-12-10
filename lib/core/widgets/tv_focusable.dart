import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/tv_mode_controller.dart';

/// 适配 Android TV 遥控器焦点的交互容器：
/// 聚焦时显示高对比度边框与柔和缩放，并自动将当前项滚动到可视区域内。
class TvFocusable extends ConsumerStatefulWidget {
  const TvFocusable({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.autofocus = false,
    this.focusNode,
  });

  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  ConsumerState<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends ConsumerState<TvFocusable> {
  bool _focused = false;

  void _handleFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused && mounted) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.35,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tvMode = ref.watch(isTvModeProvider);
    final colors = context.musicColors;
    final highlight = _focused && tvMode;
    return AnimatedScale(
      scale: highlight ? 1.03 : 1.0,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          border: Border.all(
            color: highlight
                ? colors.accent
                : (_focused
                      ? colors.accent.withValues(alpha: 0.6)
                      : Colors.transparent),
            width: highlight ? 3 : 1.5,
          ),
          boxShadow: highlight
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(alpha: 0.28),
                    blurRadius: 16,
                    spreadRadius: 1,
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: widget.borderRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            autofocus: widget.autofocus,
            focusNode: widget.focusNode,
            borderRadius: widget.borderRadius,
            onFocusChange: _handleFocusChange,
            onTap: widget.onTap,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
