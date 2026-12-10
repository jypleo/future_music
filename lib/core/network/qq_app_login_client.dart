// QQ Music App login uses its own uid/sid and never borrows the current account.
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/music.dart';
import 'qq_protocol.dart';

class QqAppLoginClient {
  QqAppLoginClient(this.http, String deviceId)
    : comm = {
        'ct': 11,
        'cv': version,
        'v': version,
        'chid': '10003505',
        'tmeAppID': 'qqmusic',
        'tmeLoginType': 2,
        'qq': '0',
        'authst': '',
        'uid': '',
        'sid': '',
        'OpenUDID': deviceId,
        'OpenUDID2': deviceId,
        'udid': deviceId,
      };
  static const version = 14090008;
  final Dio http;
  final QJson comm;
  final _cancel = CancelToken();

  Future<void> initialize() async {
    final data = await call('music.getSession.session', 'GetSession', {
      'uid': '',
      'vkey': 0,
      'caller': 0,
    });
    final session = qmap(data['session']);
    final uid = qtext(session['uid']), sid = qtext(session['sid']);
    if (uid.isEmpty || sid.isEmpty) {
      throw const MusicFailure('QQ 音乐授权会话未返回，请重试');
    }
    comm.addAll({'uid': uid, 'sid': sid});
  }

  Future<QJson> call(
    String module,
    String method,
    QJson param, {
    QJson extraComm = const {},
  }) async {
    if (_cancel.isCancelled) throw const MusicFailure('授权已取消');
    try {
      final response = await http.post<dynamic>(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        data: jsonEncode({
          'comm': {...comm, ...extraComm},
          'req_0': {'module': module, 'method': method, 'param': param},
        }),
        cancelToken: _cancel,
        options: Options(
          responseType: ResponseType.plain,
          contentType: Headers.jsonContentType,
          headers: {
            'Cookie': '',
            'User-Agent': 'QQMusic $version(android 10)',
            'Referer': 'https://y.qq.com/',
            'Origin': 'https://y.qq.com',
          },
        ),
      );
      final data = qqJson(response.data);
      final req = qmap(data['req_0']);
      if (data['code'] != 0 || req['code'] != 0 || req['data'] is! Map) {
        final code = data['code'] != 0 ? data['code'] : req['code'];
        throw MusicFailure('QQ 音乐授权请求失败${code is num ? '（$code）' : ''}');
      }
      return qmap(req['data']);
    } on DioException {
      throw const MusicFailure('QQ 音乐授权网络连接失败，请重试');
    }
  }

  void cancel() => _cancel.cancel();
}
