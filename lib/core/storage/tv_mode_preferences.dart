import 'package:shared_preferences/shared_preferences.dart';

/// 客户端 TV 模式选项。
enum TvModeChoice { auto, enabled, disabled }

abstract interface class TvModePreferenceStore {
  TvModeChoice get choice;
  Future<void> save(TvModeChoice choice);
}

class TvModePreferences implements TvModePreferenceStore {
  TvModePreferences(this.preferences);
  final SharedPreferences preferences;
  static const _key = 'client.tvMode';

  @override
  TvModeChoice get choice =>
      TvModeChoice.values
          .where((item) => item.name == preferences.get(_key))
          .firstOrNull ??
      TvModeChoice.auto;

  @override
  Future<void> save(TvModeChoice choice) async {
    if (!await preferences.setString(_key, choice.name)) {
      throw StateError('无法保存客户端模式设置');
    }
  }
}
