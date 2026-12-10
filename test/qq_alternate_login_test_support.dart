import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:mygo_music_mobile/core/network/qq_login_push.dart';
import 'package:mygo_music_mobile/core/network/qq_protocol.dart';
import 'package:mygo_music_mobile/core/network/qq_repository.dart';

import 'qq_test_support.dart';

const qrPng =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAMElEQVR4nGNkQAL///+HsxkZGbGKMzGQCJhoroGRGHczIokPRj8wIIHReMABaB8PADRQGBdk6BiYAAAAAElFTkSuQmCC';
List<int> mqttString(String value) {
  final b = utf8.encode(value);
  return [b.length >> 8, b.length & 255, ...b];
}

List<int> mqttVarint(int value) {
  final out = <int>[];
  do {
    final b = value % 128;
    value ~/= 128;
    out.add(value > 0 ? b | 128 : b);
  } while (value > 0);
  return out;
}

List<int> mqttPacket(int type, List<int> body) => [
  type,
  ...mqttVarint(body.length),
  ...body,
];
List<int> publishPacket(
  String key,
  String type, {
  Map<String, dynamic> payload = const {},
  int? packetId,
}) {
  final props = [0x26, ...mqttString('type'), ...mqttString(type)];
  return mqttPacket(packetId == null ? 0x30 : 0x32, [
    ...mqttString('management.qrcode_login/$key'),
    if (packetId != null) ...[packetId >> 8, packetId & 255],
    ...mqttVarint(props.length),
    ...props,
    ...utf8.encode(jsonEncode(payload)),
  ]);
}

class QqPushFake implements QqPushSocket {
  final controller = StreamController<List<int>>();
  final sent = <List<int>>[];
  bool closed = false, ackSubscribe = true;
  List<int> connack = [0x20, 3, 0, 0, 0];
  final subscribed = Completer<void>();
  @override
  Stream<List<int>> get frames => controller.stream;
  @override
  void send(List<int> bytes) {
    sent.add(bytes);
    if (bytes.first == 0x10) controller.add(connack);
    if (bytes.first == 0x82) {
      if (ackSubscribe) ack();
      if (!subscribed.isCompleted) subscribed.complete();
    }
  }

  void ack() => controller.add([0x90, 4, 0, 1, 0, 0]);
  void publish(
    String type, {
    String key = 'synthetic-qr',
    Map<String, dynamic> payload = const {},
    bool fragmented = false,
    int? packetId,
  }) {
    final bytes = publishPacket(
      key,
      type,
      payload: payload,
      packetId: packetId,
    );
    if (fragmented) {
      controller.add(bytes.sublist(0, 1));
      controller.add(bytes.sublist(1, 7));
      controller.add(bytes.sublist(7));
    } else {
      controller.add(bytes);
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    unawaited(controller.close());
  }
}

class QqAppLoginHarness {
  QqAppLoginHarness({bool signedIn = false})
    : store = QqMemorySession(signedIn: signedIn) {
    http.respond = (r) {
      if (r.uri.path.contains('/connect/qrconnect')) {
        return ResponseBody.fromString(
          '<img class="qrcode" src="/connect/qrcode/synthetic-wx">',
          200,
        );
      }
      if (r.uri.path.contains('/connect/qrcode/')) {
        return ResponseBody.fromBytes(base64Decode(qrPng), 200);
      }
      if (r.uri.host == 'lp.open.weixin.qq.com') {
        return ResponseBody.fromString(
          "window.wx_errcode=$wxStatus;window.wx_code='synthetic-code';",
          200,
        );
      }
      final method = qtext(QqHttpFake.request(r)['method']);
      return switch (method) {
        'GetSession' => QqHttpFake.result(r, {
          'session': {'uid': 'synthetic-uid', 'sid': 'synthetic-sid'},
        }),
        'CreateQRCode' => QqHttpFake.result(r, {
          'qrcodeID': 'synthetic-qr',
          'qrcode': 'data:image/png;base64,$qrPng',
        }),
        'Login' =>
          finish?.call(r) ??
              QqHttpFake.result(r, {
                'musicid': '67890',
                'musickey': 'W_X_synthetic-formal',
              }),
        _ => QqHttpFake.result(r, {}),
      };
    };
    repo = QqRepository(
      client: Dio()..httpClientAdapter = http,
      storage: store,
      retryDelay: (_) async {},
      pushConnector: (_) async => socket,
    );
  }
  final QqHttpFake http = QqHttpFake();
  final QqPushFake socket = QqPushFake();
  final QqMemorySession store;
  late final QqRepository repo;
  int wxStatus = 408;
  FutureOr<ResponseBody> Function(RequestOptions)? finish;
  void cookies() => socket.publish(
    'cookies',
    fragmented: true,
    packetId: 42,
    payload: {
      'cookies': {
        'qqmusic_uin': {'value': '67890'},
        'qqmusic_key': {'value': 'synthetic-temporary'},
      },
    },
  );
}
