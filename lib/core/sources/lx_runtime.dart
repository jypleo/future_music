import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';

import '../models/music.dart';
import '../models/music_source.dart';
import 'lx_bootstrap.dart';
import 'lx_codec.dart';
import 'lx_engine.dart';
import 'lx_http.dart';

class LxRuntime implements MusicSourceRuntime {
  LxRuntime._(this._http);
  final LxHttp _http;
  final _requests = <int, CancelToken>{};
  final _inbox = ReceivePort();
  final _ready = Completer<SourceCapabilities>();
  final _boot = Completer<void>();
  final _port = Completer<SendPort>();
  final _pending = <int, Completer<Uri>>{};
  Isolate? _isolate;
  StreamSubscription<dynamic>? _subscription;
  bool _closed = false;
  int _sequence = 0;
  late final SourceCapabilities _capabilities;
  @override
  SourceCapabilities get capabilities => _capabilities;

  static Future<LxRuntime> load(SourceScript source, {LxHttp? http}) async {
    final runtime = LxRuntime._(http ?? LxHttp());
    runtime._subscription = runtime._inbox.listen(runtime._message);
    try {
      runtime._isolate = await Isolate.spawn(
        _sourceWorker,
        {
          'port': runtime._inbox.sendPort,
          'script': source.script,
          'info': {
            'name': source.name,
            'version': source.version,
            'author': source.author,
          },
        },
        debugName: 'music-source',
        errorsAreFatal: true,
      );
      final initialized =
          await Future.wait<Object?>([
            runtime._ready.future,
            runtime._boot.future,
          ]).timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw const MusicFailure('音源初始化超时'),
          );
      runtime._capabilities = initialized.first as SourceCapabilities;
      return runtime;
    } catch (_) {
      await runtime.dispose();
      throw const MusicFailure('音源加载失败，请检查脚本是否兼容');
    }
  }

  void _message(dynamic raw) {
    if (_closed || raw is! Map) return;
    switch (raw['kind']) {
      case 'port':
        if (!_port.isCompleted) _port.complete(raw['port'] as SendPort);
      case 'inited':
        if (_ready.isCompleted) return;
        try {
          final data = raw['data'];
          if (data is! Map ||
              data['status'] != true ||
              data['sources'] is! Map) {
            throw const FormatException();
          }
          _ready.complete(
            SourceCapabilities(
              Map<String, dynamic>.from(data['sources'] as Map),
            ),
          );
        } catch (_) {
          _ready.completeError(const MusicFailure('音源未提供可用播放能力'));
        }
      case 'fatal':
        if (!_ready.isCompleted) {
          _ready.completeError(const MusicFailure('音源初始化失败'));
        }
        if (!_boot.isCompleted) {
          _boot.completeError(const MusicFailure('音源初始化失败'));
        }
        for (final request in _pending.values) {
          if (!request.isCompleted) {
            request.completeError(const MusicFailure('音源运行失败'));
          }
        }
        _pending.clear();
      case 'result':
        final request = _pending.remove(raw['id']);
        if (request == null || request.isCompleted) return;
        final url = raw['url'];
        var uri = url is String && url.length <= 8192
            ? Uri.tryParse(url)
            : null;
        // Providers may return cleartext CDN URLs; use the same CDN over TLS.
        if (uri?.scheme == 'http') uri = uri!.replace(scheme: 'https');
        if (raw['failed'] == true ||
            uri == null ||
            uri.scheme != 'https' ||
            !uri.hasAuthority ||
            uri.userInfo.isNotEmpty) {
          request.completeError(const MusicFailure('第三方音源暂不可用，请降低音质或更换音源'));
        } else {
          request.complete(uri);
        }
      case 'http':
        unawaited(_request(Map<String, dynamic>.from(raw)));
      case 'cancelHttp':
        _requests.remove(raw['id'])?.cancel();
      case 'loaded':
        if (!_boot.isCompleted) _boot.complete();
    }
  }

  Future<void> _request(Map<String, dynamic> data) async {
    final id = data['id'] as int;
    if (_requests.length >= 20) {
      (await _port.future).send({
        'kind': 'httpResponse',
        'id': id,
        'error': true,
      });
      return;
    }
    final cancel = CancelToken();
    _requests[id] = cancel;
    Map<String, Object?> result;
    try {
      result = {
        'kind': 'httpResponse',
        'id': id,
        'response': await _http.request(
          data['url'] as String,
          Map<String, dynamic>.from(data['options'] as Map),
          cancel,
        ),
      };
    } catch (_) {
      result = {'kind': 'httpResponse', 'id': id, 'error': true};
    }
    if (_requests.remove(id) != null && !_closed) {
      (await _port.future).send(result);
    }
  }

  @override
  Future<Uri> musicUrl(
    String source,
    String type,
    Map<String, Object?> musicInfo,
  ) async {
    if (_closed) throw const MusicFailure('音源已更换');
    final id = ++_sequence;
    final request = Completer<Uri>();
    _pending[id] = request;
    (await _port.future).send({
      'kind': 'music',
      'id': id,
      'source': source,
      'type': type,
      'info': musicInfo,
    });
    try {
      return await request.future.timeout(
        const Duration(seconds: 35),
        onTimeout: () => throw const MusicFailure('第三方音源请求超时'),
      );
    } finally {
      _pending.remove(id);
    }
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    for (final token in _requests.values) {
      token.cancel();
    }
    _requests.clear();
    _http.client.close(force: true);
    if (_port.isCompleted) (await _port.future).send({'kind': 'close'});
    for (final request in _pending.values) {
      if (!request.isCompleted) {
        request.completeError(const MusicFailure('音源已更换'));
      }
    }
    _pending.clear();
    await _subscription?.cancel();
    _inbox.close();
    // CPU-bounded evaluations finish before the isolate handles shutdown.
    final isolate = _isolate;
    Timer(
      const Duration(seconds: 2),
      () => isolate?.kill(priority: Isolate.immediate),
    );
  }
}

void _sourceWorker(Map<String, dynamic> initial) {
  final parent = initial['port'] as SendPort;
  final inbox = ReceivePort();
  final timers = <int, Timer>{};
  LxEngine? engine;
  var closed = false;
  void evaluate(String code) {
    if (closed) return;
    try {
      engine!.evaluate(code);
    } catch (_) {
      parent.send({'kind': 'fatal'});
    }
  }

  parent.send({'kind': 'port', 'port': inbox.sendPort});
  try {
    engine = LxEngine();
    engine.register('__lxCodec', lxCodec);
    engine.register('__lxEmit', (args) {
      final data = Map<String, dynamic>.from(args.first as Map);
      final id = data['id'] as int?;
      switch (data['kind']) {
        case 'inited':
        case 'result':
          parent.send(data);
        case 'timer':
          timers.remove(id)?.cancel();
          timers[id!] = Timer(
            Duration(milliseconds: (data['delay'] as num).toInt()),
            () {
              timers.remove(id);
              evaluate('__lxTimer($id)');
            },
          );
        case 'clearTimer':
          timers.remove(id)?.cancel();
        case 'cancelHttp':
        case 'http':
          parent.send(data);
      }
      return null;
    });
    engine.evaluate('globalThis.__lxScriptInfo=${jsonEncode(initial['info'])}');
    engine.evaluate(lxBootstrap);
    engine.evaluate(initial['script'] as String);
    parent.send({'kind': 'loaded'});
  } catch (_) {
    parent.send({'kind': 'fatal'});
  }
  inbox.listen((raw) {
    final data = raw as Map;
    if (data['kind'] == 'close') {
      closed = true;
      for (final timer in timers.values) {
        timer.cancel();
      }
      engine?.dispose();
      inbox.close();
    } else if (data['kind'] == 'music') {
      evaluate('__lxMusic(${jsonEncode(data)})');
    } else if (data['kind'] == 'httpResponse') {
      evaluate('__lxHttp(${jsonEncode(data)})');
    }
  });
}
