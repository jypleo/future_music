import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import 'soda_protocol.dart';

/// 汽水音乐二次验证桥接目标白名单（严格限制为 HTTPS 官方认证域名，防止 SSRF 与明文 Cookie 泄露）。
const _verifyAllowedHosts = {
  'api.qishui.com',
  'auth.zijieapi.com',
  'bff-pc.qishui.com',
};

const _assetRoutes = {
  '/': ('assets/soda_security/security_host.html', 'text/html; charset=utf-8'),
  '/security_host.html': (
    'assets/soda_security/security_host.html',
    'text/html; charset=utf-8',
  ),
  '/sdk-glue.js': (
    'assets/soda_security/sdk-glue.js',
    'text/javascript; charset=utf-8',
  ),
  '/bdms.js': (
    'assets/soda_security/bdms.js',
    'text/javascript; charset=utf-8',
  ),
  '/react.js': (
    'assets/soda_security/react.js',
    'text/javascript; charset=utf-8',
  ),
  '/react-dom.js': (
    'assets/soda_security/react-dom.js',
    'text/javascript; charset=utf-8',
  ),
};

/// 汽水扫码登录暴露给 UI 的二次验证接口。
abstract interface class SodaSecondVerifyProvider {
  Uri? pendingSecondVerifyUrl(String key);
}

/// 校验二次验证转发目标地址（仅允许白名单内的 HTTPS 地址）。
Uri? validateSecondVerifyTarget(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (!_verifyAllowedHosts.contains(host)) return null;
  return uri;
}

class _VerifyEntry {
  _VerifyEntry({
    required this.decision,
    required this.generalParams,
    required this.cookies,
  });

  Map<String, dynamic> decision;
  Map<String, String> generalParams;
  final Map<String, String> cookies;
  bool done = false;
}

/// 本机二次验证桥接服务（对应 libresoda `http_login.rs`）：
/// 托管官方安全组件静态页并将页面 XHR 经本机代发到汽水官方接口，共享登录会话 Cookie。
class SodaSecondVerifyHost {
  SodaSecondVerifyHost({Dio? dio, AssetBundle? bundle})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            ),
          ),
      _bundle = bundle ?? rootBundle;

  final Dio _dio;
  final AssetBundle _bundle;
  final _entries = <String, _VerifyEntry>{};
  final _assetCache = <String, String>{};
  HttpServer? _server;

  Future<int> _ensureStarted() async {
    if (_server != null) return _server!.port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    unawaited(
      server.forEach((request) {
        unawaited(_handleRequest(request));
      }),
    );
    return server.port;
  }

  /// 登记 2046 二次验证决策并返回供用户打开的本机验证页地址。
  Future<Uri> register({
    required String token,
    required Map<String, dynamic> decision,
    required Map<String, String> generalParams,
    required Map<String, String> cookies,
  }) async {
    final port = await _ensureStarted();
    final existing = _entries[token];
    if (existing != null) {
      existing.decision = Map<String, dynamic>.from(decision);
      existing.generalParams = Map<String, String>.from(generalParams);
      existing.cookies.addAll(cookies);
      existing.done = false;
    } else {
      _entries[token] = _VerifyEntry(
        decision: Map<String, dynamic>.from(decision),
        generalParams: Map<String, String>.from(generalParams),
        cookies: Map<String, String>.from(cookies),
      );
    }
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/security_host.html',
      queryParameters: {'key': token, 'bridgeRoot': '/verify'},
    );
  }

  bool isDone(String token) => _entries[token]?.done == true;

  void ack(String token) {
    final entry = _entries[token];
    if (entry != null) entry.done = false;
  }

  Map<String, String> cookiesFor(String token) =>
      Map<String, String>.from(_entries[token]?.cookies ?? const {});

  void clear(String token) => _entries.remove(token);

  void clearAll() => _entries.clear();

  Future<void> dispose() async {
    _entries.clear();
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && _assetRoutes.containsKey(path)) {
        final (assetPath, contentType) = _assetRoutes[path]!;
        final text = _assetCache[assetPath] ??= await _bundle.loadString(
          assetPath,
        );
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.set(HttpHeaders.contentTypeHeader, contentType)
          ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
          ..write(text);
        await request.response.close();
        return;
      }

      if (request.method == 'POST') {
        final rawBody = await utf8.decoder.bind(request).join();
        Map<String, Object?> payload;
        if (path == '/verify/start' ||
            path == '/admin/qr/qishui/verify/start') {
          payload = _verifyStart(rawBody);
        } else if (path == '/verify/complete' ||
            path == '/admin/qr/qishui/verify/complete') {
          payload = _verifyComplete(rawBody);
        } else if (path == '/verify/request' ||
            path == '/admin/qr/qishui/verify/request') {
          payload = await _verifyRequest(rawBody);
        } else {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('not found');
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.set(
            HttpHeaders.contentTypeHeader,
            'application/json; charset=utf-8',
          )
          ..write(jsonEncode(payload));
        await request.response.close();
        return;
      }

      request.response
        ..statusCode = HttpStatus.notFound
        ..write('not found');
      await request.response.close();
    } catch (_) {
      try {
        request.response
          ..statusCode = HttpStatus.internalServerError
          ..write('{"success":false,"error":"bridge internal error"}');
        await request.response.close();
      } catch (_) {}
    }
  }

  Map<String, Object?> _verifyStart(String rawBody) {
    final key = _jsonStringField(rawBody, 'key');
    final entry = _entries[key];
    if (entry == null) {
      return const {'success': false, 'error': '汽水二维码会话已过期，请重新生成二维码'};
    }
    return {
      'success': true,
      'data': {
        'decision': entry.decision,
        'generalParams': entry.generalParams,
      },
    };
  }

  Map<String, Object?> _verifyComplete(String rawBody) {
    final key = _jsonStringField(rawBody, 'key');
    final entry = _entries[key];
    if (entry == null) {
      return const {'success': false, 'error': '汽水二维码会话已过期，请重新生成二维码'};
    }
    entry.done = true;
    return const {'success': true};
  }

  Future<Map<String, Object?>> _verifyRequest(String rawBody) async {
    Object? decoded;
    try {
      decoded = jsonDecode(rawBody);
    } catch (_) {
      return const {'success': false, 'error': '验证请求无法解析'};
    }
    if (decoded is! Map) {
      return const {'success': false, 'error': '验证请求格式无效'};
    }
    final key = (decoded['key']?.toString() ?? '').trim();
    final entry = _entries[key];
    if (entry == null) {
      return const {'success': false, 'error': '汽水二维码会话已过期，请重新生成二维码'};
    }
    final spec = decoded['request'];
    if (spec is! Map) {
      return const {'success': false, 'error': '验证请求缺少 request 字段'};
    }
    final method = (spec['method']?.toString() ?? 'GET').toUpperCase();
    final target = validateSecondVerifyTarget(spec['url']?.toString() ?? '');
    if (target == null) {
      return const {'success': false, 'error': '验证目标地址不在安全白名单内'};
    }

    final headers = <String, String>{};
    final rawHeaders = spec['headers'];
    if (rawHeaders is Map) {
      for (final h in rawHeaders.entries) {
        final name = h.key?.toString() ?? '';
        final lower = name.toLowerCase();
        if (lower.isEmpty ||
            lower == 'cookie' ||
            lower == 'host' ||
            lower == 'content-length' ||
            lower == 'origin' ||
            lower == 'referer') {
          continue;
        }
        headers[name] = h.value?.toString() ?? '';
      }
    }
    if (entry.cookies.isNotEmpty) {
      headers['Cookie'] = formatCookieHeader(entry.cookies);
    }

    final rawReqBody = spec['body'];
    final String? reqBody = rawReqBody == null
        ? null
        : rawReqBody is String
        ? rawReqBody
        : jsonEncode(rawReqBody);

    try {
      final response = await _dio.request<dynamic>(
        target.toString(),
        data: reqBody,
        options: Options(
          method: method,
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      mergeSetCookieHeaders(entry.cookies, response.headers['set-cookie']);
      final headerLines = <String>[];
      response.headers.forEach((name, values) {
        for (final v in values) {
          headerLines.add('$name: $v');
        }
      });
      final bodyText = response.data?.toString() ?? '';
      return {
        'ok': true,
        'status': response.statusCode ?? 0,
        'body': bodyText.length > 1024 * 1024
            ? bodyText.substring(0, 1024 * 1024)
            : bodyText,
        'responseURL': response.realUri.toString(),
        'headers': headerLines.join('\r\n'),
      };
    } catch (error) {
      return {
        'ok': false,
        'status': 0,
        'body': '',
        'responseURL': '',
        'headers': '',
        'error': error.toString(),
      };
    }
  }

  String _jsonStringField(String raw, String field) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return (decoded[field]?.toString() ?? '').trim();
      }
    } catch (_) {}
    return '';
  }
}

/// 归一化 2046 二次验证决策中的 `biz_params`（兼容 JSON 字符串、查询串、Map 对象）。
List<MapEntry<String, String>> normalizeSodaBizParams(Object? raw) {
  if (raw == null) return const [];
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) return normalizeSodaBizParams(decoded);
    } catch (_) {}
    final out = <MapEntry<String, String>>[];
    for (final part in trimmed.split('&')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final k = Uri.decodeQueryComponent(part.substring(0, idx));
      final v = Uri.decodeQueryComponent(part.substring(idx + 1));
      if (k.isNotEmpty) out.add(MapEntry(k, v));
    }
    return out;
  }
  if (raw is Map) {
    final out = <MapEntry<String, String>>[];
    for (final entry in raw.entries) {
      if (entry.value == null) continue;
      final key = entry.key.toString();
      if (key.isEmpty) continue;
      final val = entry.value is String
          ? entry.value as String
          : jsonEncode(entry.value);
      out.add(MapEntry(key, val));
    }
    return out;
  }
  return const [];
}

/// 通过原生通道打开汽水二次验证本机桥接页（iOS 使用应用内 Safari 弹窗，Android/macOS 使用系统浏览器）。
Future<bool> openSodaSecondVerifyPage(Uri url) async {
  try {
    return await const MethodChannel('futuremusic/soda_verify')
            .invokeMethod<bool>('open', {'url': url.toString()}) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
