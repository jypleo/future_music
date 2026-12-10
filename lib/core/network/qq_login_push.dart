// Minimal MQTT 5 over WebSocket, ported from kanade rust/src/qq/mqtt.rs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/music.dart';

abstract interface class QqPushSocket {
  Stream<List<int>> get frames;
  void send(List<int> bytes);
  Future<void> close();
}

typedef QqPushConnector = Future<QqPushSocket> Function(Uri);

class _WebSocket implements QqPushSocket {
  _WebSocket(this.socket);
  final WebSocket socket;
  @override
  Stream<List<int>> get frames =>
      socket.where((v) => v is List<int>).cast<List<int>>();
  @override
  void send(List<int> bytes) => socket.add(bytes);
  @override
  Future<void> close() async {
    await socket.close();
  }
}

Future<QqPushSocket> _connect(Uri uri) async => _WebSocket(
  await WebSocket.connect(
    uri.toString(),
    protocols: ['mqtt'],
    headers: {
      'Origin': 'https://y.qq.com',
      'Referer': 'https://y.qq.com/',
      'User-Agent': 'Mozilla/5.0',
    },
  ),
);

class QqPushMessage {
  QqPushMessage(this.topic, this.properties, this.payload);
  final String topic;
  final Map<String, String> properties;
  final List<int> payload;
}

class QqLoginPush {
  QqLoginPush({QqPushConnector? connector}) : connector = connector ?? _connect;
  final QqPushConnector connector;
  QqPushSocket? _socket;
  StreamIterator<List<int>>? _input;
  final _buffer = <int>[];
  bool _closed = false;
  Timer? _ping;
  int _keepAlive = 45;
  static const _maxPacket = 256 * 1024;

  Future<void> connect(String key) async {
    try {
      await _handshake(key).timeout(const Duration(seconds: 15));
      if (_closed) throw const MusicFailure('授权已取消');
      if (_keepAlive > 0) {
        _ping = Timer.periodic(
          Duration(seconds: max(1, _keepAlive ~/ 2)),
          (_) => _send(0xc0, []),
        );
      }
    } catch (_) {
      await close();
      throw const MusicFailure('QQ 音乐授权连接失败，请刷新重试');
    }
  }

  Future<void> _handshake(String key) async {
    var path = '/ws/handshake';
    for (var redirect = 0; redirect <= 5; redirect++) {
      final socket = await connector(
        Uri(scheme: 'wss', host: 'mu.y.qq.com', path: path),
      );
      if (_closed) {
        await socket.close();
        throw const MusicFailure('授权已取消');
      }
      _socket = socket;
      _input = StreamIterator(socket.frames);
      final props = [
        0x15,
        ..._str('pass'),
        ..._props({
          'tmeAppID': 'qqmusic',
          'business': 'management',
          'hashTag': key,
          'clientTag': 'management.user',
          'userID': key,
        }),
      ];
      final id =
          '${DateTime.now().millisecondsSinceEpoch}${Random.secure().nextInt(9000) + 1000}';
      _send(0x10, [
        ..._str('MQTT'),
        5,
        2,
        0,
        45,
        ..._varint(props.length),
        ...props,
        ..._str(id),
      ]);
      final packet = await _next();
      if (packet.$1 != 0x20) throw const FormatException();
      final body = _Cursor(packet.$2);
      body.byte();
      final reason = body.byte();
      final properties = body.properties();
      if (reason == 0x9c || reason == 0x9d) {
        final ref = properties.reference;
        if (ref == null || !RegExp(r'^[a-zA-Z0-9.:-]+$').hasMatch(ref)) {
          throw const FormatException();
        }
        await _input?.cancel();
        await socket.close();
        _socket = null;
        _buffer.clear();
        final parts = path.split('/');
        if (parts.last.contains(':')) parts.removeLast();
        path = '${parts.join('/')}/$ref';
        continue;
      }
      if (reason != 0) throw const FormatException();
      _keepAlive = properties.keepAlive ?? 45;
      final subprops = _props({
        'authorization': 'tmelogin',
        'pubsub': 'unicast',
      });
      _send(0x82, [
        0,
        1,
        ..._varint(subprops.length),
        ...subprops,
        ..._str('management.qrcode_login/$key'),
        0,
      ]);
      final sub = await _next();
      if (sub.$1 != 0x90) throw const FormatException();
      final ack = _Cursor(sub.$2);
      if (ack.u16() != 1) throw const FormatException();
      ack.properties();
      if (ack.byte() >= 0x80) throw const FormatException();
      return;
    }
    throw const FormatException();
  }

  Future<QqPushMessage> nextMessage() async {
    while (!_closed) {
      final (first, data) = await _next();
      if (first >> 4 == 14) throw const MusicFailure('QQ 音乐授权连接已关闭');
      if (first >> 4 != 3) continue;
      final body = _Cursor(data), qos = (first >> 1) & 3;
      if (qos > 1) throw const FormatException();
      final topic = body.string();
      if (qos == 1) {
        final id = body.u16();
        _send(0x40, [id >> 8, id & 255]);
      }
      final props = body.properties();
      return QqPushMessage(topic, props.user, body.rest());
    }
    throw const MusicFailure('授权已取消');
  }

  Future<(int, List<int>)> _next() async {
    while (!_closed) {
      if (_buffer.length >= 2) {
        var length = 0, header = 0;
        for (var i = 0; i < 4; i++) {
          if (_buffer.length <= i + 1) break;
          final value = _buffer[i + 1];
          length |= (value & 127) << (7 * i);
          if (value & 128 == 0) {
            header = i + 2;
            break;
          }
          if (i == 3) throw const FormatException();
        }
        if (length > _maxPacket) throw const FormatException();
        if (header > 0 && _buffer.length >= header + length) {
          final first = _buffer.first,
              body = _buffer.sublist(header, header + length);
          _buffer.removeRange(0, header + length);
          return (first, body);
        }
      }
      if (_input == null || !await _input!.moveNext()) {
        throw const MusicFailure('QQ 音乐授权连接已关闭');
      }
      final frame = _input!.current;
      if (_buffer.length + frame.length > 2 * _maxPacket) {
        throw const FormatException();
      }
      _buffer.addAll(frame);
    }
    throw const MusicFailure('授权已取消');
  }

  void _send(int first, List<int> body) {
    if (!_closed) _socket?.send([first, ..._varint(body.length), ...body]);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _ping?.cancel();
    final closing = _socket?.close();
    await _input?.cancel();
    await closing;
    _buffer.clear();
  }
}

List<int> _varint(int value) {
  final result = <int>[];
  do {
    final b = value % 128;
    value ~/= 128;
    result.add(value > 0 ? b | 128 : b);
  } while (value > 0);
  return result;
}

List<int> _str(String value) {
  final bytes = utf8.encode(value);
  if (bytes.length > 65535) throw const FormatException();
  return [bytes.length >> 8, bytes.length & 255, ...bytes];
}

List<int> _props(Map<String, String> values) => [
  for (final e in values.entries) ...[0x26, ..._str(e.key), ..._str(e.value)],
];

class _Properties {
  final user = <String, String>{};
  int? keepAlive;
  String? reference;
}

class _Cursor {
  _Cursor(this.data);
  final List<int> data;
  int pos = 0;
  int byte() {
    if (pos >= data.length) throw const FormatException();
    return data[pos++];
  }

  int u16() => byte() * 256 + byte();
  int variable() {
    var n = 0;
    for (var i = 0; i < 4; i++) {
      final b = byte();
      n |= (b & 127) << (7 * i);
      if (b & 128 == 0) return n;
    }
    throw const FormatException();
  }

  List<int> take(int n) {
    if (n < 0 || pos + n > data.length) throw const FormatException();
    final bytes = data.sublist(pos, pos + n);
    pos += n;
    return bytes;
  }

  String string() => utf8.decode(take(u16()));
  List<int> rest() => take(data.length - pos);
  _Properties properties() {
    final props = _Properties(), input = _Cursor(take(variable()));
    while (input.pos < input.data.length) {
      switch (input.byte()) {
        case 0x13:
          props.keepAlive = input.u16();
        case 0x1c:
          props.reference = input.string();
        case 0x26:
          final key = input.string();
          props.user[key] = input.string();
        case 0x01 || 0x17 || 0x19 || 0x24 || 0x25 || 0x28 || 0x29 || 0x2a:
          input.take(1);
        case 0x21 || 0x22 || 0x23:
          input.take(2);
        case 0x02 || 0x11 || 0x18 || 0x27:
          input.take(4);
        case 0x0b:
          input.variable();
        case 0x03 || 0x08 || 0x12 || 0x15 || 0x1a || 0x1f || 0x09 || 0x16:
          input.take(input.u16());
        default:
          throw const FormatException();
      }
    }
    return props;
  }
}
