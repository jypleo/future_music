import 'dart:convert';
import 'dart:developer';

import 'package:crypto/crypto.dart';

import '../core/playback/playback_coordinator.dart';
import '../core/models/audio_quality.dart';

/// Registered in debug builds only; never includes identity or media URLs.
void registerPlaybackDiagnostics(PlaybackCoordinator player) {
  registerExtension('ext.mygo.playback', (_, parameters) async {
    try {
      switch (parameters['command']) {
        case 'mode':
          final mode = switch (parameters['mode']) {
            'sequence' => RepeatMode.sequence,
            'queue' => RepeatMode.queue,
            'one' => RepeatMode.one,
            'shuffle' => RepeatMode.shuffle,
            _ => null,
          };
          if (mode == null) {
            return ServiceExtensionResponse.error(
              ServiceExtensionResponse.invalidParams,
              'Unknown playback mode',
            );
          }
          player.setRepeat(mode);
          await player.checkpoint();
        case 'previous':
          await player.previous();
        case 'quality':
          final quality = AudioQuality.fromLevel(parameters['level']);
          if (quality == null) {
            return ServiceExtensionResponse.error(
              ServiceExtensionResponse.invalidParams,
              'Unknown audio quality',
            );
          }
          await player.changeQuality(quality);
        case 'pause':
          await player.pause();
        case 'play':
          player.play();
        case 'next':
          await player.next();
        case 'select':
          final index = int.tryParse(parameters['index'] ?? '');
          if (index == null ||
              index < 0 ||
              index >= player.state.queue.length) {
            return ServiceExtensionResponse.error(
              ServiceExtensionResponse.invalidParams,
              'Invalid queue index',
            );
          }
          await player.select(index);
        case 'seek':
          final milliseconds = int.tryParse(parameters['positionMs'] ?? '');
          if (milliseconds == null || milliseconds < 0) {
            return ServiceExtensionResponse.error(
              ServiceExtensionResponse.invalidParams,
              'positionMs must be positive',
            );
          }
          await player.seek(Duration(milliseconds: milliseconds));
        case null:
          break;
        default:
          return ServiceExtensionResponse.error(
            ServiceExtensionResponse.invalidParams,
            'Unknown command',
          );
      }
      final state = player.state;
      return ServiceExtensionResponse.result(
        jsonEncode({
          'playing': state.playing,
          'loading': state.loading,
          'positionMs': state.position.inMilliseconds,
          'durationMs': state.duration?.inMilliseconds,
          'queueLength': state.queue.length,
          'index': state.index,
          'mode': state.repeat.name,
          'completed': state.completed,
          'shuffleHistoryCursor': state.shuffle?.cursor,
          'shuffleHistoryLength': state.shuffle?.history.length,
          'shuffleRemaining': state.shuffle?.remaining.length,
          'shuffleStateHash': state.shuffle == null
              ? null
              : sha256
                    .convert(
                      utf8.encode(
                        jsonEncode([
                          state.shuffle!.history,
                          state.shuffle!.cursor,
                          state.shuffle!.remaining,
                        ]),
                      ),
                    )
                    .toString(),
          'hasError': state.error != null,
          'error': state.error,
          'quality': state.quality,
          'preferredQuality': state.preferredQuality.level,
          'requestedQuality': state.requestedQuality.level,
          'pendingQuality': state.pendingQuality?.level,
          'qualityError': state.qualityError,
        }),
      );
    } catch (_) {
      return ServiceExtensionResponse.error(
        ServiceExtensionResponse.extensionError,
        'Playback command failed',
      );
    }
  });
}
