import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/music.dart';

/// An independent client: never shares official cookies or interceptors.
class LxHttp {
  LxHttp({Dio? client, Future<void> Function(Duration)? delay})
    : client =
          client ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 15))),
      delay = delay ?? Future<void>.delayed;
  final Dio client;
  final Future<void> Function(Duration) delay;

  Future<Map<String, Object?>> request(
    String url,
    Map<String, dynamic> options,
    CancelToken cancel,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty) {
      throw const MusicFailure('音源请求必须使用有效 HTTPS 地址');
    }
    final method = '${options['method'] ?? 'GET'}'.toUpperCase();
    if (!{'GET', 'POST', 'PUT', 'DELETE', 'HEAD', 'PATCH'}.contains(method)) {
      throw const MusicFailure('音源请求方式不支持');
    }
    final headers = Map<String, dynamic>.from(
      options['headers'] is Map ? options['headers'] as Map : {},
    );
    final milliseconds =
        (options['timeout'] is num
                ? (options['timeout'] as num).toInt()
                : 15000)
            .clamp(100, 30000);
    final redirects =
        (options['follow_max'] is num
                ? (options['follow_max'] as num).toInt()
                : 5)
            .clamp(0, 5);
    Object? body = options['body'];
    String? contentType;
    if (options['form'] is Map) {
      body = Map<String, dynamic>.from(options['form'] as Map);
      contentType = Headers.formUrlEncodedContentType;
    } else if (options['formData'] is Map) {
      body = FormData.fromMap(
        Map<String, dynamic>.from(options['formData'] as Map),
      );
    } else if (body is Map || body is List) {
      body = jsonEncode(body);
      contentType = Headers.jsonContentType;
    }
    for (var attempt = 0; ; attempt++) {
      if (cancel.isCancelled) throw const MusicFailure('音源请求已取消');
      try {
        final response = await client.request<ResponseBody>(
          url,
          data: body,
          cancelToken: cancel,
          onReceiveProgress: (received, _) {
            if (received > 8 * 1024 * 1024) cancel.cancel();
          },
          options: Options(
            method: method,
            headers: headers,
            contentType: contentType,
            responseType: ResponseType.stream,
            sendTimeout: Duration(milliseconds: milliseconds),
            receiveTimeout: Duration(milliseconds: milliseconds),
            followRedirects: redirects > 0,
            maxRedirects: redirects,
            validateStatus: (_) => true,
          ),
        );
        if (method == 'GET' &&
            attempt < 2 &&
            [408, 425, 500, 502, 503, 504].contains(response.statusCode)) {
          await response.data?.stream.listen((_) {}).cancel();
          await delay(Duration(milliseconds: attempt == 0 ? 250 : 750));
          continue;
        }
        final bytes = <int>[];
        final stream = response.data?.stream;
        if (stream != null) {
          await for (final chunk in stream) {
            if (bytes.length + chunk.length > 8 * 1024 * 1024) {
              throw const MusicFailure('音源响应过大');
            }
            bytes.addAll(chunk);
          }
        }
        Object? value = options['binary'] == true
            ? bytes
            : utf8.decode(bytes, allowMalformed: true);
        if (value is String) {
          try {
            value = jsonDecode(value);
          } on FormatException {
            /* Plain text is valid LX response data. */
          }
        }
        return {
          'statusCode': response.statusCode,
          'status': response.statusCode,
          'statusMessage': response.statusMessage,
          'headers': response.headers.map,
          'body': value,
          'binary': options['binary'] == true,
        };
      } on DioException catch (e) {
        if (method == 'GET' &&
            attempt < 2 &&
            [
              DioExceptionType.connectionError,
              DioExceptionType.connectionTimeout,
              DioExceptionType.receiveTimeout,
              DioExceptionType.sendTimeout,
            ].contains(e.type)) {
          await delay(Duration(milliseconds: attempt == 0 ? 250 : 750));
          continue;
        }
        throw const MusicFailure('音源网络请求失败');
      }
    }
  }
}
