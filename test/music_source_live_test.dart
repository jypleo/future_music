import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/music_source_controller.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/network/qq_repository.dart';
import 'package:mygo_music_mobile/core/sources/lx_runtime.dart';

import 'playback_restore_test_support.dart';
import 'qq_test_support.dart';

class _RealHttp extends HttpOverrides {}

Future<bool> _audioHeader(Uri uri) async {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  try {
    final response = await client.get<ResponseBody>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Range': 'bytes=0-65535'},
      ),
    );
    final bytes = <int>[];
    await for (final chunk in response.data!.stream) {
      bytes.addAll(chunk);
      if (bytes.length >= 65536) break;
    }
    final ffprobe = await Process.start(
      Platform.environment['FFPROBE_BIN'] ?? 'ffprobe',
      [
        '-v',
        'error',
        '-show_entries',
        'stream=codec_name',
        '-of',
        'csv=p=0',
        'pipe:0',
      ],
    );
    final output = ffprobe.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    final errors = ffprobe.stderr.drain<void>();
    ffprobe.stdin.add(bytes);
    await ffprobe.stdin.close();
    await ffprobe.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        ffprobe.kill();
        return -1;
      },
    );
    await errors;
    final codec = String.fromCharCodes(await output);
    return codec.contains('flac') ||
        codec.contains('mp3') ||
        codec.contains('aac');
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

void main() {
  for (final platform in ['wy', 'tx']) {
    // Opt-in validation uses official search IDs, then probes third-party audio bytes without recording credentials or URLs.
    test(
      'LIVE supplied source resolves $platform audio',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final controller = MusicSourceController(
            store: MemoryPlaybackStore(),
            script: SourceScript(
              await File(
                'assets/music_sources/lx-music-source-paid-1794297286273.js',
              ).readAsString(),
            ),
            createRuntime: LxRuntime.load,
          );
          try {
            await controller.setEnabled(true);
            final MusicRepository official = platform == 'wy'
                ? NeteaseRepository(storage: QqMemorySession())
                : QqRepository(storage: QqMemorySession());
            final result = await official.search('许巍 蓝莲花');
            expect(result.songs, isNotEmpty);
            var playable = 0;
            for (final song in result.songs.take(3)) {
              try {
                final source = await controller.resolve(
                  official,
                  song,
                  AudioQuality.lossless,
                );
                if (await _audioHeader(source.uri)) playable++;
              } catch (_) {
                try {
                  final source = await controller.resolve(
                    official,
                    song,
                    AudioQuality.standard,
                  );
                  if (await _audioHeader(source.uri)) playable++;
                } catch (_) {
                  /* A source can lack individual tracks. */
                }
              }
            }
            expect(
              playable,
              greaterThan(0),
              reason: 'Source must return readable audio for at least one official search result',
            );
            // ignore: avoid_print
            print('$platform readable audio samples=$playable');
          } finally {
            await controller.dispose();
          }
        }, _RealHttp());
      },
      skip:
          Platform.environment['LIVE_MUSIC_SOURCE'] != '1' ||
          !File('assets/music_sources/lx-music-source-paid-1794297286273.js')
              .existsSync(),
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
