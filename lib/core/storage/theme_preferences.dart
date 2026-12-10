import 'package:shared_preferences/shared_preferences.dart';

enum ThemeChoice { system, light, dark }

abstract interface class ThemePreferenceStore {
  ThemeChoice get theme;
  Future<void> save(ThemeChoice choice);
}

class ThemePreferences implements ThemePreferenceStore {
  ThemePreferences(this.preferences);
  final SharedPreferences preferences;
  static const _key = 'appearance.theme';

  @override
  ThemeChoice get theme =>
      ThemeChoice.values
          .where((choice) => choice.name == preferences.get(_key))
          .firstOrNull ??
      ThemeChoice.dark;

  @override
  Future<void> save(ThemeChoice choice) async {
    if (!await preferences.setString(_key, choice.name)) {
      throw StateError('Could not save theme preference');
    }
  }
}
