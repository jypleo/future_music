import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';

void main() {
  // YRC uses absolute millisecond word times and preserves spaces, punctuation and multi-byte text.
  test(
    'YRC parses and sorts real word timings without deriving them from LRC',
    () {
      final lines = parseLyrics(
        '[00:01.00]fallback',
        yrc:
            '{"t":0,"c":[]}\n'
            '[7000,500](7000,500,0)尾声\n'
            '[1000,4000](1100,500,0)你🎵(1800,600,0) (2500,1000,0)hello (世界)',
      );
      expect(lines.map((line) => line.text), ['你🎵 hello (世界)', '尾声']);
      expect(lines.first.time, const Duration(seconds: 1));
      expect(lines.first.end, const Duration(seconds: 5));
      final word = lines.first.words.last;
      expect(word.start, const Duration(milliseconds: 2500));
      expect(word.end, const Duration(milliseconds: 3500));
      expect(word.progress(const Duration(milliseconds: 2400)), 0);
      expect(word.progress(const Duration(milliseconds: 2500)), 0);
      expect(word.progress(const Duration(milliseconds: 3000)), .5);
      expect(word.progress(const Duration(milliseconds: 3500)), 1);
      expect(word.progress(const Duration(seconds: 20)), 1);
      // Seeking backwards must remove the highlight, including across pauses between words.
      expect(word.progress(const Duration(seconds: 2)), 0);
      expect(lines.first.words.first.progress(const Duration(seconds: 2)), 1);
    },
  );

  // Missing or unusable YRC falls back to ordinary lines without invented word timestamps.
  test(
    'invalid and empty YRC fall back to LRC and zero-duration words are safe',
    () {
      for (final yrc in [
        '',
        '{}',
        '[100,500]broken',
        '[100,500](100,500,0)   ',
        '[999999999999999999999999999,500](100,500,0)broken',
        '[100,500](100,999999999999999999999999999,0)broken',
      ]) {
        final lines = parseLyrics('[00:02.00]普通歌词', yrc: yrc);
        expect(lines.single.time, const Duration(seconds: 2));
        expect(lines.single.words, isEmpty);
      }
      const instant = LyricWord(
        '字',
        Duration(seconds: 2),
        Duration(seconds: 2),
      );
      expect(instant.progress(const Duration(seconds: 1)), 0);
      expect(instant.progress(const Duration(seconds: 2)), 1);
      expect(parseLyrics('', yrc: '{}'), isEmpty);
    },
  );

  // Multiple LRC tags and negative offsets must preserve chronological ordering.
  test('parses multiple lyric timestamps and offset without losing order', () {
    final lines = parseLyrics(
      '[offset:-500]\n[00:01.20][00:02.5]hello\n[00:00.90]start',
    );
    expect(lines.map((line) => line.text), ['start', 'hello', 'hello']);
    expect(lines.first.time, const Duration(milliseconds: 400));
    expect(lines[1].time, const Duration(milliseconds: 700));
  });

  test('formats playback time with a two digit seconds field', () {
    expect(formatTime(const Duration(minutes: 3, seconds: 4)), '3:04');
    expect(formatTime(const Duration(seconds: -1)), '0:00');
  });
}
