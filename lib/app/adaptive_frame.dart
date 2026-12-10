import '../core/models/music_platform.dart';

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/music_widgets.dart';
import '../core/widgets/desktop_volume_button.dart';
import '../core/widgets/playback_mode_button.dart';
import '../core/widgets/tv_focusable.dart';
import '../features/now_playing/quality_sheet.dart';
import '../features/now_playing/seek_bar.dart';
import 'providers.dart';
import 'theme.dart';
import 'tv_mode_controller.dart';
import 'tv_popup_focus.dart';

const wideLayoutBreakpoint = 800.0;

class MusicScrollBehavior extends MaterialScrollBehavior {
  const MusicScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// Keeps readable widths without replacing the page when a window is resized.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child, this.maxWidth = 1280});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class AdaptiveFrame extends ConsumerStatefulWidget {
  const AdaptiveFrame({super.key, required this.location, required this.child});
  final String location;
  final Widget child;
  @override
  ConsumerState<AdaptiveFrame> createState() => _AdaptiveFrameState();
}

class _AdaptiveFrameState extends ConsumerState<AdaptiveFrame> {
  int _branch = 0;
  final _focus = FocusNode(debugLabel: 'music-shortcuts');
  final _sidebarScope = FocusScopeNode(debugLabel: 'tv-sidebar-scope');
  final _contentScope = FocusScopeNode(debugLabel: 'tv-content-scope');
  final _transportScope = FocusScopeNode(debugLabel: 'tv-transport-scope');
  late final List<FocusNode> _sidebarTabNodes = List.generate(
    _paths.length,
    (i) => FocusNode(debugLabel: 'tv-sidebar-tab-$i'),
  );
  static const _paths = ['/', '/search', '/radio', '/library'];

  bool get _hasTransport => widget.location != '/player';

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_earlyKey);
    _sidebarScope.addListener(_onScopeFocusChanged);
    _transportScope.addListener(_onScopeFocusChanged);
  }

  void _onScopeFocusChanged() {
    if (mounted) setState(() {});
  }

  KeyEventResult _earlyKey(KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    final tvMode = ref.read(isTvModeProvider);
    final wide =
        tvMode || MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    return wide ? _key(event, tvMode: tvMode) : KeyEventResult.ignored;
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_earlyKey);
    _sidebarScope.removeListener(_onScopeFocusChanged);
    _transportScope.removeListener(_onScopeFocusChanged);
    _focus.dispose();
    _sidebarScope.dispose();
    _contentScope.dispose();
    _transportScope.dispose();
    for (final node in _sidebarTabNodes) {
      node.dispose();
    }
    super.dispose();
  }

  bool _focusSidebar() {
    final target = _sidebarTabNodes[_branch];
    if (target.canRequestFocus && target.context != null) {
      target.requestFocus();
      return true;
    }
    _sidebarScope.requestFocus();
    if (_sidebarScope.focusedChild == null) {
      _sidebarScope.nextFocus();
    }
    return true;
  }

  bool _focusContent() {
    _contentScope.requestFocus();
    if (_contentScope.focusedChild == null) {
      _contentScope.nextFocus();
    }
    return true;
  }

  bool _focusTransport() {
    if (!_hasTransport) return false;
    _transportScope.requestFocus();
    if (_transportScope.focusedChild == null) {
      _transportScope.nextFocus();
    }
    return true;
  }

  KeyEventResult _handleTvDirection(LogicalKeyboardKey key) {
    final primary = FocusManager.instance.primaryFocus;
    final primaryContext = primary?.context;
    final onSlider =
        primaryContext?.widget is Slider ||
        primaryContext?.findAncestorWidgetOfExactType<Slider>() != null;

    final inSidebar = _sidebarScope.hasFocus;
    final inContent = _contentScope.hasFocus;
    final inTransport = _transportScope.hasFocus;

    // 焦点未落在任一区域时，按方向键先聚焦到内容区或侧栏。
    if (!inSidebar && !inContent && !inTransport) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _focusSidebar();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown && _hasTransport) {
        _focusContent();
        return KeyEventResult.handled;
      }
      _focusContent();
      return KeyEventResult.handled;
    }

    if (inSidebar) {
      if (key == LogicalKeyboardKey.arrowRight) {
        _focusContent();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        final moved =
            primary?.focusInDirection(TraversalDirection.down) ?? false;
        if (!moved && _hasTransport) {
          _focusTransport();
          return KeyEventResult.handled;
        }
        return moved ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        final moved = primary?.focusInDirection(TraversalDirection.up) ?? false;
        return moved ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }

    if (inContent) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (onSlider) return KeyEventResult.ignored;
        final moved =
            primary?.focusInDirection(TraversalDirection.left) ?? false;
        if (!moved) {
          _focusSidebar();
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        final moved =
            primary?.focusInDirection(TraversalDirection.down) ?? false;
        if (!moved && _hasTransport) {
          _focusTransport();
          return KeyEventResult.handled;
        }
        return moved ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }

    if (inTransport) {
      if (key == LogicalKeyboardKey.arrowUp) {
        final moved = primary?.focusInDirection(TraversalDirection.up) ?? false;
        if (!moved) {
          _focusContent();
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (onSlider) return KeyEventResult.ignored;
        final moved =
            primary?.focusInDirection(TraversalDirection.left) ?? false;
        if (!moved) {
          _focusSidebar();
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _key(KeyEvent event, {required bool tvMode}) {
    if (event is! KeyDownEvent ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (ref.read(tvPopupFocusProvider).hasActivePopup ||
        focusContext?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focusContext?.widget is EditableText ||
        ModalRoute.of(focusContext ?? context) is PopupRoute) {
      return KeyEventResult.ignored;
    }
    final player = ref.read(playerProvider);
    final key = event.logicalKey;
    // 硬件媒体键在 TV 与桌面端统一响应。
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      unawaited(player.toggle());
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      if (!player.state.playing) unawaited(player.toggle());
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaPause) {
      if (player.state.playing) unawaited(player.toggle());
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(player.next());
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(player.previous());
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaFastForward) {
      unawaited(
        player.seek(player.state.position + const Duration(seconds: 10)),
      );
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaRewind) {
      unawaited(
        player.seek(player.state.position - const Duration(seconds: 10)),
      );
      return KeyEventResult.handled;
    }
    // TV 模式下支持三区方向键边界逃逸，以及返回键一键回侧栏。
    if (tvMode) {
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        return _handleTvDirection(key);
      }
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack) {
        if (context.canPop()) {
          context.pop();
          return KeyEventResult.handled;
        }
        if (!_sidebarScope.hasFocus) {
          _focusSidebar();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
    final modified =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!modified && key == LogicalKeyboardKey.space) {
      unawaited(player.toggle());
    } else if (modified && key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.next());
    } else if (modified && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.previous());
    } else if (!modified && key == LogicalKeyboardKey.arrowRight) {
      unawaited(
        player.seek(player.state.position + const Duration(seconds: 5)),
      );
    } else if (!modified && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(
        player.seek(player.state.position - const Duration(seconds: 5)),
      );
    } else if (key == LogicalKeyboardKey.escape && context.canPop()) {
      context.pop();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final index = _paths.indexOf(widget.location);
    if (index >= 0) _branch = index;
    final tvMode = ref.watch(isTvModeProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = tvMode || width >= wideLayoutBreakpoint;
    final extendedRail = width >= 1200 || (tvMode && width >= 920);
    // Keep the navigator in the same slot across breakpoints to retain its state.
    final interceptTvBack =
        tvMode && !context.canPop() && !_sidebarScope.hasFocus;
    return PopScope(
      canPop: !interceptTvBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && interceptTvBack) {
          _focusSidebar();
        }
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Scaffold(
          body: Padding(
            // TV 模式预留少量过扫描安全边距，避免老旧电视裁剪边缘控件。
            padding: tvMode
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                : EdgeInsets.zero,
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (wide)
                        FocusScope(
                          node: _sidebarScope,
                          child: tvMode
                              ? _buildTvSidebar(context, extendedRail)
                              : Material(
                                  key: const ValueKey('desktop-sidebar'),
                                  color: context.musicColors.surface,
                                  child: SafeArea(
                                    child: LayoutBuilder(
                                      builder: (context, constraints) => SingleChildScrollView(
                                        child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                            minHeight: constraints.maxHeight,
                                          ),
                                          child: IntrinsicHeight(
                                            child: NavigationRail(
                                              extended: extendedRail,
                                              minExtendedWidth: 208,
                                              backgroundColor:
                                                  Colors.transparent,
                                              selectedIndex: _branch,
                                              labelType: extendedRail
                                                  ? null
                                                  : NavigationRailLabelType.all,
                                              leading: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 20,
                                                    ),
                                                child: extendedRail
                                                    ? Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Image.asset(
                                                            'assets/branding/mark.png',
                                                            width: 38,
                                                            height: 38,
                                                          ),
                                                          const SizedBox(
                                                            width: 10,
                                                          ),
                                                          const Text(
                                                            'FutureMusic',
                                                            style: TextStyle(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              fontSize: 18,
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                    : Image.asset(
                                                        'assets/branding/mark.png',
                                                        width: 40,
                                                        height: 40,
                                                      ),
                                              ),
                                              onDestinationSelected: (i) {
                                                setState(() => _branch = i);
                                                context.go(_paths[i]);
                                              },
                                              destinations: [
                                                const NavigationRailDestination(
                                                  icon: Icon(
                                                    Icons.explore_outlined,
                                                  ),
                                                  selectedIcon: Icon(
                                                    Icons.explore_rounded,
                                                  ),
                                                  label: Text('发现'),
                                                ),
                                                const NavigationRailDestination(
                                                  icon: Icon(Icons.search),
                                                  label: Text('搜索'),
                                                ),
                                                NavigationRailDestination(
                                                  icon: const Icon(
                                                    Icons.sensors_rounded,
                                                  ),
                                                  label: Text(
                                                    ref
                                                        .watch(
                                                          currentPlatformProvider,
                                                        )
                                                        .radioLabel,
                                                  ),
                                                ),
                                                const NavigationRailDestination(
                                                  icon: Icon(
                                                    Icons
                                                        .library_music_outlined,
                                                  ),
                                                  selectedIcon: Icon(
                                                    Icons.library_music_rounded,
                                                  ),
                                                  label: Text('我的'),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      Expanded(
                        key: const ValueKey('adaptive-page-slot'),
                        child: FocusScope(
                          node: _contentScope,
                          child: AuroraBackground(
                            child: ContentWidth(child: widget.child),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (wide && _hasTransport)
                  FocusScope(
                    node: _transportScope,
                    child: DesktopTransport(
                      highlighted: tvMode && _transportScope.hasFocus,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTvSidebar(BuildContext context, bool extended) {
    final colors = context.musicColors;
    final radioLabel = ref.watch(currentPlatformProvider).radioLabel;
    final items = [
      (Icons.explore_outlined, Icons.explore_rounded, '发现'),
      (Icons.search_rounded, Icons.search_rounded, '搜索'),
      (Icons.sensors_rounded, Icons.sensors_rounded, radioLabel),
      (Icons.library_music_outlined, Icons.library_music_rounded, '我的'),
    ];
    return Material(
      key: const ValueKey('desktop-sidebar'),
      color: colors.surface,
      child: Container(
        width: extended ? 204 : 96,
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(
              color: _sidebarScope.hasFocus
                  ? colors.accent
                  : colors.outline.withValues(alpha: 0.35),
              width: _sidebarScope.hasFocus ? 2 : 1,
            ),
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: extended
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Image.asset(
                              'assets/branding/mark.png',
                              width: 34,
                              height: 34,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'FutureMusic',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    'TV 遥控模式',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Image.asset(
                              'assets/branding/mark.png',
                              width: 36,
                              height: 36,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'TV',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: colors.accent,
                              ),
                            ),
                          ],
                        ),
                ),
                for (var i = 0; i < items.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TvFocusable(
                      key: ValueKey('tv-nav-$i'),
                      focusNode: _sidebarTabNodes[i],
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        setState(() => _branch = i);
                        context.go(_paths[i]);
                      },
                      child: Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: extended ? 14 : 6,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: _branch == i
                              ? colors.glow.withValues(alpha: 0.9)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: extended
                            ? Row(
                                children: [
                                  Icon(
                                    _branch == i ? items[i].$2 : items[i].$1,
                                    color: _branch == i
                                        ? colors.accent
                                        : colors.muted,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      items[i].$3,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: _branch == i
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: _branch == i
                                            ? colors.accent
                                            : colors.text,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _branch == i ? items[i].$2 : items[i].$1,
                                    color: _branch == i
                                        ? colors.accent
                                        : colors.muted,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    items[i].$3,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: _branch == i
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: _branch == i
                                          ? colors.accent
                                          : colors.text,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DesktopTransport extends ConsumerWidget {
  const DesktopTransport({super.key, this.highlighted = false});
  final bool highlighted;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider);
    final state = ref.watch(playbackProvider).value ?? player.state;
    final song = state.song;
    final colors = context.musicColors;
    return Material(
      key: const ValueKey('desktop-transport'),
      color: colors.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: highlighted
                  ? colors.accent
                  : colors.outline.withValues(alpha: 0.35),
              width: highlighted ? 2 : 1,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 108,
            child: Row(
              children: [
                SizedBox(
                  width: MediaQuery.sizeOf(context).width >= 1200 ? 280 : 220,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    child: TvFocusable(
                      key: const ValueKey('transport-open-player'),
                      borderRadius: BorderRadius.circular(14),
                      onTap: song == null
                          ? null
                          : () => context.push('/player'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Cover(song?.artwork, size: 48),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    song?.name ?? '选择一首音乐',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    state.error ??
                                        (song == null
                                            ? '开始聆听'
                                            : '${platformForId(song.id).label} · ${song.artist}'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: '上一首',
                            onPressed: song == null ? null : player.previous,
                            icon: const Icon(Icons.skip_previous_rounded),
                          ),
                          const SizedBox(width: 12),
                          IconButton.filled(
                            tooltip: state.playing ? '暂停' : '播放',
                            onPressed: song == null || state.loading
                                ? null
                                : player.toggle,
                            icon: state.loading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    state.playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                          ),
                          const SizedBox(width: 12),
                          IconButton(
                            tooltip: '下一首',
                            onPressed: song == null ? null : player.next,
                            icon: const Icon(Icons.skip_next_rounded),
                          ),
                        ],
                      ),
                      SizedBox(
                        height: 40,
                        child: PlaybackSeekBar(state, onSeek: player.seek),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (MediaQuery.sizeOf(context).width >= 1000)
                  const QualityButton(),
                const PlaybackModeButton(),
                if (isDesktopPlatform(context)) const DesktopVolumeButton(),
                IconButton(
                  tooltip: '播放队列',
                  onPressed: () => showQueue(context),
                  icon: const Icon(Icons.queue_music_rounded),
                ),
                const SizedBox(width: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
