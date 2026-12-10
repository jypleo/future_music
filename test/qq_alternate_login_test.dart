import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/network/qq_login_push.dart';

import 'qq_alternate_login_test_support.dart';
import 'qq_test_support.dart';

void main() {
  // WeChat status transitions must exchange the authorization code once and save a WeChat session without the old account's credentials.
  test('WeChat scan completes as its own account type', () async {
    final h = QqAppLoginHarness(signedIn: true);
    await h.repo.initialize();
    addTearDown(h.repo.cancelLogin);
    final qr = await h.repo.createQqLoginQr(QqLoginMethod.wechat);
    expect(qr.image, isNotEmpty);
    expect(await h.repo.pollLoginQr(qr.key), 801);
    h.wxStatus = 404;
    expect(await h.repo.pollLoginQr(qr.key), 802);
    h.wxStatus = 405;
    expect(await h.repo.pollLoginQr(qr.key), 803);
    final saved = jsonDecode(h.store.value!) as Map;
    expect(saved['loginType'], 1);
    expect(saved['uin'], '67890');
    final exchange = h.http.requests.where((r) => r.method == 'POST').single;
    final body = QqHttpFake.body(exchange), comm = body['comm'] as Map;
    expect(comm['tmeLoginType'], '1');
    expect(comm.containsKey('authst'), isFalse);
    expect(exchange.headers.containsKey('Cookie'), isFalse);
    expect(
      (QqHttpFake.request(exchange)['param'] as Map)['code'],
      'synthetic-code',
    );
    expect(
      h.http.requests
          .where((r) => r.uri.host == 'lp.open.weixin.qq.com')
          .first
          .receiveTimeout,
      const Duration(seconds: 35),
    );
  });

  // Expired and refused WeChat codes must never call Login, and cancellation must invalidate the previous key.
  test('WeChat refusal and cancellation never write a session', () async {
    final h = QqAppLoginHarness();
    addTearDown(h.repo.cancelLogin);
    final qr = await h.repo.createQqLoginQr(QqLoginMethod.wechat);
    for (final code in [402, 403]) {
      h.wxStatus = code;
      expect(await h.repo.pollLoginQr(qr.key), 800);
    }
    h.repo.cancelLogin();
    await expectLater(h.repo.pollLoginQr(qr.key), throwsA(isA<MusicFailure>()));
    expect(h.store.writes, 0);
    expect(h.http.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  // The App QR must remain unavailable until SUBACK so early user confirmation cannot be lost.
  test('QQ App prepares subscription before exposing authorization', () async {
    final h = QqAppLoginHarness();
    addTearDown(h.repo.cancelLogin);
    h.socket.ackSubscribe = false;
    var ready = false;
    final pending = h.repo.createQqLoginQr(QqLoginMethod.app).then((qr) {
      ready = true;
      return qr;
    });
    await h.socket.subscribed.future;
    expect(ready, isFalse);
    h.socket.ack();
    final qr = await pending;
    expect(qr.externalAppUrl?.scheme, 'qqmusic');
    final target = jsonDecode(qr.externalAppUrl!.queryParameters['p']!) as Map;
    expect(
      Uri.parse(target['url'] as String).queryParameters['qrcode_id'],
      qr.key,
    );
    expect(h.store.writes, 0);
  });

  // Fragmented MQTT credentials are temporary: exchange them with the same uid/sid before publishing a formal login.
  test('QQ App exchanges push token with the original session', () async {
    final h = QqAppLoginHarness(signedIn: true);
    await h.repo.initialize();
    addTearDown(h.repo.cancelLogin);
    final qr = await h.repo.createQqLoginQr(QqLoginMethod.app);
    h.socket.publish('scanned', fragmented: true);
    await pumpEventQueue();
    expect(await h.repo.pollLoginQr(qr.key), 802);
    h.cookies();
    await pumpEventQueue();
    expect(await h.repo.pollLoginQr(qr.key), 803);
    final saved = jsonDecode(h.store.value!) as Map;
    expect(saved['musickey'], 'W_X_synthetic-formal');
    expect(saved['loginType'], 1);
    final calls = h.http.requests.where((r) => r.method == 'POST').toList();
    expect(calls.map((r) => QqHttpFake.request(r)['method']), [
      'GetSession',
      'CreateQRCode',
      'Login',
    ]);
    final create = QqHttpFake.body(calls[1])['comm'] as Map,
        finish = QqHttpFake.body(calls[2])['comm'] as Map;
    expect(create['ct'], 23);
    expect(create['cv'], 0);
    expect(finish['ct'], 11);
    expect(finish['cv'], 14090008);
    expect(finish['tmeLoginType'], 6);
    for (final field in ['uid', 'sid', 'OpenUDID', 'OpenUDID2', 'udid']) {
      expect(finish[field], create[field]);
    }
    expect(calls.every((r) => r.headers['Cookie'] == ''), isTrue);
    final param = QqHttpFake.request(calls[2])['param'] as Map;
    expect(param['token'], 'synthetic-temporary');
    expect(param['qrCodeID'], qr.key);
    expect(
      h.socket.sent.any((p) => p.length == 4 && p[0] == 0x40 && p.last == 42),
      isTrue,
    );
    expect(h.socket.closed, isTrue);
  });

  // A cancelled exchange must not persist credentials when its network response arrives later.
  test('cancelled QQ App exchange ignores late credentials', () async {
    final h = QqAppLoginHarness();
    addTearDown(h.repo.cancelLogin);
    final reached = Completer<void>(), reply = Completer<ResponseBody>();
    h.finish = (r) {
      reached.complete();
      return reply.future;
    };
    await h.repo.createQqLoginQr(QqLoginMethod.app);
    h.cookies();
    await reached.future;
    h.repo.cancelLogin();
    reply.complete(
      QqHttpFake.json({
        'code': 0,
        'req_0': {
          'code': 0,
          'data': {'musicid': '67890', 'musickey': 'late-key'},
        },
      }),
    );
    await pumpEventQueue();
    expect(h.store.value, isNull);
    expect(h.store.writes, 0);
    expect(h.socket.closed, isTrue);
  });

  // Server refusal or cookies for a different QR topic must never become a signed-in session.
  test('QQ App ignores unrelated topics and handles refusal', () async {
    final h = QqAppLoginHarness();
    addTearDown(h.repo.cancelLogin);
    final qr = await h.repo.createQqLoginQr(QqLoginMethod.app);
    h.socket.publish('cookies', key: 'different');
    await pumpEventQueue();
    expect(await h.repo.pollLoginQr(qr.key), 801);
    h.socket.publish('canceled');
    await pumpEventQueue();
    expect(await h.repo.pollLoginQr(qr.key), 800);
    expect(h.store.writes, 0);
    expect(h.socket.closed, isTrue);
  });

  // MQTT server redirects and coalesced packets must retain the authorization subscription and payload.
  test('MQTT follows server reference and parses combined frames', () async {
    final first = QqPushFake(), second = QqPushFake();
    final props = [0x1c, ...mqttString('push.example:443')];
    first.connack = mqttPacket(0x20, [
      0,
      0x9c,
      ...mqttVarint(props.length),
      ...props,
    ]);
    final urls = <Uri>[];
    final push = QqLoginPush(
      connector: (uri) async {
        urls.add(uri);
        return urls.length == 1 ? first : second;
      },
    );
    addTearDown(push.close);
    await push.connect('synthetic-qr');
    expect(first.closed, isTrue);
    expect(urls.last.path, '/ws/handshake/push.example:443');
    second.controller.add([
      0xd0,
      0,
      ...publishPacket('synthetic-qr', 'scanned'),
    ]);
    final msg = await push.nextMessage();
    expect(msg.properties['type'], 'scanned');
  });

  // Invalid MQTT remaining lengths must fail before a potentially unbounded buffer is allocated.
  test(
    'MQTT rejects oversized packets and closes on failed handshake',
    () async {
      final socket = QqPushFake()..connack = [0x20, ...mqttVarint(300000)];
      final push = QqLoginPush(connector: (_) async => socket);
      await expectLater(
        push.connect('synthetic-qr'),
        throwsA(isA<MusicFailure>()),
      );
      expect(socket.closed, isTrue);
    },
  );
}
