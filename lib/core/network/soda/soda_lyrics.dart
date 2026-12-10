import '../../models/music.dart';

const _maxLyricBytes = 512 * 1024;
const _maxLyricLines = 2000;
const _maxWordsPerLine = 500;

final _enhancedLinePattern = RegExp(r'^\[(\d+),(\d+)\](.*)$');
final _enhancedWordPattern = RegExp(r'<(\d+),(\d+),(\d+)>([^<]*)');

/// 将汽水音乐歌词文本转换为项目统一的 `SongLyrics`。
///
/// 汽水增强逐字歌词格式：`[start_ms,duration_ms]<offset_ms,span_ms,flag>字词`
/// （其中 `offset_ms` 为相对行首的毫秒偏移）。
/// 转换时同时产出：
/// - `yrc`：与 `parseLyrics` 兼容的逐字格式 `[start,dur](absStart,span,0)字词`
/// - `lrc`：标准 `[mm:ss.xx]` 回退歌词。
SongLyrics parseSodaLyrics(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const SongLyrics();
  final safe = trimmed.length > _maxLyricBytes
      ? trimmed.substring(0, _maxLyricBytes)
      : trimmed;
  final lrcLines = <String>[];
  final yrcLines = <String>[];
  var hasEnhanced = false;
  var lineCount = 0;

  for (final rawLine in safe.split(RegExp(r'\r?\n'))) {
    if (lineCount >= _maxLyricLines) break;
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _enhancedLinePattern.firstMatch(line);
    if (match == null) continue;
    final startMs = int.tryParse(match.group(1)!);
    final durationMs = int.tryParse(match.group(2)!);
    final body = match.group(3) ?? '';
    if (startMs == null || durationMs == null) continue;

    final wordMatches = _enhancedWordPattern.allMatches(body).toList();
    if (wordMatches.isEmpty) {
      final text = body.trim();
      if (text.isEmpty) continue;
      hasEnhanced = true;
      lineCount++;
      lrcLines.add('${_formatLrcTime(startMs)}$text');
      yrcLines.add('[$startMs,$durationMs]($startMs,$durationMs,0)$text');
      continue;
    }

    hasEnhanced = true;
    lineCount++;
    final textBuf = StringBuffer();
    final yrcBuf = StringBuffer('[$startMs,$durationMs]');
    var wordCount = 0;
    for (final wm in wordMatches) {
      if (wordCount >= _maxWordsPerLine) break;
      final relOffset = int.tryParse(wm.group(1)!) ?? 0;
      final spanMs = int.tryParse(wm.group(2)!) ?? 0;
      final wordText = wm.group(4) ?? '';
      if (wordText.isEmpty) continue;
      final absStart = startMs + relOffset;
      textBuf.write(wordText);
      yrcBuf.write('($absStart,$spanMs,0)$wordText');
      wordCount++;
    }
    final plainLine = textBuf.toString().trim();
    if (plainLine.isEmpty) continue;
    lrcLines.add('${_formatLrcTime(startMs)}$plainLine');
    yrcLines.add(yrcBuf.toString());
  }

  if (hasEnhanced && lrcLines.isNotEmpty) {
    return SongLyrics(lrc: lrcLines.join('\n'), yrc: yrcLines.join('\n'));
  }
  return SongLyrics(lrc: safe);
}

String _formatLrcTime(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final minutes = safe ~/ 60000;
  final seconds = (safe % 60000) ~/ 1000;
  final hundredths = (safe % 1000) ~/ 10;
  return '[${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${hundredths.toString().padLeft(2, '0')}]';
}
