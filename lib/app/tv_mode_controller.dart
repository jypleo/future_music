import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/tv_mode_preferences.dart';

export '../core/storage/tv_mode_preferences.dart' show TvModeChoice;

const _tvChannel = MethodChannel('futuremusic/tv_mode');

/// 检测当前设备是否为 Android TV。
Future<bool> detectAndroidTv() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    return await _tvChannel.invokeMethod<bool>('isAndroidTv') ?? false;
  } catch (_) {
    return false;
  }
}

final tvDeviceDetectedProvider = Provider<bool>((ref) => false);

final tvModeStoreProvider = Provider<TvModePreferenceStore?>((ref) => null);

final tvModeChoiceProvider = NotifierProvider<TvModeController, TvModeChoice>(
  TvModeController.new,
);

/// 当前是否处于 Android TV 遥控器模式。
final isTvModeProvider = Provider<bool>((ref) {
  final choice = ref.watch(tvModeChoiceProvider);
  return switch (choice) {
    TvModeChoice.enabled => true,
    TvModeChoice.disabled => false,
    TvModeChoice.auto => ref.watch(tvDeviceDetectedProvider),
  };
});

extension TvModeChoiceDescription on TvModeChoice {
  String get label => switch (this) {
    TvModeChoice.auto => '自动识别',
    TvModeChoice.enabled => '电视模式（遥控器）',
    TvModeChoice.disabled => '标准模式',
  };

  String get subtitle => switch (this) {
    TvModeChoice.auto => '在 Android TV 上自动启用遥控器焦点导航与大屏布局',
    TvModeChoice.enabled => '强制启用侧栏大屏、高对比度焦点高亮与遥控器按键适配',
    TvModeChoice.disabled => '使用常规触控与桌面布局',
  };

  IconData get icon => switch (this) {
    TvModeChoice.auto => Icons.auto_awesome_rounded,
    TvModeChoice.enabled => Icons.tv_rounded,
    TvModeChoice.disabled => Icons.smartphone_rounded,
  };
}

class TvModeController extends Notifier<TvModeChoice> {
  Future<void> _tail = Future.value();
  late TvModeChoice _confirmed;
  int _revision = 0;

  @override
  TvModeChoice build() {
    ref.onDispose(() => _revision++);
    return _confirmed =
        ref.watch(tvModeStoreProvider)?.choice ?? TvModeChoice.auto;
  }

  Future<void> select(TvModeChoice choice) async {
    if (choice == state) return;
    final revision = ++_revision;
    final store = ref.read(tvModeStoreProvider);
    state = choice;
    final write = _tail.then((_) async {
      await store?.save(choice);
      if (ref.mounted) _confirmed = choice;
    });
    _tail = write.catchError((Object _) {});
    try {
      await write;
    } catch (_) {
      if (ref.mounted && revision == _revision) state = _confirmed;
      rethrow;
    }
  }
}
