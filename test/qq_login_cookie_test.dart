import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/network/qq_protocol.dart';

import 'qq_test_support.dart';

void main() {
  // Deleting a parent-domain cookie must not erase the graph-domain ticket used to finish QQ authorization.
  test('QQ OAuth preserves graph cookies when parent cookies are deleted', () async {
    final store = QqMemorySession();
    final http = QqHttpFake()
      ..respond = (r) {
        if (r.uri.path.endsWith('ptqrshow')) {
          return ResponseBody.fromBytes(
            [137, 80, 78, 71],
            200,
            headers: {
              'set-cookie': ['qrsig=synthetic; Path=/'],
            },
          );
        }
        if (r.uri.path.endsWith('ptqrlogin')) {
          return ResponseBody.fromString(
            "ptuiCB('0','0','https://ssl.ptlogin2.qq.com/check_sig?uin=12345&ptsigx=fake','0','ok','nick')",
            200,
          );
        }
        if (r.uri.path.endsWith('check_sig')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'set-cookie': [
                'p_uin=o12345; Domain=graph.qq.com; Path=/',
                'p_skey=synthetic-graph-ticket; Domain=graph.qq.com; Path=/',
                'pt4_token=synthetic-graph-token; Domain=graph.qq.com; Path=/',
                'p_uin=; Domain=qq.com; Path=/; Max-Age=0',
                'p_skey=; Domain=qq.com; Path=/; Max-Age=0',
                'pt4_token=; Domain=qq.com; Path=/; Max-Age=0',
                'wrong_domain=synthetic; Domain=music.qq.com; Path=/',
                'wrong_path=synthetic; Domain=graph.qq.com; Path=/elsewhere',
                'host_only=synthetic; Path=/',
              ],
            },
          );
        }
        if (r.uri.path.endsWith('authorize')) {
          final cookies = '${r.headers['Cookie']}';
          final form = r.data as Map<String, dynamic>;
          final valid =
              cookies.contains('p_skey=synthetic-graph-ticket') &&
              cookies.contains('p_uin=o12345') &&
              cookies.contains('pt4_token=synthetic-graph-token') &&
              !cookies.contains('wrong_domain') &&
              !cookies.contains('wrong_path') &&
              !cookies.contains('host_only') &&
              form['g_tk'] == '${qqHash33('synthetic-graph-ticket')}';
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [
                valid
                    ? 'https://y.qq.com/portal/wx_redirect.html?code=synthetic-code'
                    : 'https://graph.qq.com/oauth2.0/show?response_type=code',
              ],
            },
          );
        }
        expect(QqHttpFake.request(r)['method'], 'QQLogin');
        return QqHttpFake.result(r, {
          'musicid': '12345',
          'musickey': 'synthetic-new-key',
        });
      };
    final repo = http.repository(store: store);
    final qr = await repo.createLoginQr();
    expect(await repo.pollLoginQr(qr.key), 803);
    expect(qmap(jsonDecode(store.value!))['uin'], '12345');
    expect(store.writes, 1);
    expect(
      http.requests.where((r) => r.uri.path.endsWith('authorize')),
      hasLength(1),
    );
  });
}
