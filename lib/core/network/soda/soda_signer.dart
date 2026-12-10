import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../models/music.dart';
import '../../storage/playback_store.dart';

/// 汽水音乐远程签名服务配置项（对应 libmssdk 的 `/sign` 端点）。
class SodaSignerService {
  const SodaSignerService({
    required this.url,
    this.token = '',
    this.builtin = false,
    this.label,
  });

  final String url;
  final String token;
  final bool builtin;
  final String? label;

  String get displayName => label ?? sodaSignerDisplayName(url);

  Map<String, Object?> toJson() => {
    'url': url,
    'token': token,
    'builtin': builtin,
    if (label != null) 'label': label,
  };

  static SodaSignerService? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = (raw['url'] as String? ?? '').trim();
    if (url.isEmpty || validateSodaSignerUrl(url) != null) return null;
    return SodaSignerService(
      url: url,
      token: (raw['token'] as String? ?? '').trim(),
      builtin: raw['builtin'] == true,
      label: raw['label'] as String?,
    );
  }
}

/// 社区公共签名服务预设（与参考项目 sodam-main 对齐；用户可在设置中自由切换、自定义或关闭）。
const List<SodaSignerService> defaultSodaSignerServices = [
  SodaSignerService(
    url: 'https://signer.lingchuanbio.com/sign',
    token: 'b356ad402bc31ee9e5a99cfdbf41eaa39961a562251c3359',
    builtin: true,
    label: '社区默认签名服务',
  ),
  SodaSignerService(
    url: 'https://signer.xxx91n.com/sign',
    token: '79a91f8685c343e2cc6ade18ada6ccaadcd17578cf1cea59',
    builtin: true,
    label: '社区备用签名服务',
  ),
];

/// 校验签名服务地址安全性：
/// - 允许 `https://` 任意主机；
/// - `http://` 仅放行本机回环（127.0.0.1 / localhost / ::1）；
/// - 一律拒绝包含 `user:pass@` 的 userinfo。
String? validateSodaSignerUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '请输入签名服务地址';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return '签名服务地址必须以 http:// 或 https:// 开头';
  }
  if (uri.userInfo.isNotEmpty) {
    return '签名服务地址不能包含用户名或密码';
  }
  final host = uri.host.trim().toLowerCase();
  if (host.isEmpty) {
    return '签名服务地址缺少主机名';
  }
  if (uri.scheme == 'http') {
    const loopback = {'127.0.0.1', 'localhost', '::1', '[::1]'};
    if (!loopback.contains(host)) {
      return '明文 http 仅支持本机回环地址，远程服务请使用 https';
    }
  }
  return null;
}

/// 脱敏展示名（仅保留主机与端口，剥离 userinfo 与路径）。
String sodaSignerDisplayName(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.host.isEmpty) return '无效地址';
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

/// Token 掩码：仅显示末 4 位，防止明文凭据外露。
String maskSodaSignerToken(String token) {
  final trimmed = token.trim();
  if (trimmed.isEmpty) return '未设置';
  if (trimmed.length <= 4) return '•' * trimmed.length;
  return '••••${trimmed.substring(trimmed.length - 4)}';
}

/// 签名服务配置管理器（支持持久化、切换、增删、关闭与延迟测速）。
class SodaSignerConfig {
  SodaSignerConfig({this.store, Dio? dio}) : _dio = dio ?? Dio();

  final PlaybackStore? store;
  final Dio _dio;
  bool _enabled = true;
  int _activeIndex = 0;
  List<SodaSignerService> _services = List.of(defaultSodaSignerServices);

  bool get enabled => _enabled;
  int get activeIndex => _activeIndex;
  List<SodaSignerService> get services => List.unmodifiable(_services);
  SodaSignerService? get active =>
      _enabled && _activeIndex >= 0 && _activeIndex < _services.length
      ? _services[_activeIndex]
      : null;

  Future<void> initialize() async {
    final s = store;
    if (s == null) return;
    try {
      final raw = await s.read();
      if (raw == null || raw.trim().isEmpty) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      _enabled = data['enabled'] != false;
      final parsed = <SodaSignerService>[];
      final list = data['services'];
      if (list is List) {
        for (final item in list) {
          final service = SodaSignerService.fromJson(item);
          if (service != null) parsed.add(service);
        }
      }
      if (parsed.isNotEmpty) {
        _services = parsed;
      }
      final idx = (data['activeIndex'] as num?)?.toInt() ?? 0;
      _activeIndex = idx.clamp(0, _services.length - 1);
    } catch (_) {
      // 配置损坏时回退默认内置服务。
    }
  }

  Future<void> _save() async {
    final s = store;
    if (s == null) return;
    await s.write(
      jsonEncode({
        'enabled': _enabled,
        'activeIndex': _activeIndex,
        'services': _services.map((e) => e.toJson()).toList(),
      }),
    );
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    await _save();
  }

  Future<void> select(int index) async {
    if (index < 0 || index >= _services.length) return;
    _activeIndex = index;
    _enabled = true;
    await _save();
  }

  Future<void> upsert(String url, {String token = '', String? label}) async {
    final error = validateSodaSignerUrl(url);
    if (error != null) throw MusicFailure(error);
    final normalized = url.trim();
    final trimmedToken = token.trim();
    final existingIndex = _services.indexWhere((s) => s.url == normalized);
    if (existingIndex >= 0) {
      final prev = _services[existingIndex];
      _services[existingIndex] = SodaSignerService(
        url: normalized,
        token: trimmedToken.isEmpty ? prev.token : trimmedToken,
        builtin: prev.builtin,
        label: label ?? prev.label,
      );
      _activeIndex = existingIndex;
    } else {
      _services.add(
        SodaSignerService(
          url: normalized,
          token: trimmedToken,
          label: label?.trim().isEmpty == true ? null : label?.trim(),
        ),
      );
      _activeIndex = _services.length - 1;
    }
    _enabled = true;
    await _save();
  }

  Future<void> remove(int index) async {
    if (index < 0 || index >= _services.length) return;
    if (_services[index].builtin) {
      throw const MusicFailure('内置签名服务不可删除');
    }
    _services.removeAt(index);
    if (index < _activeIndex) {
      _activeIndex--;
    } else if (index == _activeIndex) {
      _activeIndex = 0;
    }
    _activeIndex = _activeIndex.clamp(0, _services.length - 1);
    await _save();
  }

  /// 测速：不带 Token 的轻量 GET 请求，5 秒超时、不跟随重定向。
  Future<Duration> measureLatency(String url) async {
    final error = validateSodaSignerUrl(url);
    if (error != null) throw MusicFailure(error);
    final sw = Stopwatch()..start();
    try {
      await _dio.getUri<dynamic>(
        Uri.parse(url.trim()),
        options: Options(
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 5),
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
          responseType: ResponseType.plain,
        ),
      );
      sw.stop();
      return sw.elapsed;
    } on DioException catch (e) {
      if (e.response != null && (e.response!.statusCode ?? 500) < 500) {
        sw.stop();
        return sw.elapsed;
      }
      throw const MusicFailure('签名服务连接超时或不可达');
    }
  }
}

/// 一次远程签名的结果。
class SodaSignResult {
  const SodaSignResult({
    this.headers = const {},
    this.msToken = '',
    this.aBogus = '',
  });
  final Map<String, String> headers;
  final String msToken;
  final String aBogus;

  bool get isEmpty => headers.isEmpty && msToken.isEmpty && aBogus.isEmpty;
}

/// 汽水远程 HTTP 签名客户端（对接 `libmssdk` `/sign` 协议）。
class SodaHttpSigner {
  SodaHttpSigner({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              sendTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 6),
            ),
          );

  final Dio _dio;

  Future<SodaSignResult> sign({
    required SodaSignerService service,
    required String url,
    required String method,
    required String body,
    required Map<String, String> headers,
  }) async {
    final error = validateSodaSignerUrl(service.url);
    if (error != null) throw MusicFailure(error);
    final payload = {
      'url': url,
      'method': method.toUpperCase(),
      'body': body,
      'ts_ms': DateTime.now().millisecondsSinceEpoch,
      'headers': headers,
    };
    final reqHeaders = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      if (service.token.trim().isNotEmpty)
        'Authorization': 'Bearer ${service.token.trim()}',
    };

    // 最多 1 次有界重试（仅针对网络传输层错误、429、5xx、BUSY/RATE_LIMITED）。
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _dio.post<dynamic>(
          service.url,
          data: jsonEncode(payload),
          options: Options(
            headers: reqHeaders,
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        final status = response.statusCode ?? 0;
        final rawText = response.data?.toString() ?? '';
        if (status >= 200 && status < 300) {
          final parsed = _parseResponse(rawText);
          if (parsed.retryable && attempt == 0) {
            await Future<void>.delayed(
              Duration(milliseconds: parsed.retryAfterMs),
            );
            continue;
          }
          if (parsed.error != null) {
            throw MusicFailure(parsed.error!);
          }
          if (parsed.result == null || parsed.result!.isEmpty) {
            throw const MusicFailure('签名服务返回空签名结果');
          }
          return parsed.result!;
        }
        if ((status == 429 || status >= 500) && attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          continue;
        }
        if (status == HttpStatus.unauthorized) {
          throw const MusicFailure('签名服务鉴权失败，请检查 Token 配置');
        }
        throw MusicFailure('签名服务返回异常状态（HTTP $status）');
      } on MusicFailure {
        rethrow;
      } on DioException {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          continue;
        }
        throw const MusicFailure('签名服务连接失败，请检查网络或切换签名服务');
      }
    }
    throw const MusicFailure('签名服务请求失败');
  }

  _ParsedSignResponse _parseResponse(String rawText) {
    Object? decoded;
    try {
      decoded = jsonDecode(rawText);
    } catch (_) {
      return const _ParsedSignResponse(error: '签名服务响应格式无效');
    }
    if (decoded is! Map) {
      return const _ParsedSignResponse(error: '签名服务响应格式无效');
    }
    if (decoded['ok'] == false) {
      final code = (decoded['code']?.toString() ?? '').toUpperCase();
      final msg = decoded['error']?.toString() ?? '签名服务返回失败';
      final retrySec = (decoded['retry_after_seconds'] as num?)?.toInt();
      if (code == 'BUSY' || code == 'RATE_LIMITED') {
        final ms = ((retrySec ?? 1).clamp(1, 2)) * 1000;
        return _ParsedSignResponse(
          error: '签名服务繁忙：$msg',
          retryable: true,
          retryAfterMs: ms,
        );
      }
      if (code == 'UNAUTHORIZED' ||
          msg.toLowerCase().contains('unauthorized')) {
        return const _ParsedSignResponse(error: '签名服务鉴权失败，请检查 Token');
      }
      return _ParsedSignResponse(error: '签名服务错误：$msg');
    }

    final resultHeaders = <String, String>{};
    final rawHeaders = decoded['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final k = entry.key?.toString().trim() ?? '';
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          resultHeaders[k] = v;
        }
      }
    }
    for (final pair in const [
      ('X-Helios', 'x-helios'),
      ('X-Medusa', 'x-medusa'),
      ('x-helios', 'x-helios'),
      ('x-medusa', 'x-medusa'),
    ]) {
      final v = decoded[pair.$1]?.toString().trim() ?? '';
      if (v.isNotEmpty) {
        resultHeaders[pair.$2] = v;
      }
    }
    final msToken =
        (decoded['msToken'] ?? decoded['ms_token'])?.toString().trim() ?? '';
    final aBogus =
        (decoded['a_bogus'] ?? decoded['aBogus'])?.toString().trim() ?? '';
    return _ParsedSignResponse(
      result: SodaSignResult(
        headers: resultHeaders,
        msToken: msToken,
        aBogus: aBogus,
      ),
    );
  }
}

class _ParsedSignResponse {
  const _ParsedSignResponse({
    this.result,
    this.error,
    this.retryable = false,
    this.retryAfterMs = 250,
  });
  final SodaSignResult? result;
  final String? error;
  final bool retryable;
  final int retryAfterMs;
}
