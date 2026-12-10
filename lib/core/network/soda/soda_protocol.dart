import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../models/music.dart';
import 'soda_signer.dart';

const sodaApiBase = 'https://api.qishui.com';
const sodaSeoBase = 'https://beta-luna.douyin.com';
const sodaPassportBase = 'https://api.qishui.com';
const sodaPcUserAgent = 'LunaPC/3.0.0(290101097)';

/// 汽水音乐实体 ID 命名空间工具。
String sodaId(String raw) => raw.startsWith('soda:') ? raw : 'soda:$raw';

String stripSodaId(String id) => id.startsWith('soda:') ? id.substring(5) : id;

/// 扫码登录用的持久化设备身份（16 位 device_id + 15 位 install_id），登出不重置以降低风控。
class SodaQrDevice {
  const SodaQrDevice({required this.deviceId, required this.installId});
  final String deviceId;
  final String installId;

  bool get isValid =>
      RegExp(r'^\d{16}$').hasMatch(deviceId) &&
      RegExp(r'^\d{15}$').hasMatch(installId);

  static SodaQrDevice generate([Random? random]) {
    final rng = random ?? Random.secure();
    String digits(int length) {
      final buf = StringBuffer()..write(1 + rng.nextInt(9));
      for (var i = 1; i < length; i++) {
        buf.write(rng.nextInt(10));
      }
      return buf.toString();
    }

    return SodaQrDevice(deviceId: digits(16), installId: digits(15));
  }

  Map<String, String> toJson() => {
    'deviceId': deviceId,
    'installId': installId,
  };

  static SodaQrDevice? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final d = SodaQrDevice(
      deviceId: raw['deviceId']?.toString() ?? '',
      installId: raw['installId']?.toString() ?? '',
    );
    return d.isValid ? d : null;
  }
}

/// 汽水 PC 端公共查询参数。
List<MapEntry<String, String>> buildSodaPcParams({
  String deviceId = '',
  String iid = '',
  String fp = '',
  List<MapEntry<String, String>> extra = const [],
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final did = deviceId.trim().isEmpty ? '$now' : deviceId.trim();
  final installId = iid.trim().isEmpty ? '${now + 1}' : iid.trim();
  final fingerprint = fp.trim().isEmpty ? did : fp.trim();
  return [
    const MapEntry('aid', '386088'),
    const MapEntry('app_name', 'luna_pc'),
    const MapEntry('region', 'cn'),
    const MapEntry('geo_region', 'cn'),
    const MapEntry('os_region', 'cn'),
    const MapEntry('sim_region', ''),
    MapEntry('device_id', did),
    const MapEntry('cdid', ''),
    MapEntry('iid', installId),
    const MapEntry('version_name', '3.3.0'),
    const MapEntry('version_code', '30030000'),
    const MapEntry('channel', 'official'),
    const MapEntry('build_mode', 'master'),
    const MapEntry('network_carrier', ''),
    const MapEntry('ac', 'wifi'),
    const MapEntry('tz_name', 'Asia/Shanghai'),
    const MapEntry('resolution', ''),
    const MapEntry('device_platform', 'windows'),
    const MapEntry('device_type', 'Windows'),
    const MapEntry('os_version', 'Windows 11'),
    MapEntry('fp', fingerprint),
    ...extra,
  ];
}

/// 将允许重复键的参数编码为 URL 查询串（如 `item_types=album&item_types=playlist`）。
String encodeSodaQuery(List<MapEntry<String, String>> params) => params
    .map(
      (e) =>
          '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
    )
    .join('&');

/// 计算 body 的大写 MD5，供 `X-SS-STUB` 使用。
String sodaMd5HexUpper(List<int> bytes) =>
    md5.convert(bytes).toString().toUpperCase();

/// 解析并合并 Cookie 字符串。
Map<String, String> parseCookieHeader(String raw) {
  final map = <String, String>{};
  for (final part in raw.split(';')) {
    final idx = part.indexOf('=');
    if (idx <= 0) continue;
    final key = part.substring(0, idx).trim();
    final value = part.substring(idx + 1).trim();
    if (key.isNotEmpty) map[key] = value;
  }
  return map;
}

String formatCookieHeader(Map<String, String> cookies) =>
    cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

void mergeSetCookieHeaders(
  Map<String, String> target,
  List<String>? setCookies,
) {
  if (setCookies == null) return;
  for (final raw in setCookies) {
    final first = raw.split(';').first.trim();
    final idx = first.indexOf('=');
    if (idx <= 0) continue;
    final key = first.substring(0, idx).trim();
    final value = first.substring(idx + 1).trim();
    if (key.isNotEmpty) {
      target[key] = value;
    }
  }
}

/// 汽水图片 URL 构造（支持 `{urls: [...], uri: ...}` 或直接 URL 字符串）。
Uri? buildSodaImageUrl(Object? raw) {
  if (raw == null) return null;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return Uri.tryParse(trimmed.startsWith('//') ? 'https:$trimmed' : trimmed);
  }
  if (raw is Map) {
    final urls = raw['urls'];
    final uri = (raw['uri'] as String? ?? '').trim();
    final templatePrefix = (raw['template_prefix'] as String? ?? '').trim();
    if (uri.isNotEmpty && templatePrefix.isNotEmpty) {
      return Uri.tryParse(
        'https://p3-luna.douyinpic.com/img/$uri~$templatePrefix-resize:512:512.png',
      );
    }
    if (urls is List) {
      for (final item in urls) {
        final s = item?.toString().trim() ?? '';
        if (s.isEmpty) continue;
        if (s.startsWith('http://') || s.startsWith('https://')) {
          if (uri.isNotEmpty && !s.contains(uri)) {
            return Uri.tryParse('$s$uri');
          }
          return Uri.tryParse(s);
        }
      }
    }
    final direct = (raw['url'] as String? ?? '').trim();
    if (direct.isNotEmpty) return Uri.tryParse(direct);
  }
  return null;
}

/// 判断汽水写接口回包是否成功：部分写接口成功时不返回 `status_code`（仅出错时返回非 0）。
bool sodaResponseIsOk(Map<String, dynamic> json) {
  final code = json['status_code'];
  if (code == null) return true;
  if (code is num) return code.toInt() == 0;
  return int.tryParse(code.toString()) == 0;
}

String sodaErrorMessage(Map<String, dynamic> json, String fallback) {
  final statusInfo = json['status_info'];
  if (statusInfo is Map) {
    final log = (statusInfo['log_id'] ?? '').toString();
    final detail = (statusInfo['msg'] ?? statusInfo['message'] ?? '')
        .toString()
        .trim();
    if (detail.isNotEmpty) return detail;
    if (log.isNotEmpty) return '$fallback（$log）';
  }
  final msg = (json['message'] ?? json['msg'] ?? json['status_msg'] ?? '')
      .toString()
      .trim();
  if (msg.isNotEmpty) return msg;
  final code = json['status_code'];
  if (code != null && code != 0) {
    return '$fallback（错误码 $code）';
  }
  return fallback;
}

/// 汽水底层 HTTP 客户端，统一处理公共参数、Cookie、远程签名与空响应诊断。
class SodaProtocolClient {
  SodaProtocolClient({
    Dio? dio,
    SodaSignerConfig? signerConfig,
    SodaHttpSigner? signer,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               sendTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
             ),
           ),
       signerConfig = signerConfig ?? SodaSignerConfig(),
       _signer = signer ?? SodaHttpSigner(dio: dio);

  final Dio _dio;
  final SodaSignerConfig signerConfig;
  final SodaHttpSigner _signer;

  Map<String, String> cookies = {};
  String deviceId = '';
  String iid = '';
  String fp = '';

  String get cookieHeader => formatCookieHeader(cookies);
  bool get hasSession =>
      (cookies['sessionid']?.isNotEmpty ?? false) ||
      (cookies['sessionid_ss']?.isNotEmpty ?? false) ||
      (cookies['sid_tt']?.isNotEmpty ?? false);

  Map<String, String> _basePcHeaders() => {
    'User-Agent': sodaPcUserAgent,
    'x-luna-background-type': 'foreground',
    'x-luna-is-background-req': '0',
    'x-luna-is-local-user': '1',
    if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
  };

  Future<Map<String, dynamic>> pcGetJson(
    String path, {
    List<MapEntry<String, String>> extra = const [],
    bool sign = true,
  }) async {
    final params = buildSodaPcParams(
      deviceId: deviceId,
      iid: iid,
      fp: fp,
      extra: extra,
    );
    var url = '$sodaApiBase$path?${encodeSodaQuery(params)}';
    final headers = _basePcHeaders();
    if (sign) {
      url = await _applySignature(
        url: url,
        method: 'GET',
        body: '',
        headers: headers,
      );
    }
    final response = await _dio.get<dynamic>(
      url,
      options: Options(
        headers: headers,
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    return _decodePcResponse(path, response);
  }

  Future<Map<String, dynamic>> pcPostJson(
    String path,
    Map<String, Object?> body, {
    List<MapEntry<String, String>> extra = const [],
    bool sign = true,
  }) async {
    final bodyText = jsonEncode(body);
    final bodyBytes = utf8.encode(bodyText);
    final params = buildSodaPcParams(
      deviceId: deviceId,
      iid: iid,
      fp: fp,
      extra: extra,
    );
    var url = '$sodaApiBase$path?${encodeSodaQuery(params)}';
    final headers = {
      ..._basePcHeaders(),
      'Content-Type': 'application/json; charset=utf-8',
      'X-SS-STUB': sodaMd5HexUpper(bodyBytes),
    };
    if (sign) {
      url = await _applySignature(
        url: url,
        method: 'POST',
        body: bodyText,
        headers: headers,
      );
    }
    final response = await _dio.post<dynamic>(
      url,
      data: bodyText,
      options: Options(
        headers: headers,
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    return _decodePcResponse(path, response);
  }

  /// 免签 H5 SEO 接口兜底（可用于免费曲目明文流或歌词/元数据）。
  Future<Map<String, dynamic>> seoGetJson(
    String path, {
    Map<String, String> query = const {},
  }) async {
    final uri = Uri.parse('$sodaSeoBase$path').replace(queryParameters: query);
    final response = await _dio.get<dynamic>(
      uri.toString(),
      options: Options(
        headers: {
          'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
          'Referer': 'https://music.douyin.com/',
        },
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    return _decodePcResponse(path, response);
  }

  Future<String> _applySignature({
    required String url,
    required String method,
    required String body,
    required Map<String, String> headers,
  }) async {
    final service = signerConfig.active;
    if (service == null) return url;
    final signed = await _signer.sign(
      service: service,
      url: url,
      method: method,
      body: body,
      headers: headers,
    );
    headers.addAll(signed.headers);
    final uri = Uri.parse(url);
    final query = Map<String, String>.from(uri.queryParameters);
    if (signed.msToken.isNotEmpty) query['msToken'] = signed.msToken;
    if (signed.aBogus.isNotEmpty) query['a_bogus'] = signed.aBogus;
    if (signed.msToken.isEmpty && signed.aBogus.isEmpty) return url;
    return uri.replace(queryParameters: query).toString();
  }

  Map<String, dynamic> _decodePcResponse(
    String path,
    Response<dynamic> response,
  ) {
    final status = response.statusCode ?? 0;
    final text = (response.data?.toString() ?? '').trim();
    if (text.isEmpty) {
      throw MusicFailure(
        signerConfig.active == null
            ? '汽水接口 $path 返回空内容，请在“我的 → 汽水签名服务”启用签名服务'
            : '汽水接口 $path 返回空内容，请检查签名服务或登录状态',
      );
    }
    if (status < 200 || status >= 300) {
      throw MusicFailure('汽水接口 $path 请求失败（HTTP $status）');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw MusicFailure('汽水接口 $path 响应解析失败');
    }
    if (decoded is! Map) {
      throw MusicFailure('汽水接口 $path 响应结构异常');
    }
    return Map<String, dynamic>.from(decoded);
  }
}
