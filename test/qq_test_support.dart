import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:mygo_music_mobile/core/network/qq_repository.dart';
import 'package:mygo_music_mobile/core/network/qq_protocol.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';

const qqTrack = <String, dynamic>{
  'id': 42,
  'mid': 'song-mid',
  'name': 'QQ sample',
  'interval': 240,
  'file': {'media_mid': 'media-mid'},
  'album': {'mid': 'album-mid', 'name': 'Album'},
  'singer': [
    {'mid': 'singer-mid', 'name': 'Singer'},
  ],
};

class QqMemorySession implements SessionStore {
  QqMemorySession({bool signedIn = false, Map<String, dynamic>? initial})
    : value = initial != null
          ? jsonEncode(initial)
          : signedIn
          ? jsonEncode({
              'uin': '12345',
              'musickey': 'synthetic-test-key',
              'loginType': 2,
            })
          : null;
  String? value;
  int writes = 0;
  Future<void> Function()? beforeWrite;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    await beforeWrite?.call();
    value = next;
    writes++;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class QqHttpFake implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  late FutureOr<ResponseBody> Function(RequestOptions) respond;
  static QJson body(RequestOptions r) => qmap(jsonDecode(r.data as String));
  static QJson request(RequestOptions r) =>
      body(r).values
          .whereType<QJson>()
          .firstWhere((v) => v.containsKey('module'));
  static ResponseBody result(RequestOptions r, QJson data, {int code = 0}) {
    final key = body(r).keys.firstWhere((k) => k != 'comm');
    return json({
      'code': 0,
      key: {'code': code, 'data': data},
    });
  }

  static ResponseBody json(QJson value) => ResponseBody.fromString(
    jsonEncode(value),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    return await respond(options);
  }

  @override
  void close({bool force = false}) {}
  QqRepository repository({
    QqMemorySession? store,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  }) => QqRepository(
    client: Dio()..httpClientAdapter = this,
    storage: store ?? QqMemorySession(),
    retryDelay: delay ?? (_) async {},
    now: now,
  );
}
