import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tv_mode_controller.dart';

/// 全局追踪所有 Navigator 上的弹窗路由，在 TV 模式下自动将遥控器焦点移入弹窗。
class TvPopupFocusCoordinator {
  TvPopupFocusCoordinator({required this.isTvMode});

  final bool Function() isTvMode;
  final Set<PopupRoute<dynamic>> _activePopups = <PopupRoute<dynamic>>{};

  /// 当前是否存在打开的弹窗（Dialog / ModalBottomSheet / PopupMenu）。
  bool get hasActivePopup => _activePopups.isNotEmpty;

  /// 为单个 Navigator 创建观察者；同一应用的多级 Navigator 共享同一个协调器。
  NavigatorObserver createObserver() => _TvPopupNavigatorObserver(this);

  void _onPush(Route<dynamic> route) {
    if (route is! PopupRoute<dynamic>) return;
    _activePopups.add(route);
    if (!isTvMode()) return;
    _scheduleFocusInto(route);
  }

  void _onPopOrRemove(Route<dynamic> route) {
    if (route is! PopupRoute<dynamic>) return;
    _activePopups.remove(route);
  }

  void _scheduleFocusInto(PopupRoute<dynamic> route) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryFocusPopup(route);
      // 下一帧再做一次温和兜底，覆盖首帧刚完成布局的底部面板，且不产生 Timer。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_activePopups.contains(route) && isTvMode()) {
          _tryFocusPopup(route);
        }
      });
    });
  }

  void _tryFocusPopup(PopupRoute<dynamic> route) {
    if (!_activePopups.contains(route) || !route.isActive) return;
    final ctx = route.subtreeContext;
    if (ctx == null || !ctx.mounted) return;
    final scope = FocusScope.of(ctx, createDependency: false);
    final primary = FocusManager.instance.primaryFocus;
    final alreadyInsideLeaf =
        primary != null &&
        scope.hasFocus &&
        primary != scope &&
        primary is! FocusScopeNode;
    if (alreadyInsideLeaf) return;
    scope.requestFocus();
    scope.nextFocus();
  }
}

class _TvPopupNavigatorObserver extends NavigatorObserver {
  _TvPopupNavigatorObserver(this._coordinator);

  final TvPopupFocusCoordinator _coordinator;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _coordinator._onPush(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _coordinator._onPopOrRemove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _coordinator._onPopOrRemove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _coordinator._onPopOrRemove(oldRoute);
    if (newRoute != null) _coordinator._onPush(newRoute);
  }
}

final tvPopupFocusProvider = Provider<TvPopupFocusCoordinator>(
  (ref) => TvPopupFocusCoordinator(isTvMode: () => ref.read(isTvModeProvider)),
);
