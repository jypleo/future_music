import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../../models/music.dart';
import '../../models/music_platform.dart';
import 'soda_protocol.dart';
import 'soda_second_verify.dart';

/// 汽水音乐可选的 Cookie 登录扩展接口（用于遇到 2046 二次验证或已有官方 Cookie 时快速登录）。
abstract interface class SodaCookieLogin {
  Future<Profile> loginWithCookie(String cookie);
}

class SodaQrSession {
  SodaQrSession({
    required this.token,
    required this.scanUrl,
    required this.deviceId,
    required this.installId,
    required this.msToken,
    required this.verifyPortraitId,
    required this.isFrontier,
    required this.createdAtMs,
  });

  final String token;
  final String scanUrl;
  final String deviceId;
  final String installId;
  final String msToken;
  final String verifyPortraitId;
  final bool isFrontier;
  final int createdAtMs;
  final Map<String, String> cookies = {};
  int lastCheckMs = 0;
  int cooldownUntilMs = 0;
  int lastStatusCode = 801;
  Map<String, dynamic>? secondVerifyDecision;
  Uri? secondVerifyUrl;
}

/// 汽水音乐扫码登录与 Passport 请求封装（纯 HTTP + 本机二次验证桥接，无浏览器依赖）。
class SodaQrLoginClient {
  SodaQrLoginClient({
    Dio? dio,
    Random? random,
    SodaSecondVerifyHost? secondVerifyHost,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               sendTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 15),
             ),
           ),
       _random = random ?? Random.secure(),
       _secondVerifyHost = secondVerifyHost ?? SodaSecondVerifyHost(dio: dio);

  final Dio _dio;
  final Random _random;
  final SodaSecondVerifyHost _secondVerifyHost;
  final _sessions = <String, SodaQrSession>{};

  Uri? pendingSecondVerifyUrl(String token) =>
      _sessions[token.trim()]?.secondVerifyUrl;

  static const _aid = '386088';
  static const _minCheckIntervalMs = 2500;
  static const _rateLimitCooldownMs = 5000;

  String _randomHex(int length) {
    const chars = '0123456789abcdef';
    return List.generate(
      length,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
  }

  String _randomMsToken() {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    return List.generate(
      107,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
  }

  List<MapEntry<String, String>> _commonParams({
    required String deviceId,
    required String installId,
    required String msToken,
    required String traceId,
  }) => [
    const MapEntry('passport_jssdk_version', '2.4.13'),
    const MapEntry('passport_jssdk_type', 'normal'),
    const MapEntry('is_from_ttaccountsdk', '1'),
    const MapEntry('aid', _aid),
    const MapEntry('language', 'zh'),
    const MapEntry('account_sdk_source', 'web'),
    const MapEntry('p_js_v', '2.4.13'),
    const MapEntry('p_js_t', 'pro'),
    const MapEntry('p_zt', '3.3.5'),
    const MapEntry('p_ver', '1.0.29'),
    const MapEntry('request_host', 'app://resources'),
    const MapEntry('p_bd', '1.0.0.41'),
    const MapEntry('is_new_login', '1'),
    const MapEntry('is_from_iesaccountsaas', '1'),
    const MapEntry('device_platform', 'PC'),
    const MapEntry('version_code', '3.5.2'),
    const MapEntry('account_sdk_source_info', '00'),
    MapEntry('biz_trace_id', traceId),
    MapEntry('device_id', deviceId),
    MapEntry('install_id', installId),
    MapEntry('did', deviceId),
    MapEntry('iid', installId),
    MapEntry('msToken', msToken),
  ];

  Future<Map<String, dynamic>> _requestPassport({
    required String method,
    required String path,
    required String deviceId,
    required String installId,
    required String msToken,
    required String verifyPortraitId,
    required Map<String, String> sessionCookies,
    List<MapEntry<String, String>> extraQuery = const [],
    List<MapEntry<String, String>>? formBody,
  }) async {
    final traceId = _randomHex(8);
    final query = [
      ..._commonParams(
        deviceId: deviceId,
        installId: installId,
        msToken: msToken,
        traceId: traceId,
      ),
      ...extraQuery,
    ];
    final url = '$sodaPassportBase$path?${encodeSodaQuery(query)}';
    final headers = <String, String>{
      'Accept': 'application/json, text/javascript',
      'User-Agent': sodaPcUserAgent,
      'x-tt-passport-verify-portrait': verifyPortraitId,
      'x-tt-passport-trace-id': traceId,
      if (sessionCookies.isNotEmpty)
        'Cookie': formatCookieHeader(sessionCookies),
    };
    Response<dynamic> response;
    if (method == 'POST') {
      final encoded = formBody == null ? '' : encodeSodaQuery(formBody);
      headers['Content-Type'] = 'application/x-www-form-urlencoded';
      headers['x-ss-stub'] = sodaMd5HexUpper(utf8.encode(encoded));
      response = await _dio.post<dynamic>(
        url,
        data: encoded,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
    } else {
      response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
    }
    mergeSetCookieHeaders(sessionCookies, response.headers['set-cookie']);
    final text = (response.data?.toString() ?? '').trim();
    if (text.isEmpty) {
      throw const MusicFailure('汽水扫码接口返回空内容，请稍后重试或使用 Cookie 登录');
    }
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const MusicFailure('汽水扫码接口返回格式异常');
    }
    return Map<String, dynamic>.from(decoded);
  }

  /// 创建汽水音乐扫码登录会话。
  Future<LoginQr> createQr(SodaQrDevice device) async {
    final msToken = _randomMsToken();
    final portraitId = '${_randomHex(32)}.login';
    final sessionCookies = <String, String>{};
    final payload = await _requestPassport(
      method: 'GET',
      path: '/passport/web/get_qrcode/',
      deviceId: device.deviceId,
      installId: device.installId,
      msToken: msToken,
      verifyPortraitId: portraitId,
      sessionCookies: sessionCookies,
      extraQuery: const [
        MapEntry('next', sodaApiBase),
        MapEntry('need_logo', 'false'),
        MapEntry('need_short_url', 'false'),
        MapEntry('is_new_login', '1'),
      ],
    );
    final data = payload['data'];
    if (data is! Map) {
      throw const MusicFailure('汽水二维码生成失败');
    }
    final token = (data['token']?.toString() ?? '').trim();
    final errorCode = (data['error_code'] as num?)?.toInt() ?? 0;
    final description = (data['description']?.toString() ?? '').trim();
    if (payload['message'] != 'success' || errorCode != 0 || token.isEmpty) {
      throw MusicFailure(description.isEmpty ? '汽水二维码生成失败' : description);
    }
    final scanUrl = (data['qrcode_index_url']?.toString() ?? '').trim();
    if (scanUrl.isEmpty || !scanUrl.contains('token=')) {
      throw const MusicFailure('汽水二维码缺少扫码地址');
    }
    final session = SodaQrSession(
      token: token,
      scanUrl: scanUrl,
      deviceId: device.deviceId,
      installId: device.installId,
      msToken: msToken,
      verifyPortraitId: portraitId,
      isFrontier: data['is_frontier'] == true,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    )..cookies.addAll(sessionCookies);
    _sessions[token] = session;

    return LoginQr(
      key: token,
      url: scanUrl,
      instruction: '打开【汽水音乐 App】右上角搜索，点击搜索框右侧扫一扫登录',
    );
  }

  /// 轮询扫码状态：
  /// - 800：过期或拒绝
  /// - 801：等待扫码（含限流退避）
  /// - 802：已扫码待确认
  /// - 803：登录成功（同步回调 `onConfirmed` 写入 Cookie）
  Future<int> pollQr(
    String token, {
    required Future<void> Function(Map<String, String> cookies) onConfirmed,
  }) async {
    final session = _sessions[token.trim()];
    if (session == null) return 800;
    final now = DateTime.now().millisecondsSinceEpoch;

    // 若用户已在验证页完成 2046 安全验证，立即合并 Cookie 并重发 check_qrconnect（isResend=true）。
    if (session.secondVerifyDecision != null &&
        _secondVerifyHost.isDone(session.token)) {
      return _completeSecondVerify(session, onConfirmed: onConfirmed);
    }

    if (session.cooldownUntilMs > now) return session.lastStatusCode;
    if (session.lastCheckMs > 0 &&
        now - session.lastCheckMs < _minCheckIntervalMs) {
      return session.lastStatusCode;
    }
    session.lastCheckMs = now;

    final payload = await _requestPassport(
      method: 'POST',
      path: '/passport/web/check_qrconnect/',
      deviceId: session.deviceId,
      installId: session.installId,
      msToken: session.msToken,
      verifyPortraitId: session.verifyPortraitId,
      sessionCookies: session.cookies,
      formBody: [
        const MapEntry('need_logo', 'false'),
        const MapEntry('need_short_url', 'false'),
        MapEntry('is_frontier', session.isFrontier ? 'true' : 'false'),
        MapEntry('token', session.token),
        const MapEntry('is_new_login', '1'),
        const MapEntry('next', sodaApiBase),
      ],
    );
    return _handleQrCheckPayload(
      session,
      payload,
      now: now,
      onConfirmed: onConfirmed,
    );
  }

  Future<int> _completeSecondVerify(
    SodaQrSession session, {
    required Future<void> Function(Map<String, String> cookies) onConfirmed,
  }) async {
    session.cookies.addAll(_secondVerifyHost.cookiesFor(session.token));
    _secondVerifyHost.ack(session.token);
    final decision = session.secondVerifyDecision ?? const <String, dynamic>{};
    final bizParams = normalizeSodaBizParams(decision['biz_params']);
    final payload = await _requestPassport(
      method: 'POST',
      path: '/passport/web/check_qrconnect/',
      deviceId: session.deviceId,
      installId: session.installId,
      msToken: session.msToken,
      verifyPortraitId: session.verifyPortraitId,
      sessionCookies: session.cookies,
      extraQuery: const [MapEntry('isResend', 'true')],
      formBody: [
        const MapEntry('need_logo', 'false'),
        const MapEntry('need_short_url', 'false'),
        MapEntry('is_frontier', session.isFrontier ? 'true' : 'false'),
        MapEntry('token', session.token),
        const MapEntry('is_new_login', '1'),
        const MapEntry('next', sodaApiBase),
        ...bizParams,
      ],
    );
    return _handleQrCheckPayload(
      session,
      payload,
      now: DateTime.now().millisecondsSinceEpoch,
      onConfirmed: onConfirmed,
    );
  }

  Future<int> _handleQrCheckPayload(
    SodaQrSession session,
    Map<String, dynamic> payload, {
    required int now,
    required Future<void> Function(Map<String, String> cookies) onConfirmed,
  }) async {
    final token = session.token;
    final data = payload['data'] is Map
        ? Map<String, dynamic>.from(payload['data'] as Map)
        : const <String, dynamic>{};
    final errorCode = (data['error_code'] as num?)?.toInt() ?? 0;
    final rawStatus = (data['status']?.toString() ?? '').trim().toLowerCase();
    final description = (data['description']?.toString() ?? '').trim();

    final respSessionId = (data['sessionid']?.toString() ?? '').trim();
    if (respSessionId.isNotEmpty) {
      session.cookies['sessionid'] = respSessionId;
    }

    // 2046 二次验证：登记决策到本地桥接服务，生成验证页 URL 由用户人工完成验证。
    if (errorCode == 2046) {
      session.secondVerifyDecision = data;
      final generalParams = Map<String, String>.fromEntries(
        _commonParams(
          deviceId: session.deviceId,
          installId: session.installId,
          msToken: session.msToken,
          traceId: _randomHex(8),
        ),
      );
      session.secondVerifyUrl = await _secondVerifyHost.register(
        token: token,
        decision: data,
        generalParams: generalParams,
        cookies: session.cookies,
      );
      session.lastStatusCode = 802;
      return 802;
    }
    if (errorCode == 2 ||
        rawStatus == 'expired' ||
        rawStatus == 'expire' ||
        rawStatus == 'timeout') {
      _sessions.remove(token);
      _secondVerifyHost.clear(token);
      return 800;
    }
    if (errorCode == 7) {
      session.cooldownUntilMs = now + _rateLimitCooldownMs;
      return session.lastStatusCode;
    }
    if (rawStatus == 'refused' || rawStatus == 'cancel' || rawStatus == '5') {
      _sessions.remove(token);
      _secondVerifyHost.clear(token);
      return 800;
    }
    final confirmed =
        rawStatus == 'confirmed' ||
        rawStatus == '3' ||
        rawStatus == 'success' ||
        (data['redirect_url']?.toString().isNotEmpty ?? false);
    if (confirmed) {
      final redirectUrl = (data['redirect_url']?.toString() ?? '').trim();
      if (redirectUrl.isNotEmpty) {
        try {
          final follow = await _dio.get<dynamic>(
            redirectUrl,
            options: Options(
              headers: {
                'User-Agent': sodaPcUserAgent,
                if (session.cookies.isNotEmpty)
                  'Cookie': formatCookieHeader(session.cookies),
              },
              followRedirects: true,
              validateStatus: (_) => true,
              responseType: ResponseType.plain,
            ),
          );
          mergeSetCookieHeaders(session.cookies, follow.headers['set-cookie']);
        } catch (_) {
          // 重定向失败时若已拿到 sessionid 仍可继续。
        }
      }
      if (session.cookies.isEmpty) {
        throw const MusicFailure('扫码已确认但未获取到会话凭据，请改用 Cookie 登录');
      }
      _sessions.remove(token);
      _secondVerifyHost.clear(token);
      await onConfirmed(Map<String, String>.from(session.cookies));
      return 803;
    }
    if (rawStatus == 'scanned' || rawStatus == '2') {
      session.lastStatusCode = 802;
      return 802;
    }
    if (errorCode != 0 &&
        !description.contains('频繁') &&
        !description.contains('稍后')) {
      _sessions.remove(token);
      _secondVerifyHost.clear(token);
      throw MusicFailure(description.isEmpty ? '汽水扫码登录失败' : description);
    }
    session.lastStatusCode = 801;
    return 801;
  }

  void cancelAll() {
    _sessions.clear();
    _secondVerifyHost.clearAll();
  }
}
