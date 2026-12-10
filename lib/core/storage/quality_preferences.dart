import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_quality.dart';

class QualityPreferences {
  QualityPreferences(
    this.preferences, {
    this.key = 'playback.preferredQuality',
  });
  final SharedPreferences preferences;
  final String key;

  AudioQuality get quality =>
      AudioQuality.fromLevel(preferences.getString(key)) ?? AudioQuality.exhigh;

  Future<void> save(AudioQuality quality) async {
    if (!await preferences.setString(key, quality.level)) {
      throw StateError('Could not save playback preference');
    }
  }
}
