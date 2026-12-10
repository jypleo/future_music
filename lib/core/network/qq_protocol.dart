// QQ protocol mapping adapted from kanade (GPL-3.0-only).
// zzc signing follows qmweb-sign (MIT); see mobile/THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/music.dart';

typedef QJson = Map<String, dynamic>;
QJson qmap(dynamic value) => value is Map<String, dynamic> ? value : {};
List<QJson> qrows(dynamic value) =>
    value is List ? value.map(qmap).where((v) => v.isNotEmpty).toList() : [];
String qtext(dynamic value) => value is String || value is num ? '$value' : '';
int qnum(dynamic value) => int.tryParse(qtext(value)) ?? 0;
String qfirst(QJson row, List<String> keys) => keys
    .map((k) => qtext(row[k]))
    .firstWhere((v) => v.isNotEmpty, orElse: () => '');
Uri? quri(dynamic value) {
  final uri = Uri.tryParse(qtext(value));
  return uri != null &&
          uri.hasAuthority &&
          ['https', 'http'].contains(uri.scheme)
      ? uri.replace(scheme: 'https')
      : null;
}

String qqId(dynamic value) {
  final raw = qtext(value);
  return RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(raw)
      ? 'qq:$raw'
      : 'qq:encoded-${base64Url.encode(utf8.encode(raw)).replaceAll('=', '')}';
}

String qqRaw(String id) {
  if (!RegExp(r'^qq:[A-Za-z0-9_-]+$').hasMatch(id)) {
    throw const MusicFailure('QQ 音乐资源标识无效，请刷新重试');
  }
  final raw = id.substring(3);
  if (raw.startsWith('encoded-')) {
    try {
      return utf8.decode(
        base64Url.decode(base64Url.normalize(raw.substring(8))),
      );
    } on FormatException {
      throw const MusicFailure('QQ 音乐资源标识无效');
    }
  }
  return raw;
}

Uri qqAlbumCover(String mid) =>
    Uri.https('y.gtimg.cn', '/music/photo_new/T002R300x300M000$mid.jpg');
Uri qqSingerCover(String mid) =>
    Uri.https('y.gtimg.cn', '/music/photo_new/T001R300x300M000$mid.jpg');

String qqSign(String body) {
  final digest = sha1.convert(utf8.encode(body));
  final hex = digest.toString().toUpperCase();
  final p1 = [
    23,
    14,
    6,
    36,
    16,
    40,
    7,
    19,
  ].where((i) => i < hex.length).map((i) => hex[i]).join();
  final p2 = [16, 1, 32, 12, 19, 27, 8, 5].map((i) => hex[i]).join();
  const scramble = [
    89,
    39,
    179,
    150,
    218,
    82,
    58,
    252,
    177,
    52,
    186,
    123,
    120,
    64,
    242,
    133,
    143,
    161,
    121,
    179,
  ];
  final p3 = base64Encode(
    List.generate(20, (i) => digest.bytes[i] ^ scramble[i]),
  ).replaceAll(RegExp(r'[/\\+=]'), '');
  return 'zzc$p1$p3$p2'.toLowerCase();
}

int qqHash33(String value, {int seed = 5381}) {
  var hash = seed;
  for (final rune in value.runes) {
    hash = (hash * 33 + rune) & 0x7fffffff;
  }
  return hash;
}

QJson qqJson(dynamic response) {
  if (response is QJson) return response;
  if (response is! String) throw const MusicFailure('QQ 音乐返回格式异常');
  var text = response.trim();
  if (!text.startsWith('{')) {
    final begin = text.indexOf('('), end = text.lastIndexOf(')');
    if (begin < 0 || end <= begin) throw const MusicFailure('QQ 音乐返回格式异常');
    text = text.substring(begin + 1, end);
  }
  try {
    return qmap(jsonDecode(text));
  } on FormatException {
    throw const MusicFailure('QQ 音乐返回格式异常');
  }
}

/// Numeric IDs remain stable across search, likes, comments and restored queues.
/// MID/media_mid are re-resolved through track info when playback needs them.
Song? decodeQqSong(QJson row) {
  final raw = row['songInfo'] is QJson
      ? qmap(row['songInfo'])
      : row['data'] is QJson && row['mid'] == null
      ? qmap(row['data'])
      : row;
  final mid = qfirst(raw, ['mid', 'songmid']);
  final id = qfirst(raw, ['id', 'songid']);
  if (mid.isEmpty || qnum(id) <= 0) return null;
  final singers = qrows(raw['singer']);
  final album = qmap(raw['album']);
  final albumMid = qfirst(album, ['mid']).isNotEmpty
      ? qtext(album['mid'])
      : qtext(raw['albummid']);
  return Song(
    id: qqId(id),
    name: qfirst(raw, ['name', 'title', 'songname']),
    artist: singers.map((s) => qtext(s['name'])).join(' / '),
    artists: [
      for (final singer in singers)
        if (qtext(singer['mid']).isNotEmpty)
          ArtistRef(qqId(singer['mid']), qtext(singer['name'])),
    ],
    album: qfirst(album, ['name', 'title']).isNotEmpty
        ? qfirst(album, ['name', 'title'])
        : qtext(raw['albumname']),
    albumId: albumMid.isEmpty ? '' : qqId(albumMid),
    artwork: albumMid.isNotEmpty
        ? qqAlbumCover(albumMid)
        : singers.isNotEmpty
        ? qqSingerCover(qtext(singers.first['mid']))
        : null,
    duration: qnum(raw['interval']) > 0
        ? Duration(seconds: qnum(raw['interval']))
        : null,
  );
}
