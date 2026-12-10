import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/theme_preferences.dart';

export '../core/storage/theme_preferences.dart' show ThemeChoice;

final themeStoreProvider = Provider<ThemePreferenceStore?>((ref) => null);
final themeChoiceProvider = NotifierProvider<ThemeController, ThemeChoice>(
  ThemeController.new,
);

extension ThemeChoiceDescription on ThemeChoice {
  String get label => switch (this) {
    ThemeChoice.system => '跟随系统',
    ThemeChoice.light => '浅色',
    ThemeChoice.dark => '深色',
  };
  ThemeMode get mode => switch (this) {
    ThemeChoice.system => ThemeMode.system,
    ThemeChoice.light => ThemeMode.light,
    ThemeChoice.dark => ThemeMode.dark,
  };
  IconData get icon => switch (this) {
    ThemeChoice.system => Icons.brightness_auto_rounded,
    ThemeChoice.light => Icons.light_mode_rounded,
    ThemeChoice.dark => Icons.dark_mode_rounded,
  };
}

class ThemeController extends Notifier<ThemeChoice> {
  Future<void> _tail = Future.value();
  late ThemeChoice _confirmed;
  int _revision = 0;
  @override
  ThemeChoice build() {
    ref.onDispose(() => _revision++);
    return _confirmed =
        ref.watch(themeStoreProvider)?.theme ?? ThemeChoice.dark;
  }

  Future<void> select(ThemeChoice choice) async {
    if (choice == state) return;
    final revision = ++_revision;
    final store = ref.read(themeStoreProvider);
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
