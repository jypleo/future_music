import 'dart:convert';

import 'audio_quality.dart';
import 'music.dart';

class SourceScript {
  SourceScript(this.script) {
    if (utf8.encode(script).length > maxBytes || script.contains('\u0000')) {
      throw const MusicFailure('音源脚本过大或格式无效');
    }
    final header = RegExp(r'^\s*/\*[\s\S]*?\*/').firstMatch(script)?.group(0);
    if (header == null) throw const MusicFailure('请选择带 LX 音源信息的 JS 文件');
    String field(String key) =>
        RegExp(
          r'^\s*\*\s*@' + key + r'\s+([^\r\n]+)',
          multiLine: true,
        ).firstMatch(header)?.group(1)?.trim() ??
        '';
    name = field('name');
    version = field('version');
    author = field('author');
    if (name.isEmpty ||
        name.length > 100 ||
        version.length > 100 ||
        author.length > 200) {
      throw const MusicFailure('音源脚本信息无效');
    }
  }
  static const maxBytes = 2 * 1024 * 1024;
  final String script;
  late final String name, version, author;
}

class MusicSourceEntry {
  const MusicSourceEntry({
    required this.id,
    required this.name,
    required this.script,
  });
  final String id, name;
  final SourceScript script;
}

class SourceTrack {
  const SourceTrack({required this.id, this.mid, this.mediaMid});
  final String id;
  final String? mid, mediaMid;
  Map<String, Object?> lxInfo(Song song, String source) => {
    'id': int.tryParse(id) ?? id,
    'songId': int.tryParse(id) ?? id,
    'songmid': mid ?? id,
    if (mediaMid != null) 'strMediaMid': mediaMid,
    'name': song.name,
    'singer': song.artist,
    'albumName': song.album,
    'source': source,
    'types': <Object?>[],
    '_types': <String, Object?>{},
    'typeUrl': <String, Object?>{},
  };
}

abstract interface class SourceTrackRepository {
  Future<SourceTrack> sourceTrack(String songId);
}

class SourceCapabilities {
  SourceCapabilities(Map<String, dynamic> sources) {
    for (final key in ['wy', 'tx', 'qs', 'soda']) {
      final item = sources[key];
      if (item is! Map ||
          item['type'] != 'music' ||
          item['actions'] is! List ||
          !(item['actions'] as List).contains('musicUrl')) {
        continue;
      }
      final raw = item['qualitys'];
      if (raw is List) {
        final values = raw
            .whereType<String>()
            .where((v) => supported.contains(v))
            .toSet();
        if (values.isNotEmpty) {
          final normalized = key == 'soda' ? 'qs' : key;
          qualities.putIfAbsent(normalized, () => <String>{}).addAll(values);
        }
      }
    }
    if (qualities.isEmpty) {
      throw const MusicFailure('此脚本未提供网易云、QQ 或汽水音乐播放音源');
    }
  }
  static const supported = {
    '128k',
    '192k',
    '256k',
    '320k',
    'flac',
    'flac24bit',
    'hires',
  };
  final qualities = <String, Set<String>>{};

  String quality(String source, AudioQuality quality) {
    final available = qualities[source];
    final candidates = switch (quality) {
      AudioQuality.standard => ['128k'],
      AudioQuality.higher => ['192k', '256k'],
      AudioQuality.exhigh => ['320k'],
      AudioQuality.lossless => ['flac'],
      AudioQuality.hires => ['flac24bit', 'hires'],
      _ => <String>[],
    };
    for (final type in candidates) {
      if (available?.contains(type) == true) return type;
    }
    throw MusicFailure(
      available == null ? '当前脚本不支持此音乐平台' : '当前脚本未提供${quality.label}音质',
    );
  }
}

abstract interface class MusicSourceRuntime {
  SourceCapabilities get capabilities;
  Future<Uri> musicUrl(
    String source,
    String type,
    Map<String, Object?> musicInfo,
  );
  Future<void> dispose();
}
